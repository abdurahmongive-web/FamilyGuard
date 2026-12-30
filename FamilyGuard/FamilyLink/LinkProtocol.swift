import Foundation

enum LinkFailure: Error {
    case account, invitation, duplicatePeer, rewardLimit, authorization, conflict, invalidRules, monitoring, storage, unavailable
}

// A new generation also invalidates work from an earlier sign-in to the
// same account. Never persist account IDs in the diagnostic journal.
@MainActor
final class LinkAccountSession {
    private(set) var generation = UUID()

    func invalidate() { generation = UUID() }

    func requireCurrent(_ captured: UUID) throws {
        guard generation == captured else { throw LinkFailure.account }
        try Task.checkCancellation()
    }

    func account(_ captured: UUID, expected: String?,
                 lookup: () async throws -> String) async throws -> String {
        try requireCurrent(captured)
        let actual = try await lookup()
        try requireCurrent(captured)
        guard !actual.isEmpty, expected == nil || expected == actual else { throw LinkFailure.account }
        return actual
    }
}

// The system push callback must complete once, even when a CloudKit
// operation outlives the background window. Its local queue stays intact.
@MainActor
final class LinkRefreshCompletion {
    private var callback: ((Bool) -> Void)?

    init(_ callback: @escaping (Bool) -> Void) { self.callback = callback }

    func finish(_ success: Bool) {
        guard let callback else { return }
        self.callback = nil
        callback(success)
    }

    func expire(after nanoseconds: UInt64 = 20_000_000_000) async {
        do { try await Task.sleep(nanoseconds: nanoseconds) }
        catch { return }
        finish(false)
    }
}

// A pair has exactly two independent, owner-written streams. A receipt is
// meaningful only for the exact policy, not just an equal version number.
struct LinkStamp: Codable, Equatable {
    let pair: UUID
    let revision: Int
    let change: UUID

    func delivery(for expectedPair: UUID, after previous: LinkStamp?) throws -> Bool {
        guard pair == expectedPair, revision > 0 else { throw LinkFailure.conflict }
        guard let previous else { return true }
        guard previous.pair == pair else { throw LinkFailure.conflict }
        if self == previous { return false }
        guard revision > previous.revision else { throw LinkFailure.conflict }
        return true
    }
}

// The code stays with the guardian. Only the per-pair verifier travels in a policy.
struct RecoveryVerifier: Codable, Equatable {
    let pair: UUID
    let id: UUID
    let tag: Data

    func validate(for expected: UUID) throws {
        guard pair == expected, tag.count == 32 else { throw LinkFailure.conflict }
    }
}

struct LinkReceipt: Codable, Equatable {
    enum Result: String, Codable { case ready, installed, permissionRequired, failed, released }
    let pair: UUID
    var stamp: LinkStamp?
    var result: Result = .ready
    var request: UUID?
    // Ordered independently of the policy revision. Missing on v1 devices.
    var sequence: Int?
    // nil means a client that has not yet announced quest support.
    var submittedQuests: [UUID]?
    var recoveryID: UUID?
    var recoveredAt: Date?

    mutating func submit(_ id: UUID, for message: LinkEnvelope) throws {
        guard confirms(message.stamp), !message.disconnect,
              let board = message.quests, board.pair == pair, board.openIDs.contains(id),
              let ids = submittedQuests, !ids.contains(id), ids.count < QuestBoard.activeLimit
        else { throw LinkFailure.conflict }
        try advance()
        submittedQuests = ids + [id]
    }

    private mutating func advance() throws {
        let current = sequence ?? 0
        guard current >= 0, current < Int.max else { throw LinkFailure.conflict }
        sequence = current + 1
    }

    mutating func askForTime() throws {
        guard request == nil, result != .released else { throw LinkFailure.conflict }
        try advance()
        request = UUID()
    }

    mutating func recordPermissionLoss() throws {
        guard stamp != nil, result != .released, result != .permissionRequired else { return }
        try advance()
        result = .permissionRequired
    }

