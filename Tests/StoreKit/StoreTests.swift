import XCTest
import StoreKit
import StoreKitTest

// Test-only substitutes isolate profiles from any live family data. StoreKit,
// SubscriptionService and ChildProfileService are the real implementations.
@MainActor
final class AppGroupStorage {
    static let shared = AppGroupStorage()
    var profiles: [ChildProfile] = []
    var active: UUID?
    func saveChildProfiles(_ items: [ChildProfile]) { profiles = items }
    var unreadable = false
    func loadChildProfiles() -> [ChildProfile]? { unreadable ? nil : profiles }
    func saveActiveChildProfileID(_ id: UUID?) { active = id }
    func loadActiveChildProfileID() -> UUID? { active }
}

@MainActor
final class FamilyLink {
    static let shared = FamilyLink()
    func canDeleteProfile(_ id: UUID) -> Bool { false }
}

final class StoreTests: XCTestCase {
    private enum TestError: Error { case empty }
    @MainActor
    private func waitForAccess(_ expected: Bool, _ reason: String) async throws {
        let service = SubscriptionService.shared
        for _ in 0..<200 {
            if service.isPro == expected { return }
            try await Task.sleep(nanoseconds: 150_000_000)
        }
        let before = service.access
        await service.updateCustomerProductStatus()
        let latest = await Transaction.latest(for: SubscriptionService.monthlyProductID)
        if case .verified(let tx)? = latest {
            let status = await tx.subscriptionStatus
            XCTFail("Missed \(reason), before \(before), after refresh \(service.access), latest revoked \(tx.revocationDate != nil), expiry \(String(describing: tx.expirationDate)), status \(String(describing: status?.state))")
        } else {
            XCTFail("Missed \(reason), before \(before), after refresh \(service.access), no verified transaction")
        }
    }

    @MainActor
    private func startSession() async throws -> SKTestSession {
        let session = try SKTestSession(configurationFileNamed: "Monthly")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        let service = SubscriptionService.shared
        await service.updateCustomerProductStatus()
        XCTAssertEqual(service.access, .free)
        await service.loadProducts()
        if service.monthlyProduct == nil {
            let raw = try await Product.products(for: [SubscriptionService.monthlyProductID])
            guard let found = raw.first else {
                XCTFail("Empty StoreKit catalog for \(SubscriptionService.monthlyProductID) at \(session.storefront)")
                throw TestError.empty
            }
            await service.loadProducts()
            XCTAssertNotNil(service.monthlyProduct, "Rejected \(found.id) type \(found.type) period \(String(describing: found.subscription?.subscriptionPeriod))")
        }
        let product = try XCTUnwrap(service.monthlyProduct)
        XCTAssertEqual(product.id, SubscriptionService.monthlyProductID)
        XCTAssertFalse(product.displayPrice.isEmpty)
        return session
    }

