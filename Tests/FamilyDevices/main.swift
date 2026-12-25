import Foundation

func reject(_ operation: () throws -> Void) {
    do { try operation(); fatalError("Unexpected cross-profile change") }
    catch LinkFailure.conflict { }
    catch { fatalError("Unexpected failure: \(error)") }
}

func parent(_ profile: UUID?, peer: String, pair: UUID = UUID(), owner: String = "guardian") -> LinkState {
    var state = LinkState(LinkIdentity(pair: pair, role: .parent, account: owner, peer: peer), profileID: profile)
    state.connected = true
    return state
}

let encoder = JSONEncoder()
let decoder = JSONDecoder()
func roundTrip(_ archive: LinkArchive) throws -> LinkArchive {
    try decoder.decode(LinkArchive.self, from: encoder.encode(archive))
}

let a = UUID(), b = UUID(), c = UUID()
var original = parent(nil, peer: "first")
try original.receipt.askForTime()
try original.outbox.enqueue(pair: original.identity.pair, rules: Data([1]), disconnect: false,
                            request: original.receipt.request)
let oldFile = try encoder.encode(original)
let legacy = try decoder.decode(LinkArchive.self, from: oldFile)
precondition(legacy.entry(for: nil) == original && legacy.entry(for: a) == nil)
reject { _ = try legacy.assigning(pair: original.identity.pair, to: c, profiles: [a, b]) }
var archive = try legacy.assigning(pair: original.identity.pair, to: a, profiles: [a, b])
var first = original
first.profileID = a
precondition(archive.entry(for: a) == first)
reject { _ = try archive.assigning(pair: first.identity.pair, to: b, profiles: [a, b]) }
reject { _ = try archive.replacing(original, with: nil) }
reject { _ = try archive.replacing(nil, with: parent(b, peer: "first")) }
reject { _ = try archive.replacing(nil, with: parent(a, peer: "other")) }
reject { _ = try archive.replacing(nil, with: parent(b, peer: "other", pair: first.identity.pair)) }
reject { _ = try archive.replacing(nil, with: parent(b, peer: "other", owner: "other guardian")) }

var second = parent(b, peer: "second")
try second.receipt.askForTime()
archive = try archive.replacing(nil, with: second)
let displayed = second
reject { try second.queue(Data([2]), from: first, disconnect: false, answer: true) }
reject { try second.queue(Data(), from: first, disconnect: true, answer: false) }
var stale = displayed
stale.receipt.request = UUID()
reject { try second.queue(Data([2]), from: stale, disconnect: false, answer: true) }
try second.queue(Data([2]), from: displayed, disconnect: false, answer: true)
archive = try roundTrip(archive.replacing(displayed, with: second))
precondition(archive.entry(for: a) == first && archive.entry(for: b) == second)
precondition(second.latest?.handledRequest == displayed.receipt.request)
precondition(second.latest?.handledRequest != first.latest?.handledRequest)
precondition(second.latest?.stamp.revision == first.latest?.stamp.revision)
reject { _ = try archive.replacing(displayed, with: nil) }
var polluted = second
polluted.receipt = first.receipt
reject { _ = try archive.replacing(second, with: polluted) }
polluted = second
polluted.outbox = first.outbox
reject { _ = try archive.replacing(second, with: polluted) }

// Fail one transmission and finish the other. Both children use revision 1.
@MainActor
func deliver(_ state: LinkState, offline: Bool) async throws -> LinkState {
    let sync = GuardianSync(outbox: state.outbox, lastSent: state.lastSent, receipt: state.receipt)
    let result = try await sync.reconcile(pair: state.identity.pair, incoming: nil, modifiedAt: nil) { message, check in
        if offline { throw LinkFailure.unavailable }
        let needed = try check(nil)
        precondition(needed && message.stamp.pair == state.identity.pair && message.rules == Data([2]))
    }
    var value = state
    value.outbox = result.outbox
    value.lastSent = result.lastSent
    return value
}
do { _ = try await deliver(first, offline: true); fatalError("Expected offline") }
catch LinkFailure.unavailable {}
let sent = try await deliver(second, offline: false)
archive = try roundTrip(archive.replacing(second, with: sent))
precondition(archive.entry(for: a) == first && archive.entry(for: b)?.outbox.pending == nil)
var disconnect = sent
reject { try disconnect.queue(Data(), from: displayed, disconnect: true, answer: false) }
try disconnect.queue(Data(), from: sent, disconnect: true, answer: false)
archive = try archive.replacing(sent, with: disconnect)
precondition(archive.entry(for: a) == first && archive.entry(for: b)?.latest?.disconnect == true)
archive = try roundTrip(archive.replacing(disconnect, with: nil))
precondition(archive.entries == [first])
reject { _ = try archive.replacing(disconnect, with: sent) }

