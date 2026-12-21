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
print("Passed: offline queue, replay, ordering, isolation, stale and failed receipts")
