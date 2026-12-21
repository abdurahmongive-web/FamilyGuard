import Foundation

enum LinkFailure: Error {
    case account, invitation, authorization, conflict, invalidRules, monitoring, storage, unavailable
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

struct LinkReceipt: Codable, Equatable {
    enum Result: String, Codable { case ready, installed, permissionRequired, failed, released }
    let pair: UUID
    var stamp: LinkStamp?
    var result: Result = .ready
    var request: UUID?

    func confirms(_ policy: LinkStamp) -> Bool {
        pair == policy.pair && stamp == policy && result == .installed
    }
}

struct LinkEnvelope: Codable {
    let stamp: LinkStamp
    let rules: Data
    let disconnect: Bool
    let handledRequest: UUID?
}

// The receiver can retry a failed installation, but it must never apply an
// older policy after seeing a newer one, even if the new installation failed.
extension LinkReceipt {
    mutating func receive(_ message: LinkEnvelope, installed: inout LinkStamp?,
                          authorized: Bool, apply: () throws -> Void) throws {
        let fresh = try message.stamp.delivery(for: pair, after: installed)
        if let seen = stamp { _ = try message.stamp.delivery(for: pair, after: seen) }
        if result == .released && message.stamp != stamp { throw LinkFailure.conflict }
        stamp = message.stamp
        if !authorized {
            result = .permissionRequired
        } else if fresh || result == .permissionRequired || result == .failed {
            do {
                try apply()
                installed = message.stamp
                result = message.disconnect ? .released : .installed
                if message.handledRequest == request || message.disconnect { request = nil }
            } catch LinkFailure.authorization { result = .permissionRequired }
            catch { result = .failed }
        }
    }
}

// A timeout after server commit is a successful retry only if both the
// identifier and bytes match. Never overwrite another writer's changes.
struct LinkOutbox: Codable {
    var previous: LinkStamp?
    var pending: LinkEnvelope?

    mutating func enqueue(pair: UUID, rules: Data, disconnect: Bool, request: UUID?) throws {
        guard pending == nil, previous == nil || previous?.pair == pair,
              (previous?.revision ?? 0) < Int.max else { throw LinkFailure.conflict }
        let stamp = LinkStamp(pair: pair, revision: (previous?.revision ?? 0) + 1, change: UUID())
        pending = LinkEnvelope(stamp: stamp, rules: rules, disconnect: disconnect, handledRequest: request)
    }

    func needsWrite(over server: LinkEnvelope?) throws -> Bool {
        guard let pending else { return false }
        if let server, server.stamp == pending.stamp {
            guard server.rules == pending.rules, server.disconnect == pending.disconnect,
                  server.handledRequest == pending.handledRequest else { throw LinkFailure.conflict }
            return false
        }
        guard server?.stamp == previous else { throw LinkFailure.conflict }
        return true
    }
}
