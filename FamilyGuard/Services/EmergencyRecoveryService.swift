import Foundation

extension LinkArchive {
    // Both failed attempts and successful consumption must commit before the UI
    // reports an outcome. Serialize with all other archive mutations on the caller.
    func recover(code: String, pair: UUID, now: Date, ticks: UInt64 = AttemptClock.ticks, commit: (LinkArchive) throws -> Void) throws {
        guard var child = entry(for: nil), child.identity.role == .child, recovery == nil,
              child.identity.pair == pair, let verifier = child.activeRecovery,
              verifier.pair == pair else { throw PINFailure.missing }
        let intervals = [120, 300, 900, 1800, 3600]
        if let start = child.retryStartTicks {
            guard let failures = child.recoveryFailures, (3...15).contains(failures),
                  failures % 3 == 0 else { throw LinkFailure.storage }
            let remaining = AttemptClock.remaining(start: start, ticks: ticks, duration: intervals[failures / 3 - 1])
            if remaining > 0 { throw PINFailure.locked(seconds: remaining) }
        } else if let until = child.retryAfter, until > now {
            throw PINFailure.locked(seconds: Int(min(ceil(until.timeIntervalSince(now)), 3600)))
        }
        if RecoveryCode.matches(code, verifier: verifier) {
            try commit(detaching(child, at: now))
            return
        }
        let count = min(max(0, child.recoveryFailures ?? 0), 14) + 1
        child.recoveryFailures = count
        let delay = count % 3 == 0 ? intervals[count / 3 - 1] : 0
        child.retryStartTicks = delay > 0 ? ticks : nil
        child.retryAfter = delay > 0 ? now.addingTimeInterval(TimeInterval(delay)) : nil
        try commit(replacing(entry(for: nil), with: child))
        if delay > 0 { throw PINFailure.locked(seconds: delay) }
        throw PINFailure.incorrect(remaining: 3 - count % 3)
    }
}
