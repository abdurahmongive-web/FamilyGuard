import Foundation
import Combine
import StoreKit

@MainActor
public final class SubscriptionService: ObservableObject {
    public static let shared = SubscriptionService()
    public static let monthlyProductID = SubscriptionAccess.monthlyID

    @Published private(set) var access: SubscriptionAccess = .checking
    public var isPro: Bool { access.allowsPro(at: Date()) }

    var planLabel: String {
        let language = LocalizationManager.shared
        switch access {
        case .checking: return language.tr("Проверяем подписку…", "Checking subscription…")
        case .unconfirmed: return language.tr("Подписка не подтверждена", "Subscription unconfirmed")
        case .free: return language.tr("Бесплатный (1 ребёнок)", "Free (1 child)")
        case .active: return isPro ? "FamilyGuard Pro" : language.tr("Проверяем подписку…", "Checking subscription…")
        }
    }

    @Published public private(set) var monthlyProduct: Product?
    @Published public private(set) var isLoadingProduct = false
    @Published public private(set) var isPurchasing = false
    @Published public private(set) var statusMessage: String?
    @Published public private(set) var isErrorMessage = false

    private let refresh = SubscriptionRefresh()
    private var updatesTask: Task<Void, Never>?
    private var expiryTask: Task<Void, Never>?
    private var awaitingDelivery: [UInt64: Transaction] = [:]
    private var pendingApproval = false

