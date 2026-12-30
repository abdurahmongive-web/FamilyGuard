import Foundation

struct LinkIdentity: Codable, Equatable {
    let pair: UUID
    let role: UserRole
    let account: String
    let peer: String
}

struct LinkState: Codable, Equatable {
    let identity: LinkIdentity
    var profileID: UUID?
    var invitation: URL?
    var connected = false
    var outbox = LinkOutbox()
    var lastSent: LinkEnvelope?
    var receipt: LinkReceipt
    var reportedAt: Date?
    // Local only. Older archives have no reliable start time.
    var deliveryStartedAt: Date?
    var dirty = false
    var installed: LinkStamp?
    var lastReceived: LinkEnvelope?
    // Present only between the durable pre-install write and a completed install.
    // Optional so archives saved before this field existed remain readable.
    var installing: LinkEnvelope?
    // A failed or interrupted update never replaces the last working verifier.
    var activeRecovery: RecoveryVerifier?
    var recoveryFailures: Int?
    var retryAfter: Date?
    var retryStartTicks: UInt64?

    var needsRecoverySetup: Bool {
        receipt.result != .released && receipt.recoveredAt != nil && receipt.recoveryID == nil
    }

    var recoveryConfirmed: Bool {
        guard let message = latest, let verifier = message.recovery else { return false }
        return receipt.confirms(message.stamp) && receipt.recoveryID == verifier.id
    }

    mutating func queueRecovery(_ verifier: RecoveryVerifier, emptyRules: Data) throws {
        try verifier.validate(for: identity.pair)
        guard identity.role == .parent, profileID != nil, connected, latest?.disconnect != true,
              receipt.result != .released else { throw LinkFailure.conflict }
        try outbox.enqueue(pair: identity.pair, rules: needsRecoverySetup ? emptyRules : lastSent?.rules ?? emptyRules,
                           disconnect: false, request: lastSent?.handledRequest, quests: lastSent?.quests)
        outbox.pending?.recovery = verifier
    }

    init(_ link: LinkIdentity, profileID: UUID? = nil) {
        self.profileID = profileID
        identity = link
        receipt = LinkReceipt(pair: link.pair)
    }

    var code: String { invitation?.dataRepresentation.base64EncodedString() ?? "" }
    var latest: LinkEnvelope? { outbox.pending ?? lastSent }

    var questMessage: LinkEnvelope? { identity.role == .parent ? latest : lastReceived }

    var canChangeQuests: Bool {
        guard !needsRecoverySetup, connected, installing == nil, let message = questMessage, !message.disconnect,
              receipt.confirms(message.stamp), receipt.submittedQuests != nil,
              message.stamp.pair == identity.pair else { return false }
        return identity.role == .parent ? (profileID != nil && outbox.pending == nil) : installed == message.stamp
    }

    func receiving(_ message: LinkEnvelope, authorized: Bool,
                   checkpoint: (LinkState) throws -> Void,
                   apply: (Bool) throws -> Void) throws -> LinkState {
        guard identity.role == .child, identity.pair == receipt.pair else { throw LinkFailure.conflict }
        if (needsRecoverySetup || (activeRecovery != nil && !message.disconnect)) && message.recovery == nil { throw LinkFailure.conflict }
        if let installing {
            // Never replay an older snapshot or substitute bytes after a crash.
            if try !message.stamp.delivery(for: identity.pair, after: installing.stamp),
               message != installing { throw LinkFailure.conflict }
        }
        // Changing just the verifier needs a single archive write. Reinstalling
        // identical rules here could reset local exceptions or a bonus.
        let onlyRecovery: Bool
        if let previous = lastReceived, installing == nil, receipt.confirms(previous.stamp),
           installed == previous.stamp, !message.disconnect, message.recovery != nil,
           message.recovery != previous.recovery {
            onlyRecovery = message.rules == previous.rules && message.quests == previous.quests &&
                message.handledRequest == previous.handledRequest
        } else {
            onlyRecovery = false
        }
        var next = self
        var staged = self
        try next.receipt.receive(message, installed: &next.installed, authorized: authorized,
                                 previous: lastReceived, beforeApply: {
            if onlyRecovery { return }
            staged.installing = message
            if staged != self { try checkpoint(staged) }
        }) {
            if !onlyRecovery { try apply(installing != nil) }
            staged.installing = nil
        }
        next.installing = staged.installing
        if next.receipt.confirms(message.stamp), let verifier = message.recovery,
           next.activeRecovery != verifier {
            next.activeRecovery = verifier
            next.recoveryFailures = nil
            next.retryAfter = nil
            next.retryStartTicks = nil
        }
        if next.receipt.result == .released {
            next.activeRecovery = nil
            next.recoveryFailures = nil
            next.retryAfter = nil
            next.retryStartTicks = nil
        }
        next.lastReceived = message
        next.connected = true
        next.invitation = nil
        next.dirty = dirty || receipt != next.receipt
        return next
    }

