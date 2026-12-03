// SubscriptionService.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Управляет подпиской FamilyGuard Pro на базе Apple StoreKit 2:
// - Загрузка тарифа ($4.99/мес)
// - Покупка, восстановление покупок и обработка Apple Offer Codes (промокодов)
// - Прослушивание Transaction.updates и синхронизация статуса Pro с ChildProfileService

import Foundation
import Combine
import StoreKit

@MainActor
public final class SubscriptionService: ObservableObject {

    public static let shared = SubscriptionService()
    public static let monthlyProductID = "com.familyguard.pro.monthly"

    @Published public private(set) var isPro: Bool = false
    @Published public private(set) var monthlyProduct: Product?
    @Published public private(set) var isLoadingProduct: Bool = false
    @Published public private(set) var isPurchasing: Bool = false
    @Published public var statusMessage: String?
    @Published public var isErrorMessage: Bool = false

    private var updatesTask: Task<Void, Never>?

    private init() {
        self.isPro = AppGroupStorage.shared.isProActive()
        updatesTask = listenForTransactions()
        Task {
            await loadProducts()
            await updateCustomerProductStatus()
        }
    }

    deinit {
        updatesTask?.cancel()
    }

    public func refreshStatus() {
        Task {
            if monthlyProduct == nil {
                await loadProducts()
            }
            await updateCustomerProductStatus()
        }
    }

    public func loadProducts() async {
        guard !isLoadingProduct else { return }
        isLoadingProduct = true
        defer { isLoadingProduct = false }

        do {
            let products = try await Product.products(for: [Self.monthlyProductID])
            monthlyProduct = products.first(where: { $0.id == Self.monthlyProductID })
        } catch {
            print("⚠️ [SubscriptionService] Не удалось загрузить продукты StoreKit: \(error.localizedDescription)")
        }
    }

    public func purchaseMonthly() async {
        guard !isPurchasing else { return }
        statusMessage = nil
        isErrorMessage = false

        if monthlyProduct == nil {
            await loadProducts()
        }

        guard let product = monthlyProduct else {
            isErrorMessage = true
            statusMessage = LocalizationManager.shared.tr(
                "Тариф пока недоступен в текущей тестовой сборке (подключите FamilyGuard.storekit в Xcode или App Store Connect).",
                "Plan unavailable in this standalone test build (attach FamilyGuard.storekit in Xcode or configure App Store Connect)."
            )
            return
        }

        isPurchasing = true
        defer { isPurchasing = false }

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                let transaction = try checkVerified(verification)
                await transaction.finish()
                await updateCustomerProductStatus()
                isErrorMessage = false
                statusMessage = LocalizationManager.shared.tr(
                    "Подписка FamilyGuard Pro активирована!",
                    "FamilyGuard Pro subscription is active!"
                )
            case .userCancelled:
                break
            case .pending:
                isErrorMessage = false
                statusMessage = LocalizationManager.shared.tr(
                    "Покупка ожидает подтверждения (например, «Попросить купить»).",
                    "Purchase is pending approval (e.g. Ask to Buy)."
                )
            @unknown default:
                break
            }
        } catch {
            isErrorMessage = true
            statusMessage = error.localizedDescription
        }
    }

    public func restorePurchases() async {
        guard !isPurchasing else { return }
        isPurchasing = true
        statusMessage = nil
        isErrorMessage = false
        defer { isPurchasing = false }

        do {
            try await AppStore.sync()
            await updateCustomerProductStatus()
            if isPro {
                isErrorMessage = false
                statusMessage = LocalizationManager.shared.tr(
                    "Покупки успешно восстановлены!",
                    "Purchases restored successfully!"
                )
            } else {
                isErrorMessage = false
                statusMessage = LocalizationManager.shared.tr(
                    "Активных подписок на этом Apple ID не найдено.",
                    "No active subscriptions found for this Apple ID."
                )
            }
        } catch {
            isErrorMessage = true
            statusMessage = LocalizationManager.shared.tr(
                "Не удалось восстановить покупки: \(error.localizedDescription)",
                "Failed to restore purchases: \(error.localizedDescription)"
            )
        }
    }

    public func handleOfferCodeResult(_ result: Result<Void, Error>) async {
        switch result {
        case .success:
            await updateCustomerProductStatus()
            isErrorMessage = false
            if isPro {
                statusMessage = LocalizationManager.shared.tr(
                    "Промокод активирован! Подписка FamilyGuard Pro открыта.",
                    "Offer code redeemed! FamilyGuard Pro is now active."
                )
            } else {
                statusMessage = LocalizationManager.shared.tr(
                    "Промокод обработан. Статус обновится автоматически.",
                    "Offer code processed. Status will update automatically."
                )
            }
        case .failure(let error):
            isErrorMessage = true
            statusMessage = LocalizationManager.shared.tr(
                "Ошибка активации промокода: \(error.localizedDescription)",
                "Failed to redeem offer code: \(error.localizedDescription)"
            )
        }
    }

    public func updateCustomerProductStatus() async {
        var activePro = false
        let now = Date()

        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            guard transaction.productID == Self.monthlyProductID else { continue }
            guard transaction.revocationDate == nil else { continue }
            if let expirationDate = transaction.expirationDate, expirationDate <= now {
                continue
            }
            activePro = true
        }

        syncProState(activePro)
    }

    // MARK: - Helpers

    private func listenForTransactions() -> Task<Void, Never> {
        Task(priority: .background) { [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                guard case .verified(let transaction) = result else { continue }
                await transaction.finish()
                await self.updateCustomerProductStatus()
            }
        }
    }

    private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .unverified(_, let error):
            throw error
        case .verified(let safe):
            return safe
        }
    }

    private func syncProState(_ active: Bool) {
        isPro = active
        AppGroupStorage.shared.setProActive(active)
        ChildProfileService.shared.setProUnlocked(active)
    }
}