    @MainActor
    func testMonthlyPlanLifecycle() async throws {
        let session = try await startSession()
        defer { session.clearTransactions() }
        let service = SubscriptionService.shared
        let profiles = ChildProfileService.shared
        let id = SubscriptionService.monthlyProductID
        XCTAssertFalse(profiles.addProfile(name: "Second"))
        await service.purchaseMonthly()
        XCTAssertTrue(service.isPro, service.statusMessage ?? "Purchase failed")
        XCTAssertTrue(profiles.addProfile(name: "Second"))
        let saved = profiles.profiles
        let activeID = profiles.activeProfileID
        XCTAssertEqual(saved.count, 2)
        var links = LinkArchive()
        for profile in saved {
            let identity = LinkIdentity(pair: UUID(), role: .parent, account: "parent", peer: profile.id.uuidString)
            var device = LinkState(identity, profileID: profile.id)
            device.connected = true
            let displayed = device
            try device.queue(Data([1]), from: displayed, disconnect: false, answer: false)
            links = try links.replacing(nil, with: device)
        }
        let persisted = try JSONEncoder().encode(links)
        await service.purchaseMonthly()
        XCTAssertEqual(session.allTransactions().count, 1)

        let first = try XCTUnwrap(session.allTransactions().first)
        try session.disableAutoRenewForTransaction(identifier: numericCast(first.identifier))
        await service.updateCustomerProductStatus()
        XCTAssertTrue(service.isPro, "Stopping renewal must preserve the current period")
        await service.restorePurchases()
        XCTAssertFalse(service.isErrorMessage)
        XCTAssertTrue(service.isPro)
        try session.expireSubscription(productIdentifier: id)
        await service.updateCustomerProductStatus()
        try await waitForAccess(false, "expiration")
        profiles.refreshFromStorage()
        XCTAssertEqual(profiles.profiles, saved)
        XCTAssertEqual(profiles.activeProfileID, activeID)
        XCTAssertFalse(profiles.addProfile(name: "Third"))
        let restored = try JSONDecoder().decode(LinkArchive.self, from: persisted)
        for profile in profiles.profiles {
            profiles.selectActiveProfile(id: profile.id)
            XCTAssertEqual(profiles.activeProfileID, profile.id)
            let linked = try XCTUnwrap(restored.entry(for: profile.id))
            XCTAssertEqual(linked, links.entry(for: profile.id))
            XCTAssertTrue(linked.connected)
            XCTAssertNotNil(linked.outbox.pending)
        }
        profiles.selectActiveProfile(id: try XCTUnwrap(activeID))
    }

    @MainActor
    func testUnreadableProfilesDoNotReplaceSavedChildren() {
        let storage = AppGroupStorage.shared
        let profiles = ChildProfileService.shared
        let before = profiles.profiles
        storage.unreadable = true
        defer { storage.unreadable = false; profiles.refreshFromStorage() }
        profiles.refreshFromStorage()
        XCTAssertTrue(profiles.storageError)
        XCTAssertNil(profiles.activeProfile)
        XCTAssertFalse(profiles.addProfile(name: "Replacement"))
        XCTAssertEqual(storage.profiles, before)
        XCTAssertEqual(profiles.profiles, before)
        storage.unreadable = false
        profiles.refreshFromStorage()
        XCTAssertFalse(profiles.storageError)
        XCTAssertEqual(profiles.activeProfile?.id, profiles.activeProfileID)
    }

    @MainActor
    func testStaleProfileDoesNotSelectAnotherChild() {
        let storage = AppGroupStorage.shared
        let profiles = ChildProfileService.shared
        let saved = storage.profiles
        let active = storage.active
        defer {
            storage.profiles = saved
            storage.active = active
            profiles.refreshFromStorage()
        }
        let children = [ChildProfile(name: "One"), ChildProfile(name: "Two")]
        storage.profiles = children
        let stale = UUID()
        storage.active = stale
        profiles.refreshFromStorage()
        XCTAssertNil(profiles.activeProfile)
        XCTAssertEqual(storage.active, stale)
        storage.active = nil
        profiles.refreshFromStorage()
        XCTAssertNil(profiles.activeProfile)
        profiles.selectActiveProfile(id: children[1].id)
        XCTAssertEqual(profiles.activeProfile, children[1])
        XCTAssertEqual(storage.active, children[1].id)
    }

    @MainActor
    func testPendingApprovalAndRefund() async throws {
        let session = try await startSession()
        defer { session.clearTransactions() }
        let service = SubscriptionService.shared
        let profiles = ChildProfileService.shared
        let saved = profiles.profiles
        session.askToBuyEnabled = true
        await service.purchaseMonthly()
        XCTAssertFalse(service.isPro, "Pending approval cannot grant access")
        let pending = try XCTUnwrap(session.allTransactions().first)
        try session.approveAskToBuyTransaction(identifier: numericCast(pending.identifier))
        try await waitForAccess(true, "Ask to Buy approval")
        let purchase = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: numericCast(purchase.identifier))
        try await waitForAccess(false, "refund")
        await service.updateCustomerProductStatus()
        XCTAssertFalse(service.isPro, "A refresh must not reinstate a refunded subscription")
        XCTAssertFalse(profiles.canAddAnotherChild)
        XCTAssertEqual(profiles.profiles, saved)
    }
}
