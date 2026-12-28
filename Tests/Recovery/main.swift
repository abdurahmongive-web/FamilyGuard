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
// A correct code for another profile is still an incorrect attempt here.
var foreign = archive
do {
    try foreign.recover(code: other.text, pair: pair, now: now) { foreign = try restart($0) }
    fatalError("Foreign code accepted")
} catch PINFailure.incorrect(remaining: 2) {}
precondition(foreign.entries.first?.recoveryFailures == 1 && foreign.recovery == nil)
var malformed = installed
malformed.recoveryFailures = -1
do {
    _ = try archive.replacing(installed, with: malformed)
    fatalError("Negative attempt count persisted")
} catch LinkFailure.storage {}
var downgraded = rotation.latest!
downgraded.recovery = nil
rejected { _ = try installed.receiving(downgraded, authorized: true, checkpoint: { _ in fatalError() }) { _ in fatalError() } }
let pendingBytes = try JSONEncoder().encode(rotation)
let resumed = try JSONDecoder().decode(LinkState.self, from: pendingBytes)
precondition(!resumed.recoveryConfirmed && resumed.latest?.recovery == replacement.verifier)
let replayed = try metadata.receiving(resumed.latest!, authorized: true, checkpoint: { _ in fatalError() }) { _ in fatalError() }
precondition(replayed == metadata)
for index in 1...3 {
    do {
        try archive.recover(code: "123456", pair: pair, now: now, ticks: 0) { archive = try restart($0) }
        fatalError("Master PIN accepted")
    } catch let failure as PINFailure {
        precondition(failure == (index == 3 ? .locked(seconds: 120) : .incorrect(remaining: 3 - index)))
    }
}
do {
    try archive.recover(code: code.text, pair: pair, now: now, ticks: 0) { _ in fatalError("Lockout lost") }
    fatalError("Missing lockout")
} catch PINFailure.locked(seconds: 120) {}
do {
    try archive.recover(code: code.text, pair: pair, now: now.addingTimeInterval(86400), ticks: 5_000_000_000) { _ in fatalError() }
    fatalError("Clock change bypassed lockout")
} catch PINFailure.locked(seconds: 115) {}
let later = now.addingTimeInterval(121)
do {
    try archive.recover(code: code.text, pair: pair, now: later, ticks: 121_000_000_000) { _ in throw LinkFailure.storage }
    fatalError("Ignored write failure")
} catch LinkFailure.storage {}
precondition(archive.recovery == nil && archive.entries.count == 1)
try archive.recover(code: code.text, pair: pair, now: later, ticks: 121_000_000_000) { archive = try restart($0) }
precondition(archive.recovery?.date == later && archive.entries.isEmpty)
let role = RoleAccess(saved: .parent, linked: archive.boundRole, linkAvailable: false)
precondition(role.effective == .child && !role.canSelect(.parent) && !role.canReset)
var forged = try JSONSerialization.jsonObject(with: JSONEncoder().encode(archive)) as! [String: Any]
forged.removeValue(forKey: "retiredPairs")
do {
    _ = try JSONDecoder().decode(LinkArchive.self, from: JSONSerialization.data(withJSONObject: forged))
    fatalError("Accepted recovery with missing retirement record")
} catch LinkFailure.storage {}
rejected { try archive.recover(code: code.text, pair: pair, now: later, ticks: 121_000_000_000) { _ in fatalError() } }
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
rejected { _ = try rearmed.receiving(rotation.latest!, authorized: true, checkpoint: { _ in fatalError() }) { _ in fatalError() } }
rejected { _ = try archive.replacing(nil, with: installed) }
precondition(!RecoveryCode.matches(code.text, verifier: fresh.verifier))
// A later ordinary release must not put the replacement pair back into setup.
let release = LinkEnvelope(stamp: LinkStamp(pair: newPair, revision: 2, change: UUID()),
                           rules: Data(), disconnect: true, handledRequest: nil)
let released = try rearmed.receiving(release, authorized: true, checkpoint: { _ in }) { _ in }
precondition(released.receipt.result == .released && !released.needsRecoverySetup && released.activeRecovery == nil)
let replay = try released.receiving(release, authorized: true, checkpoint: { _ in fatalError() }) { _ in fatalError() }
precondition(replay == released)
print("Offline recovery, rotation, lockout, crash safety, retired pairs and replacement passed")
