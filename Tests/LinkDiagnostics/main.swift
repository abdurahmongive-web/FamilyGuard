import Foundation

let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
let pair = UUID()
var parent = LinkState(LinkIdentity(pair: pair, role: .parent, account: "private-parent", peer: "private-child"),
                       profileID: UUID())
precondition(LinkDelivery(parent) == .pairing)
parent.connected = true
precondition(LinkDelivery(parent) == .noRules)
let before = parent
try parent.queue(Data([1]), from: before, disconnect: false, answer: false)
parent.trackDelivery(from: before, now: start)
precondition(LinkDelivery(parent) == .queued)
precondition(!parent.delayed(at: start.addingTimeInterval(899), observedSince: start))
precondition(parent.delayed(at: start.addingTimeInterval(900), observedSince: start))
let encoded = try JSONEncoder().encode(LinkArchive().replacing(nil, with: parent))
let reopened = try JSONDecoder().decode(LinkArchive.self, from: encoded).entries[0]
precondition(reopened == parent)
let later = start.addingTimeInterval(3600)
parent.trackDelivery(from: reopened, now: later)
precondition(parent.delayed(at: later, observedSince: later))
let message = parent.outbox.pending!
let wire = try JSONEncoder().encode(message)
precondition(!String(decoding: wire, as: UTF8.self).contains("deliveryStartedAt"))

parent.outbox.pending = nil
parent.outbox.previous = message.stamp
parent.lastSent = message
parent.trackDelivery(from: reopened, now: later)
precondition(LinkDelivery(parent) == .awaitingReply)
precondition(!parent.delayed(at: later, observedSince: start))
precondition(parent.delayed(at: later.addingTimeInterval(900), observedSince: start))
let waiting = parent
parent.deliveryStartedAt = nil
let legacy = try JSONDecoder().decode(LinkState.self, from: JSONEncoder().encode(parent))
precondition(!legacy.delayed(at: later, observedSince: later))
precondition(legacy.delayed(at: later.addingTimeInterval(900), observedSince: later))
precondition(!waiting.delayed(at: start, observedSince: later))
print("PASS queue, restart, reply, clock rollback, legacy archive, local-only timing")

let empty = LinkState(LinkIdentity(pair: pair, role: .child, account: "private-child", peer: "private-parent"))
var staged: LinkState?
var child = try empty.receiving(message, authorized: true, checkpoint: { staged = $0 }) { _ in }
var interrupted = staged!
interrupted.connected = true
precondition(LinkDelivery(interrupted) == .interrupted)
child.trackDelivery(from: empty, now: start)
precondition(LinkDelivery(child) == .acknowledged && child.dirty && child.delayed(at: later, observedSince: later))
parent.receipt = child.receipt
parent.trackDelivery(from: waiting, now: later)
precondition(parent.deliveryStartedAt == nil && LinkDelivery(parent) == .acknowledged)
let confirmed = parent
try parent.queue(Data([2]), from: confirmed, disconnect: false, answer: false)
precondition(LinkDelivery(parent) == .queued)
parent.lastSent = parent.outbox.pending
parent.outbox.pending = nil
precondition(LinkDelivery(parent) == .awaitingReply)
var broken = child
broken.installed = nil
precondition(LinkDelivery(broken) == .inconsistent)
broken = child
broken.receipt.result = .released
precondition(LinkDelivery(broken) == .inconsistent)
broken = child
broken.receipt.result = .failed
precondition(LinkDelivery(broken) == .failed)
broken = child
broken.receipt.recoveredAt = start
precondition(LinkDelivery(broken) == .paused)
let previous = child
try child.receipt.recordPermissionLoss()
child.trackDelivery(from: previous, now: later)
precondition(LinkDelivery(child) == .permission && !child.delayed(at: later, observedSince: start))
let sent = child
child.dirty = false
child.trackDelivery(from: sent, now: later)
precondition(child.deliveryStartedAt == nil)
var disconnect = confirmed
try disconnect.queue(Data(), from: confirmed, disconnect: true, answer: false)
let released = try previous.receiving(disconnect.outbox.pending!, authorized: true, checkpoint: { _ in }) { _ in }
precondition(LinkDelivery(released) == .released)
print("PASS no stale confirmation, interrupted install, revocation, failed rules, recovery and release")

precondition(LocalPolicyCheck.compare(settingsMatch: false, expected: [], active: []) == .mismatch)
precondition(LocalPolicyCheck.compare(settingsMatch: true, expected: ["limit","bonus"], active: ["limit"]) == .missingTimers)
precondition(LocalPolicyCheck.compare(settingsMatch: true, expected: ["limit"], active: ["limit","other"]) == .matches)

var journal = LinkJournal()
for i in 0..<100 {
    journal.record(i.isMultiple(of: 2) ? .error(.unavailable) : .delivery(LinkDelivery(child)),
                   at: start.addingTimeInterval(Double(i)))
}
precondition(journal.entries.count == 20 && journal.entries.last?.time == start.addingTimeInterval(80))
journal.record(.delivery(.permission), at: later)
precondition(journal.entries.count == 20 && journal.entries.first?.time == later)
let log = String(reflecting: journal)
for value in [pair.uuidString, "private-parent", "private-child", message.stamp.change.uuidString] {
    precondition(!log.contains(value))
}
precondition(LinkJournal().entries.isEmpty)
print("PASS settings drift, missing timers, isolated bounded log with no account or pair values")