    private init() {
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                await self.process(result, direct: false)
            }
        }
        refreshStatus()
    }

    deinit {
        updatesTask?.cancel()
        expiryTask?.cancel()
    }

    public func refreshStatus() {
        Task { await updateCustomerProductStatus() }
    }

    public func loadProducts() async {
        guard !isLoadingProduct else { return }
        isLoadingProduct = true
        defer { isLoadingProduct = false }
        do {
            let products = try await Product.products(for: [Self.monthlyProductID])
            monthlyProduct = products.first {
                guard $0.id == Self.monthlyProductID, $0.type == .autoRenewable,
                      let period = $0.subscription?.subscriptionPeriod else { return false }
                return period.unit == .month && period.value == 1
            }
        } catch {
            monthlyProduct = nil
        }
    }

    public func purchaseMonthly() async {
        guard !isPurchasing, !isLoadingProduct, !isPro, let product = monthlyProduct else { return }
        isPurchasing = true
        defer { isPurchasing = false }
        clearMessage()
        await updateCustomerProductStatus()
        guard access == .free, !isLoadingProduct, monthlyProduct?.displayPrice == product.displayPrice else { return }

        do {
            switch try await product.purchase() {
            case .success(let verification):
                await process(verification, direct: true)
            case .userCancelled:
                break
            case .pending:
                pendingApproval = true
                message("Покупка ожидает подтверждения Apple.", "Purchase is awaiting approval from Apple.")
            @unknown default:
                verificationError()
            }
        } catch StoreKitError.userCancelled {
            return
        } catch {
            message("Не удалось завершить покупку. Проверьте статус подписки в App Store.",
                    "Could not complete the purchase. Check your subscription in the App Store.", error: true)
        }
    }

    public func restorePurchases() async {
        guard !isPurchasing else { return }
        isPurchasing = true
        defer { isPurchasing = false }
        clearMessage()
        do {
            // Only a user's explicit restore request may trigger the login prompt.
            try await AppStore.sync()
            await updateCustomerProductStatus()
            if isPro {
                message("Покупки восстановлены.", "Purchases restored.")
            } else if access == .free {
                message("Активная подписка FamilyGuard Pro не найдена.", "No active FamilyGuard Pro subscription found.")
            } else {
                verificationError()
            }
        } catch StoreKitError.userCancelled {
            return
        } catch {
            message("Не удалось восстановить покупки. Проверьте подключение и аккаунт App Store.",
                    "Restore failed. Check your connection and App Store account.", error: true)
        }
    }

    public func handleOfferCodeResult(_ result: Result<Void, Error>) async {
        switch result {
        case .success:
            await updateCustomerProductStatus()
            if access == .unconfirmed {
                verificationError()
                return
            }
            message("Окно промокода закрыто. Статус подписки обновляется через App Store.",
                    "Offer code sheet closed. The App Store updates your subscription status.")
        case .failure(let error):
            if case StoreKitError.userCancelled = error { return }
            message("Не удалось проверить промокод в App Store.", "Could not verify the offer code in the App Store.", error: true)
        }
    }

    public func updateCustomerProductStatus() async {
        await refresh.run(read: Self.readEntitlements, apply: apply)
    }

    private static func readEntitlements() async -> [SubscriptionRecord] {
        var records: [SubscriptionRecord] = []
        for await result in Transaction.currentEntitlements {
            switch result {
            case .unverified(let transaction, _):
                guard transaction.productID == monthlyProductID else { continue }
                records.append(SubscriptionRecord(productID: monthlyProductID, verified: false,
                    autoRenewable: false, expiration: nil, revoked: false, upgraded: false, verifiedGraceUntil: nil))
            case .verified(let transaction):
                guard transaction.productID == monthlyProductID else { continue }
                var grace: Date?
                if let expiration = transaction.expirationDate, expiration <= Date(),
                   let status = await transaction.subscriptionStatus, status.state == .inGracePeriod,
                   case .verified(let current) = status.transaction, current.id == transaction.id,
                   case .verified(let renewal) = status.renewalInfo,
                   renewal.originalTransactionID == transaction.originalID {
                    grace = renewal.gracePeriodExpirationDate
                }
                records.append(SubscriptionRecord(productID: transaction.productID, verified: true,
                    autoRenewable: transaction.productType == .autoRenewable, expiration: transaction.expirationDate,
                    revoked: transaction.revocationDate != nil, upgraded: transaction.isUpgraded,
                    verifiedGraceUntil: grace, transactionID: transaction.id))
            }
        }
        return records
    }

    private func apply(_ records: [SubscriptionRecord]) {
        let now = Date()
        let next = SubscriptionAccess.resolve(records, at: now)
        let previous = access
        access = next
        if previous != next && !pendingApproval { clearMessage() }
        if isPro && pendingApproval {
            pendingApproval = false
            message("Подписка FamilyGuard Pro активна.", "FamilyGuard Pro is active.")
        }

        // A purchase may precede its appearance in currentEntitlements.
        // Finish only the verified transaction whose service was delivered.
        for record in records where SubscriptionAccess.resolve([record], at: now).allowsPro(at: now) {
            if let id = record.transactionID, let transaction = awaitingDelivery.removeValue(forKey: id) {
                Task { await transaction.finish() }
            }
        }

        expiryTask?.cancel()
        guard let end = next.deadline else { return }
        expiryTask = Task { [weak self] in
            let wait = min(86400, max(0, end.timeIntervalSinceNow))
            do { try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            if !self.isPro { self.access = .checking }
            await self.updateCustomerProductStatus()
        }
    }

    private func process(_ result: VerificationResult<Transaction>, direct: Bool) async {
        switch result {
        case .unverified(let transaction, _):
            guard direct || transaction.productID == Self.monthlyProductID else { return }
            await updateCustomerProductStatus()
            verificationError()
        case .verified(let transaction):
            guard transaction.productID == Self.monthlyProductID, transaction.productType == .autoRenewable,
                  let end = transaction.expirationDate else {
                if direct { verificationError() }
                return
            }
            let terminal = transaction.revocationDate != nil || transaction.isUpgraded
            if terminal {
                awaitingDelivery[transaction.id] = nil
            } else {
                awaitingDelivery[transaction.id] = transaction
            }
            await updateCustomerProductStatus()
            if !terminal, end > Date(), awaitingDelivery[transaction.id] != nil {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await updateCustomerProductStatus()
            }
            if terminal || (end <= Date() && awaitingDelivery[transaction.id] != nil) {
                awaitingDelivery[transaction.id] = nil
                await transaction.finish()
            }
            if direct {
                if isPro && !terminal && awaitingDelivery[transaction.id] == nil {
                    message("Подписка FamilyGuard Pro активна.", "FamilyGuard Pro is active.")
                } else {
                    verificationError()
                }
            }
        }
    }

    func clearMessage() {
        isErrorMessage = false
        statusMessage = nil
    }

    private func verificationError() {
        message("App Store пока не подтвердил доступ Pro. Проверьте подписку или восстановите покупки.",
                "The App Store has not confirmed Pro access. Check your subscription or restore purchases.", error: true)
    }

    private func message(_ ru: String, _ en: String, error: Bool = false) {
        isErrorMessage = error
        statusMessage = LocalizationManager.shared.tr(ru, en)
    }
}
