import Foundation

func rejected(_ operation: () throws -> Void) {
    do { try operation(); fatalError("Accepted an invalid recovery transition") }
    catch LinkFailure.conflict {}
    catch PINFailure.missing {}
    catch { fatalError("Unexpected failure: \(error)") }
}

func restart(_ archive: LinkArchive) throws -> LinkArchive {
    try JSONDecoder().decode(LinkArchive.self, from: JSONEncoder().encode(archive))
}

func child(_ id: UUID, peer: String = "guardian") -> LinkState {
    LinkState(LinkIdentity(pair: id, role: .child, account: "child", peer: peer))
}

func guardian(_ pair: UUID) -> LinkState {
    var state = LinkState(LinkIdentity(pair: pair, role: .parent, account: "guardian", peer: "child"), profileID: UUID())
    state.connected = true
    return state
}

let now = Date(timeIntervalSince1970: 1900000000)
let pair = UUID()
let code = try RecoveryCode(pair: pair)
let other = try RecoveryCode(pair: UUID())
precondition(RecoveryCode.matches(code.text.lowercased().replacingOccurrences(of: "-", with: ""), verifier: code.verifier))
precondition(!RecoveryCode.matches("123456", verifier: code.verifier))
precondition(!RecoveryCode.matches(code.text, verifier: other.verifier))
let rebound = RecoveryVerifier(pair: UUID(), id: code.verifier.id, tag: code.verifier.tag)
precondition(!RecoveryCode.matches(code.text, verifier: rebound))

var parent = guardian(pair)
rejected { try parent.queueRecovery(other.verifier, emptyRules: Data()) }
try parent.queueRecovery(code.verifier, emptyRules: Data())
let initial = parent.latest!
let payload = try JSONEncoder().encode(initial)
precondition(!String(decoding: payload, as: UTF8.self).contains(code.text))
let message = try JSONDecoder().decode(LinkEnvelope.self, from: payload)
let installed = try child(pair).receiving(message, authorized: true, checkpoint: { _ in }) { _ in }
parent.lastSent = initial
parent.outbox = LinkOutbox(previous: initial.stamp)
precondition(!parent.recoveryConfirmed)
parent.receipt = installed.receipt
precondition(parent.recoveryConfirmed)
let snapshot = parent
try parent.queue(Data([1]), from: snapshot, disconnect: false, answer: false)
precondition(parent.latest?.recovery == code.verifier)
var rotation = snapshot
let replacement = try RecoveryCode(pair: pair)
try rotation.queueRecovery(replacement.verifier, emptyRules: Data())
let metadata = try installed.receiving(rotation.latest!, authorized: true, checkpoint: { _ in fatalError() }) { _ in fatalError() }
precondition(metadata.activeRecovery == replacement.verifier && metadata.receipt.confirms(rotation.latest!.stamp))
let failed = try installed.receiving(rotation.latest!, authorized: false, checkpoint: { _ in fatalError() }) { _ in fatalError() }
precondition(failed.activeRecovery == code.verifier)
let rotated = try failed.receiving(rotation.latest!, authorized: true, checkpoint: { _ in }) { _ in }
precondition(rotated.activeRecovery == replacement.verifier)
precondition(!RecoveryCode.matches(code.text, verifier: rotated.activeRecovery!))

var archive = try restart(LinkArchive().replacing(nil, with: installed))
for index in 1...3 {
    do {
        try archive.recover(code: "123456", pair: pair, now: now) { archive = try restart($0) }
        fatalError("Master PIN accepted")
    } catch let failure as PINFailure {
        precondition(failure == (index == 3 ? .locked(seconds: 120) : .incorrect(remaining: 3 - index)))
    }
}
do {
    try archive.recover(code: code.text, pair: pair, now: now) { _ in fatalError("Lockout lost") }
    fatalError("Missing lockout")
} catch PINFailure.locked(seconds: 120) {}
let later = now.addingTimeInterval(121)
do {
    try archive.recover(code: code.text, pair: pair, now: later) { _ in throw LinkFailure.storage }
    fatalError("Ignored write failure")
} catch LinkFailure.storage {}
precondition(archive.recovery == nil && archive.entries.count == 1)
try archive.recover(code: code.text, pair: pair, now: later) { archive = try restart($0) }
precondition(archive.recovery?.date == later && archive.entries.isEmpty)
rejected { try archive.recover(code: code.text, pair: pair, now: later) { _ in fatalError() } }
rejected { _ = try archive.replacing(installed, with: rotated) }
precondition(!archive.acceptsReplacement(installed.identity))
precondition(!archive.acceptsReplacement(child(UUID(), peer: "stranger").identity))

let newPair = UUID()
var next = child(newPair)
next.receipt.recoveredAt = archive.recovery?.date
archive = try restart(archive.replacing(nil, with: next))
var nextParent = guardian(newPair)
nextParent.receipt = next.receipt
let beforeSetup = nextParent
rejected { try nextParent.queue(Data([1]), from: beforeSetup, disconnect: false, answer: false) }
let fresh = try RecoveryCode(pair: newPair)
try nextParent.queueRecovery(fresh.verifier, emptyRules: Data())
var missing = nextParent.latest!
missing.recovery = nil
rejected { _ = try next.receiving(missing, authorized: true, checkpoint: { _ in fatalError() }) { _ in fatalError() } }
let rearmed = try next.receiving(nextParent.latest!, authorized: true, checkpoint: { _ in }) { _ in }
archive = try restart(archive.replacing(next, with: rearmed))
precondition(archive.recovery == nil && !archive.acceptsReplacement(installed.identity))
precondition(rearmed.receipt.recoveredAt == later && rearmed.activeRecovery == fresh.verifier)
precondition(!RecoveryCode.matches(code.text, verifier: fresh.verifier))
// A later ordinary release must not put the replacement pair back into setup.
let release = LinkEnvelope(stamp: LinkStamp(pair: newPair, revision: 2, change: UUID()),
                           rules: Data(), disconnect: true, handledRequest: nil)
let released = try rearmed.receiving(release, authorized: true, checkpoint: { _ in }) { _ in }
precondition(released.receipt.result == .released && !released.needsRecoverySetup && released.activeRecovery == nil)
let replay = try released.receiving(release, authorized: true, checkpoint: { _ in fatalError() }) { _ in fatalError() }
precondition(replay == released)
print("Offline recovery, rotation, lockout, crash safety, retired pairs and replacement passed")