let child = LinkState(LinkIdentity(pair: UUID(), role: .child, account: "child", peer: "guardian"))
let childArchive = try decoder.decode(LinkArchive.self, from: encoder.encode(child))
precondition(childArchive.entries == [child])
reject { _ = try childArchive.assigning(pair: child.identity.pair, to: b, profiles: [a, b]) }
reject { _ = try archive.replacing(nil, with: child) }
let corrupt = try encoder.encode(["version": 3])
do { _ = try decoder.decode(LinkArchive.self, from: corrupt); fatalError("Accepted future archive") }
catch LinkFailure.storage {}
print("Passed: legacy migration, profile isolation, delayed requests, independent delivery and removal")

// Persist a child checkpoint, discard all in-memory work, then replay from disk.
func checkInterruptedDelivery() throws {
    let pair = child.identity.pair
    func command(_ revision: Int) -> LinkEnvelope {
        LinkEnvelope(stamp: LinkStamp(pair: pair, revision: revision, change: UUID()),
                     rules: Data([UInt8(revision)]), disconnect: false, handledRequest: nil)
    }
    let block = command(2), unblock = command(3)
    let initial = try child.receiving(command(1), authorized: true, checkpoint: { _ in }) {
        precondition(!$0)
    }
    var disk = try childArchive.replacing(child, with: initial)
    do {
        _ = try initial.receiving(block, authorized: true, checkpoint: { _ in throw LinkFailure.storage }) { _ in
            fatalError("Applied without a durable checkpoint")
        }
        fatalError("Ignored disk failure")
    } catch LinkFailure.storage {}
    do {
        _ = try initial.receiving(block, authorized: true, checkpoint: { staged in
            disk = try roundTrip(disk.replacing(initial, with: staged))
            throw LinkFailure.unavailable
        }) { _ in fatalError() }
        fatalError("Ignored interruption")
    } catch LinkFailure.unavailable {}
    let restarted = disk.entries[0]
    precondition(restarted.installing == block && restarted.receipt == initial.receipt)
    let tampered = LinkEnvelope(stamp: block.stamp, rules: Data(), disconnect: false, handledRequest: nil)
    for invalid in [initial.lastReceived!, tampered, command(2)] {
        reject { _ = try restarted.receiving(invalid, authorized: true, checkpoint: { _ in fatalError() }) { _ in fatalError() } }
    }
    let failed = try restarted.receiving(block, authorized: true, checkpoint: { _ in fatalError() }) { retry in
        precondition(retry)
        throw LinkFailure.monitoring
    }
    precondition(failed.receipt.result == .failed && !failed.receipt.confirms(block.stamp))
    let retry = try roundTrip(disk.replacing(restarted, with: failed)).entries[0]
    let success = try retry.receiving(block, authorized: true, checkpoint: { _ in fatalError() }) { precondition($0) }
    precondition(success.installing == nil && success.receipt.confirms(block.stamp) && success.dirty)
    let duplicate = try success.receiving(block, authorized: true, checkpoint: { _ in fatalError() }) { _ in fatalError() }
    precondition(success == duplicate)
    let newest = try restarted.receiving(unblock, authorized: true, checkpoint: {
        precondition($0.installing == unblock)
    }) { precondition($0) }
    precondition(newest.receipt.confirms(unblock.stamp) && newest.installing == nil)
    reject { _ = try newest.receiving(block, authorized: true, checkpoint: { _ in fatalError() }) { _ in fatalError() } }
    let denied = try restarted.receiving(block, authorized: false, checkpoint: { _ in fatalError() }) { _ in fatalError() }
    precondition(denied.receipt.result == .permissionRequired && denied.installed == initial.installed)
}
try checkInterruptedDelivery()
var path = LinkConnectivity()
let wakeups = [true, true, false, false, true, true, false, true].map { path.reconnected(available: $0) }
precondition(wakeups == [false, false, false, false, true, false, false, true])
print("Passed: reconnect, interrupted installs, failed persistence, supersession, duplicate and stale commands")
