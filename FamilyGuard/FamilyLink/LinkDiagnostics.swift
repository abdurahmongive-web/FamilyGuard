import Foundation

enum LinkDelivery: Equatable {
    case pairing, noRules, queued, awaitingReply, interrupted, permission, failed
    case acknowledged, released, paused, inconsistent

    static let warningDelay: TimeInterval = 15 * 60

    init(_ state: LinkState) {
        let parent = state.identity.role == .parent
        guard state.connected else { self = .pairing; return }
        guard !state.needsRecoverySetup else { self = .paused; return }
        if parent && state.outbox.pending != nil { self = .queued; return }
        if !parent, let staged = state.installing, staged.stamp != state.receipt.stamp {
            self = .interrupted
            return
        }
        guard let policy = parent ? state.lastSent : state.lastReceived else {
            self = state.receipt.stamp == nil && state.receipt.result == .ready ? .noRules : .inconsistent
            return
        }
        guard policy.stamp.pair == state.identity.pair, state.receipt.pair == state.identity.pair else {
            self = .inconsistent
            return
        }
        guard state.receipt.stamp == policy.stamp else {
            self = parent ? .awaitingReply : .inconsistent
            return
        }
        switch state.receipt.result {
        case .failed: self = .failed
        case .permissionRequired: self = .permission
        case .ready: self = .inconsistent
        case .installed, .released:
            guard state.installing == nil, parent || state.installed == policy.stamp,
                  policy.disconnect == (state.receipt.result == .released) else {
                self = .inconsistent
                return
            }
            self = policy.disconnect ? .released : .acknowledged
        }
    }
}

extension LinkState {
    // Time each stage separately. Repeated checks must not hide a stalled command.
    private enum Wait: Equatable {
        case upload(LinkStamp), reply(LinkStamp), receipt(LinkReceipt)
    }

    private var wait: Wait? {
        if identity.role == .child { return dirty ? .receipt(receipt) : nil }
        if let pending = outbox.pending { return .upload(pending.stamp) }
        if let sent = lastSent, sent.stamp != receipt.stamp { return .reply(sent.stamp) }
        return nil
    }

    mutating func trackDelivery(from old: LinkState?, now: Date) {
        guard let wait else { deliveryStartedAt = nil; return }
        if let old, old.identity == identity, old.wait == wait,
           let since = old.deliveryStartedAt, since <= now {
            deliveryStartedAt = since
        } else {
            deliveryStartedAt = now
        }
    }

    func delayed(at now: Date, observedSince: Date) -> Bool {
        guard wait != nil else { return false }
        let since = deliveryStartedAt.flatMap { $0 <= now ? $0 : nil } ?? observedSince
        return now.timeIntervalSince(since) >= LinkDelivery.warningDelay
    }
}

enum AccountCheck: Equatable {
    case available, wrongAccount, unavailable, simulator
}

enum LocalPolicyCheck: Equatable {
    case notChecked, paused, storageUnavailable, mismatch, missingTimers, matches

    static func compare(settingsMatch: Bool, expected: Set<String>, active: Set<String>) -> Self {
        guard settingsMatch else { return .mismatch }
        guard expected.isSubset(of: active) else { return .missingTimers }
        return .matches
    }
}

// Bounded, per-device and memory-only. No messages, identifiers or raw errors.
struct LinkJournal {
    enum Event: Equatable {
        case synchronized, delivery(LinkDelivery), error(LinkFailure), account(AccountCheck)
    }

    struct Entry: Equatable {
        let time: Date
        let event: Event
    }

    private(set) var entries: [Entry] = []

    mutating func record(_ event: Event, at time: Date = Date()) {
        if entries.first?.event == event { entries.removeFirst() }
        entries.insert(Entry(time: time, event: event), at: 0)
        if entries.count > 20 { entries.removeLast() }
    }
}
