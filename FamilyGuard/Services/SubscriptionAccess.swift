import Foundation

// No persisted "Pro" flag. Only StoreKit can supply the evidence used here.
enum SubscriptionAccess: Equatable {
    static let monthlyID = "com.familyguard.pro.monthly"
    static let freeProfiles = 1

    case checking
    case free
    case unconfirmed
    case active(until: Date, grace: Bool)

    var deadline: Date? {
        if case let .active(until, _) = self { return until }
        return nil
    }

    func allowsPro(at now: Date) -> Bool {
        guard let deadline else { return false }
        return deadline > now
    }

    func canAddProfile(count: Int, at now: Date) -> Bool {
        count < Self.freeProfiles || allowsPro(at: now)
    }

    // Several grants can coexist, e.g. Family Sharing and a personal purchase.
    // Cancelling auto-renewal does not invalidate a paid period.
    static func resolve(_ records: [SubscriptionRecord], at now: Date) -> Self {
        var result: Self = .free
        for record in records where record.productID == monthlyID {
            guard record.verified, record.autoRenewable, let expiration = record.expiration else {
                if result == .free { result = .unconfirmed }
                continue
            }
            guard !record.revoked, !record.upgraded else { continue }
            let grace = expiration <= now
            let end = grace ? record.verifiedGraceUntil : expiration
            guard let end, end > now, end > (result.deadline ?? .distantPast) else { continue }
            result = .active(until: end, grace: grace)
        }
        return result
    }
}

struct SubscriptionRecord {
    let productID: String
    let verified: Bool
    let autoRenewable: Bool
    let expiration: Date?
    let revoked: Bool
    let upgraded: Bool
    let verifiedGraceUntil: Date?
    var transactionID: UInt64?
}

// MainActor can reenter during a StoreKit read. If a transaction arrives
// during that read, discard the old snapshot before publishing any result.
@MainActor
final class SubscriptionRefresh {
    private var running: Task<Void, Never>?
    private var changed = false

    func run(read: @escaping @MainActor () async -> [SubscriptionRecord],
             apply: @escaping @MainActor ([SubscriptionRecord]) -> Void) async {
        if let running {
            changed = true
            await running.value
            return
        }
        let task = Task { @MainActor in
            repeat {
                changed = false
                let snapshot = await read()
                if !changed { apply(snapshot) }
            } while changed
            running = nil
        }
        running = task
        await task.value
    }
}