    // After a release the guardian can already have removed its zone. Even
    // a lost response to our last write must be recoverable from our own zone.
    func needsPolicyRead() throws -> Bool {
        guard identity.role == .child, receipt.result == .released else { return true }
        guard connected, installing == nil, let message = lastReceived, message.disconnect,
              message.stamp.pair == identity.pair, receipt.pair == identity.pair,
              installed == message.stamp, receipt.stamp == installed else { throw LinkFailure.conflict }
        return false
    }

    @MainActor
    func sendingReceipt(_ send: (Data, (Data?) throws -> Bool) async throws -> Void) async throws -> LinkState {
        guard identity.role == .child, dirty else { throw LinkFailure.conflict }
        try receipt.validate(for: identity.pair)
        var checked = false
        try await send(JSONEncoder().encode(receipt)) { data in
            let current = try data.map { try JSONDecoder().decode(LinkReceipt.self, from: $0) }
            let write = try receipt.needsWrite(over: current)
            checked = true
            return write
        }
        guard checked else { throw LinkFailure.conflict }
        var sent = self
        sent.dirty = false
        return sent
    }

    // Each side persists one direction of policy data. Distinguish a valid
    // older receipt or interrupted checkpoint from an inconsistent archive.
    fileprivate func validateStreams() throws {
        try receipt.validate(for: identity.pair)
        switch identity.role {
        case .parent:
            guard !dirty, installed == nil, installing == nil, lastReceived == nil,
                  connected || (lastSent == nil && outbox.pending == nil) else { throw LinkFailure.conflict }
            if let queued = outbox.pending {
                guard lastSent?.disconnect != true,
                      try queued.stamp.delivery(for: identity.pair, after: lastSent?.stamp)
                else { throw LinkFailure.conflict }
            }
            if let ack = receipt.stamp {
                guard let sent = lastSent,
                      ack == sent.stamp || ack.revision < sent.stamp.revision else { throw LinkFailure.conflict }
                if receipt.result == .released {
                    guard ack == sent.stamp, sent.disconnect else { throw LinkFailure.conflict }
                }
                if receipt.result == .installed && ack == sent.stamp {
                    guard !sent.disconnect, receipt.recoveryID == nil || receipt.recoveryID == sent.recovery?.id
                    else { throw LinkFailure.conflict }
                }
            }
        case .child:
            guard lastSent == nil, outbox.previous == nil, outbox.pending == nil,
                  receipt.stamp == lastReceived?.stamp else { throw LinkFailure.conflict }
            if let installed {
                guard let seen = receipt.stamp, installed == seen || installed.revision < seen.revision
                else { throw LinkFailure.conflict }
            }
            if receipt.result == .installed || receipt.result == .released {
                guard connected, let message = lastReceived, installed == message.stamp,
                      message.disconnect == (receipt.result == .released) else { throw LinkFailure.conflict }
                // A new checkpoint may still carry the last successful receipt.
                if receipt.result == .released && installing != nil { throw LinkFailure.conflict }
            }
        }
    }

    var submitted: Set<UUID> {
        guard let message = questMessage, receipt.confirms(message.stamp), let quests = message.quests
        else { return [] }
        return quests.openIDs.intersection(receipt.submittedQuests ?? [])
    }