    func needsWrite(over server: LinkReceipt?) throws -> Bool {
        try validate(for: pair)
        guard let server else { return true }
        try server.validate(for: pair)
        if self == server { return false }
        guard server.pair == pair, server.result != .released else { throw LinkFailure.conflict }
        if server.stamp != stamp {
            guard let stamp, try stamp.delivery(for: pair, after: server.stamp) else { throw LinkFailure.conflict }
        } else if try !accepts(for: pair, sent: stamp, after: server) {
            throw LinkFailure.conflict
        }
        return true
    }

    func confirms(_ policy: LinkStamp) -> Bool {
        pair == policy.pair && stamp == policy && result == .installed
    }

    // Apply the same shape checks to stored and incoming receipts.
    func validate(for expectedPair: UUID) throws {
        guard pair == expectedPair, stamp == nil || stamp?.pair == pair,
              (stamp?.revision ?? 1) > 0, (sequence ?? 1) > 0,
              (stamp == nil) == (result == .ready),
              result != .ready || recoveryID == nil,
              result != .released || (request == nil && recoveryID == nil && submittedQuests == nil)
        else { throw LinkFailure.conflict }
        if let ids = submittedQuests {
            guard ids.count <= QuestBoard.activeLimit, Set(ids).count == ids.count else { throw LinkFailure.conflict }
        }
    }

    // A reply may be delayed or repeated. It can describe only the latest
    // policy that this guardian actually sent to this child.
    func accepts(for expectedPair: UUID, sent: LinkStamp?, after current: LinkReceipt?) throws -> Bool {
        try validate(for: expectedPair)
        guard stamp == sent else {
            if let stamp, let sent, stamp.revision < sent.revision { return false }
            if stamp == nil && sent != nil { return false }
            throw LinkFailure.conflict
        }
        guard let current else { return true }
        guard current.pair == pair else { throw LinkFailure.conflict }
        if current.result == .released { return self == current }
        guard current.stamp == stamp else { return true }
        if let known = current.sequence {
            guard let sequence, sequence >= known else { return false }
            if sequence == known && self != current { throw LinkFailure.conflict }
        } else if sequence == nil {
            // Legacy replies cannot prove the order of two different statuses.
            if current.result == .installed && result == .failed { return false }
            if current.result == .permissionRequired && result == .installed { return false }
        }
        return true
    }
}

struct LinkEnvelope: Codable, Equatable {
    let stamp: LinkStamp
    let rules: Data
    let disconnect: Bool
    let handledRequest: UUID?
    var quests: QuestBoard?
    var recovery: RecoveryVerifier?
}

// The receiver can retry a failed installation, but it must never apply an
// older policy after seeing a newer one, even if the new installation failed.
extension LinkReceipt {
    mutating func receive(_ message: LinkEnvelope, installed: inout LinkStamp?,
                          authorized: Bool, previous: LinkEnvelope? = nil,
                          beforeApply: () throws -> Void = {},
                          apply: () throws -> Void) throws {
        if let previous, previous.stamp == message.stamp && previous != message {
            throw LinkFailure.conflict
        }
        try message.quests?.validate(for: pair)
        try message.recovery?.validate(for: pair)
        let fresh = try message.stamp.delivery(for: pair, after: installed)
        if let seen = stamp { _ = try message.stamp.delivery(for: pair, after: seen) }
        if result == .released {
            guard message.stamp == stamp, message.disconnect else { throw LinkFailure.conflict }
            return
        }
        let before = self
        if stamp != message.stamp { sequence = nil }
        guard (sequence ?? 0) < Int.max else { throw LinkFailure.conflict }
        stamp = message.stamp
        if !authorized {
            result = .permissionRequired
        } else if !fresh && result == .permissionRequired {
            // Previously installed selections may have been invalidated by revocation.
            // Require a new policy instead of certifying the old one again.
            return
        } else if fresh || result == .permissionRequired || result == .failed {
            // A failed checkpoint must abort the operation, not generate a receipt.
            try beforeApply()
            do {
                try apply()
                installed = message.stamp
                recoveryID = message.disconnect ? nil : message.recovery?.id
                result = message.disconnect ? .released : .installed
                if message.handledRequest == request || message.disconnect { request = nil }
            } catch LinkFailure.authorization { result = .permissionRequired }
            catch { result = .failed }
        }
        if result == .installed {
            let open = message.quests?.openIDs ?? []
            submittedQuests = (submittedQuests ?? []).filter { open.contains($0) }
        } else if result == .released {
            submittedQuests = nil
        }
        if self != before { try advance() }
    }
}

