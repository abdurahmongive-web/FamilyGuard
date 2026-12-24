import Foundation

let now = Date(timeIntervalSince1970: 1_800_000_000)
let later = now.addingTimeInterval(3600)
let expired = now.addingTimeInterval(-30)
func record(id: String = SubscriptionAccess.monthlyID, verified: Bool = true, auto: Bool = true,
            end: Date? = later, revoked: Bool = false, upgraded: Bool = false, grace: Date? = nil) -> SubscriptionRecord {
    SubscriptionRecord(productID: id, verified: verified, autoRenewable: auto, expiration: end,
                       revoked: revoked, upgraded: upgraded, verifiedGraceUntil: grace)
}

func access(_ records: [SubscriptionRecord]) -> SubscriptionAccess {
    SubscriptionAccess.resolve(records, at: now)
}

precondition(access([]) == .free)
for state in [SubscriptionAccess.checking, .free, .unconfirmed] {
    precondition(!state.allowsPro(at: now))
    precondition(state.canAddProfile(count: 0, at: now))
    precondition(!state.canAddProfile(count: 1, at: now))
    precondition(!state.canAddProfile(count: 3, at: now))
}
precondition(access([record(id: "other")]) == .free)
precondition(access([record(verified: false)]) == .unconfirmed)
precondition(access([record(auto: false)]) == .unconfirmed)
precondition(access([record(end: nil)]) == .unconfirmed)
precondition(access([record(end: now)]) == .free)
precondition(access([record(end: expired)]) == .free)
precondition(access([record(revoked: true)]) == .free)
precondition(access([record(upgraded: true)]) == .free)
precondition(access([record(end: expired, grace: later)]) == .active(until: later, grace: true))
precondition(access([record(end: expired, grace: now)]) == .free)
precondition(access([record(end: expired, revoked: true, grace: later)]) == .free)
precondition(access([record(verified: false, end: expired, grace: later)]) == .unconfirmed)
let active = access([record()])
precondition(active == .active(until: later, grace: false))
precondition(active.canAddProfile(count: 12, at: now))
precondition(!active.canAddProfile(count: 1, at: later))
for other in [record(verified: false), record(revoked: true), record(end: expired), record(id: "other")] {
    precondition(access([other, record()]) == active && access([record(), other]) == active)
}

var changes = SubscriptionChanges()
var previousGrant = record()
previousGrant.transactionID = 100
var separateGrant = record()
separateGrant.transactionID = 101
changes.invalidate(100, signedAt: now)
precondition(access(changes.filter([previousGrant])) == .free)
precondition(access(changes.filter([previousGrant, separateGrant])) == active)
changes.confirm(100, signedAt: expired)
precondition(access(changes.filter([previousGrant])) == .free)
changes.confirm(100, signedAt: later)
precondition(access(changes.filter([previousGrant])) == active)

// Freeze the first read while a refund arrives. No observer may receive
// the stale active result, including the first caller awaiting completion.
@MainActor
func testOverlap() async {
    let refresh = SubscriptionRefresh()
    var stalled: CheckedContinuation<Void, Never>?
    var reads = 0
    var answers: [SubscriptionAccess] = []
    let read: @MainActor () async -> [SubscriptionRecord] = {
        reads += 1
        if reads == 1 {
            await withCheckedContinuation { stalled = $0 }
            return [record()]
        }
        return [record(revoked: true)]
    }
    let apply: @MainActor ([SubscriptionRecord]) -> Void = { answers.append(access($0)) }
    let first = Task { await refresh.run(read: read, apply: apply) }
    while stalled == nil { await Task.yield() }
    Task { @MainActor in stalled?.resume() }
    await refresh.run(read: read, apply: apply)
    await first.value
    precondition(reads == 2 && answers == [.free])
    await refresh.run(read: { [record()] }, apply: apply)
    precondition(answers == [.free, active])
}
await testOverlap()

// Keep the published plan contract independent of transaction code.
struct Configuration: Decodable {
    struct Group: Decodable {
        struct Plan: Decodable {
            let productID: String
            let displayPrice: String
            let recurringSubscriptionPeriod: String
            let familyShareable: Bool
            let type: String
        }
        let subscriptions: [Plan]
    }
    let subscriptionGroups: [Group]
}
let config = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: URL(fileURLWithPath: "FamilyGuard.storekit")))
let plans = config.subscriptionGroups.flatMap(\.subscriptions)
precondition(plans.count == 1 && plans[0].productID == SubscriptionAccess.monthlyID)
precondition(plans[0].displayPrice == "4.99" && plans[0].recurringSubscriptionPeriod == "P1M")
precondition(plans[0].type == "RecurringSubscription" && plans[0].familyShareable)
print("Passed: subscription contract, expiry, refund, grace, profile gate and overlapping refreshes")