    // Transform only the bonus field in the previously sent policy. Callers
    // cannot supply new restrictions or choose a reward when reviewing a task.
    mutating func changeQuest(_ action: QuestAction, from displayed: LinkState, now: Date,
                              currentBonus: Date?, encodeBonus: (Date) throws -> Data) throws {
        guard canChangeQuests, identity == displayed.identity, profileID == displayed.profileID,
              let message = questMessage, displayed.questMessage == message else { throw LinkFailure.conflict }
        if case .submit(let id) = action {
            guard identity.role == .child else { throw LinkFailure.conflict }
            try receipt.submit(id, for: message)
            dirty = true
            return
        }
        guard identity.role == .parent else { throw LinkFailure.conflict }
        var board = message.quests ?? QuestBoard(pair: identity.pair)
        var payload = message.rules
        switch action {
        case .create(let title, let minutes):
            try board.create(title: title, minutes: minutes, now: now)
        case .decide(let id, let decision):
            guard submitted.contains(id) == displayed.submitted.contains(id) else { throw LinkFailure.conflict }
            let deadline = try board.decide(id: id, decision: decision, submitted: submitted,
                                            currentBonus: currentBonus, now: now)
            if decision == .approved, let deadline { payload = try encodeBonus(deadline) }
        case .submit: throw LinkFailure.conflict
        }
        guard payload.count < 500_000 else { throw LinkFailure.invalidRules }
        try outbox.enqueue(pair: identity.pair, rules: payload, disconnect: false,
                           request: message.handledRequest, quests: board)
        outbox.pending?.recovery = message.recovery
    }

    // Capture the recipient and the displayed request before leaving the editor.
    mutating func queue(_ payload: Data, from displayed: LinkState, disconnect: Bool, answer: Bool) throws {
        guard !needsRecoverySetup, identity.role == .parent, connected, identity == displayed.identity,
              profileID != nil, profileID == displayed.profileID,
              latest?.stamp == displayed.latest?.stamp, latest?.disconnect != true,
              !answer || (receipt.request != nil && receipt.request == displayed.receipt.request &&
                          receipt.request != lastSent?.handledRequest) else { throw LinkFailure.conflict }
        try outbox.enqueue(pair: identity.pair, rules: payload, disconnect: disconnect,
                           request: answer ? receipt.request : lastSent?.handledRequest, quests: lastSent?.quests)
        if !disconnect { outbox.pending?.recovery = lastSent?.recovery }
    }
}

// Only this local archive contains profile IDs. CloudKit records keep their
// original pair IDs, including when a legacy connection is assigned a name.
struct LinkArchive: Codable {
    private(set) var entries: [LinkState] = []
    private let version: Int
    struct RecoveryEvent: Codable, Equatable {
        let former: LinkIdentity
        let date: Date
    }
    private(set) var recovery: RecoveryEvent?
    private(set) var retiredPairs: Set<UUID>?
    private enum CodingKeys: String, CodingKey { case version, entries, recovery, retiredPairs }

    var boundRole: UserRole? { recovery == nil ? entries.first?.identity.role : .child }

    func acceptsReplacement(_ link: LinkIdentity) -> Bool {
        guard retiredPairs?.contains(link.pair) != true else { return false }
        guard let recovery else { return true }
        return link.role == .child && recovery.former.account == link.account &&
               recovery.former.peer == link.peer && recovery.former.pair != link.pair
    }

    // Consumption, detachment and the recovery event share one atomic archive write.
    func detaching(_ child: LinkState, at date: Date) throws -> Self {
        guard entries == [child], child.identity.role == .child, child.activeRecovery != nil,
              recovery == nil else { throw LinkFailure.conflict }
        var updated = self
        updated.entries = []
        updated.recovery = RecoveryEvent(former: child.identity, date: date)
        updated.retiredPairs = (retiredPairs ?? []).union([child.identity.pair])
        return updated
    }