// The initial path is a baseline, not a reconnect. A new path after an
// outage also wakes links that exhausted their timed retry budget.
struct LinkConnectivity {
    private var available: Bool?

    mutating func reconnected(available now: Bool) -> Bool {
        defer { available = now }
        return now && available == false
    }
}

// A timeout after server commit is a successful retry only if both the
// identifier and bytes match. Never overwrite another writer's changes.
struct LinkOutbox: Codable, Equatable {
    var previous: LinkStamp?
    var pending: LinkEnvelope?

    mutating func enqueue(pair: UUID, rules: Data, disconnect: Bool, request: UUID?, quests: QuestBoard? = nil) throws {
        try quests?.validate(for: pair)
        guard pending == nil, previous == nil || previous?.pair == pair,
              (previous?.revision ?? 0) < Int.max else { throw LinkFailure.conflict }
        let stamp = LinkStamp(pair: pair, revision: (previous?.revision ?? 0) + 1, change: UUID())
        pending = LinkEnvelope(stamp: stamp, rules: rules, disconnect: disconnect, handledRequest: request, quests: disconnect ? nil : quests)
    }

    func needsWrite(over server: LinkEnvelope?) throws -> Bool {
        guard let pending else { return false }
        if let server, server.stamp == pending.stamp {
            guard server == pending else { throw LinkFailure.conflict }
            return false
        }
        guard server?.stamp == previous else { throw LinkFailure.conflict }
        return true
    }
}

// Work on a snapshot. The caller persists the entire result only after the
// conditional CloudKit write (or verification of an earlier commit) succeeds.
struct GuardianSync {
    var outbox: LinkOutbox
    var lastSent: LinkEnvelope?
    var receipt: LinkReceipt
    var reportedAt: Date?

    @MainActor
    func reconcile(pair: UUID, incoming: LinkReceipt?, modifiedAt: Date?,
                   send: (LinkEnvelope, (Data?) throws -> Bool) async throws -> Void) async throws -> GuardianSync {
        guard receipt.pair == pair, outbox.previous == lastSent?.stamp,
              lastSent == nil || lastSent?.stamp.pair == pair else { throw LinkFailure.conflict }
        var updated = self
        let pending = outbox.pending
        let answersPending = pending != nil && incoming?.stamp == pending?.stamp
        let expected = answersPending ? pending : lastSent
        if let incoming, try incoming.accepts(for: pair, sent: expected?.stamp, after: receipt) {
            guard !(incoming.result == .released && expected?.disconnect != true),
                  !(incoming.result == .installed && expected?.disconnect == true) else {
                throw LinkFailure.conflict
            }
            if incoming.result == .installed, let id = incoming.recoveryID,
               id != expected?.recovery?.id { throw LinkFailure.conflict }
            if let event = receipt.recoveredAt, incoming.recoveredAt != event { throw LinkFailure.conflict }
            updated.receipt = incoming
            if incoming != receipt || reportedAt == nil || (modifiedAt ?? .distantPast) > (reportedAt ?? .distantPast) {
                updated.reportedAt = modifiedAt
            }
        }
        if let pending {
            guard pending.stamp.pair == pair, lastSent?.disconnect != true,
                  try pending.stamp.delivery(for: pair, after: outbox.previous) else { throw LinkFailure.conflict }
            var checked = false
            try await send(pending) { data in
                let server = try data.map { try JSONDecoder().decode(LinkEnvelope.self, from: $0) }
                // A reply alone cannot prove that our pending bytes were committed.
                if answersPending && server != pending { throw LinkFailure.conflict }
                if server != pending && server != lastSent { throw LinkFailure.conflict }
                let write = try outbox.needsWrite(over: server)
                checked = true
                return write
            }
            guard checked else { throw LinkFailure.conflict }
            updated.lastSent = pending
            updated.outbox.previous = pending.stamp
            updated.outbox.pending = nil
        }
        return updated
    }
}
