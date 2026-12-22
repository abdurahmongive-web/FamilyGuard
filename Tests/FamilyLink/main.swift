import Foundation

func mustReject(_ operation: () throws -> Void) {
    do { try operation(); fatalError("Accepted conflicting change") } catch LinkFailure.conflict { }
    catch { fatalError("Unexpected error") }
}
let pair = UUID()
var queue = LinkOutbox()
try queue.enqueue(pair: pair, rules: Data([1]), disconnect: false, request: nil)
let queued = try JSONEncoder().encode(queue)
queue = try JSONDecoder().decode(LinkOutbox.self, from: queued)
let first = queue.pending!
let send = try queue.needsWrite(over: nil)
precondition(send)
let retry = try queue.needsWrite(over: first)
precondition(!retry)
mustReject { _ = try queue.needsWrite(over: LinkEnvelope(stamp: first.stamp, rules: Data([2]), disconnect: false, handledRequest: nil)) }
mustReject { _ = try first.stamp.delivery(for: UUID(), after: nil) }
let duplicate = try first.stamp.delivery(for: pair, after: first.stamp)
precondition(!duplicate)
queue.previous = first.stamp
queue.pending = nil
try queue.enqueue(pair: pair, rules: Data([2]), disconnect: false, request: UUID())
let next = queue.pending!.stamp
mustReject { _ = try first.stamp.delivery(for: pair, after: next) }
mustReject { _ = try queue.needsWrite(over: nil) }
mustReject { _ = try LinkStamp(pair: pair, revision: next.revision, change: UUID()).delivery(for: pair, after: next) }
let received = try next.delivery(for: pair, after: first.stamp)
precondition(received)
var reply = LinkReceipt(pair: pair, stamp: first.stamp, result: .installed)
precondition(!reply.confirms(next))
reply.stamp = next
reply.result = .failed
precondition(!reply.confirms(next))
reply.result = .installed
precondition(reply.confirms(next))
var child = LinkReceipt(pair: pair)
var installed: LinkStamp?
var writes = 0
try child.receive(first, installed: &installed, authorized: false) { fatalError("Unauthorized write") }
precondition(child.result == .permissionRequired && installed == nil)
try child.receive(first, installed: &installed, authorized: true) { writes += 1 }
try child.receive(first, installed: &installed, authorized: true) { writes += 1 }
precondition(writes == 1 && child.confirms(first.stamp))
let second = queue.pending!
child.request = second.handledRequest
try child.receive(second, installed: &installed, authorized: true) { throw LinkFailure.monitoring }
precondition(installed == first.stamp && child.result == .failed && child.request != nil)
mustReject { try child.receive(first, installed: &installed, authorized: true) { fatalError("Rollback") } }
try child.receive(second, installed: &installed, authorized: true) { writes += 1 }
precondition(child.confirms(next) && child.request == nil && writes == 2)
let release = LinkEnvelope(stamp: LinkStamp(pair: pair, revision: 3, change: UUID()),
                           rules: Data(), disconnect: true, handledRequest: nil)
try child.receive(release, installed: &installed, authorized: true) { writes += 1 }
precondition(child.result == .released && installed == release.stamp && writes == 3)
mustReject { try child.receive(second, installed: &installed, authorized: true) { fatalError("Reopened revoked pair") } }
print("Passed: queue, replay, isolation, stale receipts, authorization, retry, request and release")

// Network loss after a server commit. The persisted outbox must recognize
// the committed bytes and avoid a second write.
FileHandle.standardError.write(Data("fault-stage-1\n".utf8))
var lostReply = LinkOutbox()
try lostReply.enqueue(pair: pair, rules: Data([8]), disconnect: false, request: nil)
let committed = lostReply.pending!
lostReply = try JSONDecoder().decode(LinkOutbox.self, from: JSONEncoder().encode(lostReply))
let alreadyCommitted = try lostReply.needsWrite(over: committed)
precondition(!alreadyCommitted)
mustReject { _ = try lostReply.needsWrite(over: LinkEnvelope(stamp: committed.stamp, rules: Data([9]), disconnect: false, handledRequest: nil)) }

// A different writer advanced the server while this device was offline.
FileHandle.standardError.write(Data("fault-stage-2\n".utf8))
var raced = LinkOutbox(previous: first.stamp)
try raced.enqueue(pair: pair, rules: Data([3]), disconnect: false, request: nil)
let unexpected = LinkEnvelope(stamp: LinkStamp(pair: pair, revision: 2, change: UUID()), rules: Data([4]), disconnect: false, handledRequest: nil)
mustReject { _ = try raced.needsWrite(over: unexpected) }

// A delayed answer must not replace the acknowledgement for a newer policy.
FileHandle.standardError.write(Data("fault-stage-3\n".utf8))
let current = LinkReceipt(pair: pair, stamp: next, result: .installed)
let stale = LinkReceipt(pair: pair, stamp: first.stamp, result: .installed)
let acceptsStale = try stale.accepts(for: pair, sent: next, after: current)
FileHandle.standardError.write(Data("fault-stage-3a\n".utf8))
let acceptsCurrent = try current.accepts(for: pair, sent: next, after: stale)
FileHandle.standardError.write(Data("fault-stage-3b\n".utf8))
precondition(!acceptsStale && acceptsCurrent)
mustReject { _ = try LinkReceipt(pair: UUID(), stamp: next, result: .installed).accepts(for: pair, sent: next, after: current) }
mustReject { _ = try LinkReceipt(pair: pair, stamp: unexpected.stamp, result: .installed).accepts(for: pair, sent: next, after: current) }
FileHandle.standardError.write(Data("fault-stage-3c\n".utf8))
let acceptsEmpty = try LinkReceipt(pair: pair, stamp: nil, result: .ready).accepts(for: pair, sent: next, after: current)
FileHandle.standardError.write(Data("fault-stage-3d\n".utf8))
precondition(!acceptsEmpty)
let lateFailure = LinkReceipt(pair: pair, stamp: next, result: .failed)
let acceptsFailure = try lateFailure.accepts(for: pair, sent: next, after: current)
FileHandle.standardError.write(Data("fault-stage-3e\n".utf8))
precondition(!acceptsFailure)

// A duplicate stamp with changed contents cannot change an installed rule.
FileHandle.standardError.write(Data("fault-stage-4\n".utf8))
var guardedReceipt = LinkReceipt(pair: pair, stamp: first.stamp, result: .installed)
var guardedInstall: LinkStamp? = first.stamp
let altered = LinkEnvelope(stamp: first.stamp, rules: Data([99]), disconnect: false, handledRequest: nil)
mustReject { try guardedReceipt.receive(altered, installed: &guardedInstall, authorized: true, previous: first) { fatalError("Applied altered bytes") } }
precondition(guardedInstall == first.stamp)

// A release acknowledgement cannot be rolled back by a delayed reply.
FileHandle.standardError.write(Data("fault-stage-5\n".utf8))
let released = LinkReceipt(pair: pair, stamp: release.stamp, result: .released)
let oldStatus = LinkReceipt(pair: pair, stamp: release.stamp, result: .installed)
let acceptsOldStatus = try oldStatus.accepts(for: pair, sent: release.stamp, after: released)
precondition(!acceptsOldStatus)
print("Passed: offline commit, competing writer, delayed replies, payload mutation and release replay")