    init() { version = 2 }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        version = 2
        if fields.contains(.version) || fields.contains(.entries) {
            guard try fields.decode(Int.self, forKey: .version) == version else { throw LinkFailure.storage }
            entries = try fields.decode([LinkState].self, forKey: .entries)
            recovery = try fields.decodeIfPresent(RecoveryEvent.self, forKey: .recovery)
            retiredPairs = try fields.decodeIfPresent(Set<UUID>.self, forKey: .retiredPairs)
        } else {
            var legacy = try LinkState(from: decoder)
            legacy.profileID = nil
            entries = [legacy]
        }
        try validate()
    }

    func entry(for profileID: UUID?) -> LinkState? {
        entries.first { $0.profileID == profileID }
    }

    private func validate() throws {
        if let recovery {
            guard recovery.former.role == .child, retiredPairs?.contains(recovery.former.pair) == true
            else { throw LinkFailure.storage }
        }
        guard let first = entries.first?.identity else { return }
        var pairs = Set<UUID>()
        var profiles = Set<UUID?>()
        var peers = Set<String>()
        for value in entries {
            let id = value.identity
            try value.validateStreams()
            guard acceptsReplacement(id), recovery == nil || value.receipt.recoveredAt == recovery?.date,
                  value.activeRecovery == nil || (id.role == .child && value.connected && value.receipt.result != .released)
            else { throw LinkFailure.conflict }
            let failures = value.recoveryFailures ?? 0
            guard (0...15).contains(failures),
                  failures == 0 || value.activeRecovery != nil,
                  (value.retryAfter != nil) == (failures > 0 && failures % 3 == 0),
                  value.retryStartTicks == nil || value.retryAfter != nil else { throw LinkFailure.storage }
            if id.role == .child {
                guard value.receipt.recoveryID == value.activeRecovery?.id else { throw LinkFailure.storage }
                if value.receipt.result == .installed {
                    guard value.activeRecovery == value.lastReceived?.recovery else { throw LinkFailure.storage }
                }
            }
            try value.activeRecovery?.validate(for: id.pair)
            for message in [value.installing, value.lastReceived, value.lastSent, value.outbox.pending] {
                try message?.recovery?.validate(for: id.pair)
            }
            try value.lastReceived?.quests?.validate(for: id.pair)
            if let pending = value.installing {
                guard id.role == .child, pending.stamp.pair == id.pair,
                      try pending.stamp.delivery(for: id.pair, after: value.installed)
                else { throw LinkFailure.conflict }
                try pending.quests?.validate(for: id.pair)
            }
            try value.lastSent?.quests?.validate(for: id.pair)
            try value.outbox.pending?.quests?.validate(for: id.pair)
            let stamps = [value.installed, value.receipt.stamp, value.lastReceived?.stamp,
                          value.outbox.previous, value.outbox.pending?.stamp, value.lastSent?.stamp]
            guard id.account == first.account, id.role == first.role, id.account != id.peer,
                  !id.account.isEmpty, !id.peer.isEmpty,
                  id.role == .parent || (entries.count == 1 && value.profileID == nil),
                  pairs.insert(id.pair).inserted, profiles.insert(value.profileID).inserted,
                  peers.insert(id.peer).inserted, value.receipt.pair == id.pair,
                  value.outbox.previous == value.lastSent?.stamp,
                  stamps.compactMap({ $0 }).allSatisfy({ $0.pair == id.pair && $0.revision > 0 })
            else { throw LinkFailure.conflict }
        }
    }

    // Merge with the latest archive after each await. A stale worker can
    // neither revive a deleted connection nor overwrite another child's data.
    func replacing(_ old: LinkState?, with next: LinkState?) throws -> Self {
        var result = self
        if let old {
            guard let index = entries.firstIndex(of: old) else { throw LinkFailure.conflict }
            if let next {
                guard old.identity == next.identity, old.profileID == next.profileID else { throw LinkFailure.conflict }
                result.entries[index] = next
            } else {
                result.entries.remove(at: index)
            }
        } else {
            guard let next, next.identity.role == .child || next.profileID != nil else { throw LinkFailure.conflict }
            result.entries.append(next)
        }
        try result.validate()
        if result.recovery != nil, let next, let verifier = next.activeRecovery,
           next.receipt.recoveryID == verifier.id, next.receipt.result == .installed {
            result.recovery = nil
        }
        return result
    }

    func assigning(pair: UUID, to profile: UUID, profiles: Set<UUID>) throws -> Self {
        guard profiles.contains(profile), let index = entries.firstIndex(where: { $0.identity.pair == pair }),
              entries[index].identity.role == .parent,
              entries[index].profileID.map({ !profiles.contains($0) }) ?? true else { throw LinkFailure.conflict }
        var result = self
        result.entries[index].profileID = profile
        try result.validate()
        return result
    }
}
