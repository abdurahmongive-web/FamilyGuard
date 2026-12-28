import Foundation

func restored<T: Codable>(_ value: T) throws -> T {
    try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
}

func reject(_ action: () throws -> Void) throws {
    do {
        try action()
        fatalError("Expected conflict")
    } catch LinkFailure.conflict {}
}

// Only the two owner-written records and network faults are simulated.
// The archive, reconciliation, checkpoint and receipt paths are production code.
@MainActor
final class Channel {
    enum Fault { case none, offline, lostResponse }
    let profile = UUID()
    let pair = UUID()
    var parent: LinkState
    var child: LinkState
    var policy: Data?
    var reply: Data?
    var writes = 0
    var posts = 0
    var installs = 0

    init(_ index: Int) {
        let peer = "child-\(index)"
        parent = LinkState(LinkIdentity(pair: pair, role: .parent, account: "parent", peer: peer), profileID: profile)
        parent.connected = true
        child = LinkState(LinkIdentity(pair: pair, role: .child, account: peer, peer: "parent"))
        child.connected = true
    }

    func queue(_ data: Data, disconnect: Bool = false) throws {
        try parent.queue(data, from: parent, disconnect: disconnect, answer: false)
    }

    func sync(_ fault: Fault = .none, at date: Date? = nil) async throws {
        let sync = GuardianSync(outbox: parent.outbox, lastSent: parent.lastSent,
                                receipt: parent.receipt, reportedAt: parent.reportedAt)
        let incoming = try reply.map { try JSONDecoder().decode(LinkReceipt.self, from: $0) }
        do {
            let result = try await sync.reconcile(pair: pair, incoming: incoming, modifiedAt: date) { next, check in
                if fault == .offline { throw LinkFailure.unavailable }
                if try check(policy) {
                    policy = try JSONEncoder().encode(next)
                    writes += 1
                    if fault == .lostResponse { throw LinkFailure.unavailable }
                }
            }
            precondition(fault == .none)
            parent.outbox = result.outbox
            parent.lastSent = result.lastSent
            parent.receipt = result.receipt
            parent.reportedAt = result.reportedAt
        } catch LinkFailure.unavailable where fault != .none {
            parent = try restored(parent)
            precondition(parent.outbox.pending != nil)
        }
    }

    func post(_ fault: Fault = .none) async throws {
        do {
            child = try await child.sendingReceipt { bytes, check in
                if fault == .offline { throw LinkFailure.unavailable }
                if try check(reply) {
                    reply = bytes
                    posts += 1
                    if fault == .lostResponse { throw LinkFailure.unavailable }
                }
            }
            precondition(fault == .none && !child.dirty)
        } catch LinkFailure.unavailable where fault != .none {
            child = try restored(child)
            precondition(child.dirty)
        }
    }

    func receive(interrupt: Bool = false) throws {
        let message = try JSONDecoder().decode(LinkEnvelope.self, from: policy!)
        if interrupt {
            var checkpoint: LinkState?
            do {
                _ = try child.receiving(message, authorized: true, checkpoint: {
                    checkpoint = $0
                    throw LinkFailure.unavailable
                }) { _ in fatalError("Applied before restart") }
                fatalError("Checkpoint error swallowed")
            } catch LinkFailure.unavailable {}
            let archive = try LinkArchive().replacing(nil, with: checkpoint)
            child = try restored(archive).entry(for: nil)!
            precondition(child.installing == message && child.installed != message.stamp)
        }
        child = try child.receiving(message, authorized: true, checkpoint: { _ in }) { interrupted in
            precondition(interrupt == interrupted)
            installs += 1
        }
        precondition(child.installed == message.stamp && child.installing == nil)
    }
}

@MainActor
func stressProfiles() async throws {
    let links = (0..<5).map { Channel($0) }
    var disk = LinkArchive()
    for link in links { disk = try disk.replacing(nil, with: link.parent) }
    for revision in 1...200 {
        // Queue all profiles before allowing any of their callbacks to finish.
        for (index, link) in links.enumerated() {
            let before = disk.entry(for: link.profile)!
            let rules = Data([UInt8(index), UInt8(revision), UInt8(revision % 2)])
            try link.queue(rules)
            try reject { try link.queue(Data()) }
            try reject { try link.parent.queue(rules, from: links[(index + 1) % links.count].parent,
                                               disconnect: false, answer: false) }
            disk = try disk.replacing(before, with: link.parent)
        }
        if revision % 5 == 0 { disk = try restored(disk) }
        for link in links.reversed() {
            let queued = disk.entry(for: link.profile)!
            link.parent = queued
            let previous = link.child.lastReceived
            let priorReply = link.reply
            if revision % 4 == 0 { try await link.sync(.offline) }
            if revision % 3 == 0 { try await link.sync(.lostResponse) }
            try await link.sync()
            precondition(link.writes == revision && link.parent.lastSent == queued.outbox.pending)
            // A child offline for several revisions gets the latest complete snapshot.
            if revision % 10 < 7 && revision % 10 != 0 {
                disk = try disk.replacing(queued, with: link.parent)
                continue
            }
            try link.receive(interrupt: revision % 10 == 0)
            let applied = link.child
            for _ in 0..<4 { try link.receive() }
            precondition(applied == link.child && applied.lastReceived == link.parent.lastSent)
            if let previous {
                try reject {
                    _ = try applied.receiving(previous, authorized: true, checkpoint: { _ in fatalError() }) { _ in fatalError() }
                }
            }
            try await link.post(.offline)
            try await link.post(.lostResponse)
            try await link.post()
            let now = Date(timeIntervalSinceReferenceDate: Double(revision))
            try await link.sync(at: now)
            try await link.sync(at: now.addingTimeInterval(-1))
            let latest = link.reply
            link.reply = priorReply
            try await link.sync(at: now.addingTimeInterval(-2))
            link.reply = latest
            precondition(link.parent.receipt == applied.receipt && link.parent.reportedAt == now)
            disk = try disk.replacing(queued, with: link.parent)
            try reject { _ = try disk.replacing(queued, with: nil) }
        }
    }
    for (index, link) in links.enumerated() {
        precondition(link.installs == 80 && link.posts == 80 && link.writes == 200)
        precondition(link.child.lastReceived?.rules == Data([UInt8(index), 200, 0]))
        precondition(disk.entry(for: link.profile) == link.parent && link.parent.receipt == link.child.receipt)
    }
    print("PASS 5 profiles, 1000 writes, 400 installs, 1600 duplicates, 100 interrupted installs")
}

@MainActor
func stressReward(hours: Int) async throws {
    let link = Channel(hours)
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let deadline = now.addingTimeInterval(1800)
    try link.queue(Data())
    try await link.sync()
    try link.receive()
    try await link.post()
    try await link.sync()
    try link.parent.changeQuest(.create("Read", 30), from: link.parent, now: now, currentBonus: nil) { _ in fatalError() }
    try await link.sync()
    try link.receive()
    let id = link.child.lastReceived!.quests!.tasks[0].id
    try link.child.changeQuest(.submit(id), from: link.child, now: now, currentBonus: nil) { _ in fatalError() }
    try await link.post()
    try await link.sync()
    let displayed = link.parent
    try link.parent.changeQuest(.decide(id, .approved), from: displayed, now: now, currentBonus: nil) {
        try JSONEncoder().encode($0)
    }
    let queued = link.parent.outbox.pending
    var path = LinkConnectivity()
    precondition(!path.reconnected(available: true))
    for _ in 0..<hours {
        precondition(!path.reconnected(available: false))
        try await link.sync(.offline)
        precondition(link.parent.outbox.pending == queued && link.writes == 2)
    }
    let arrival = now.addingTimeInterval(Double(hours * 3600))
    precondition(path.reconnected(available: true))
    try await link.sync(.lostResponse)
    try link.receive(interrupt: true)
    for _ in 0..<20 { try link.receive() }
    try await link.post(.lostResponse)
    try await link.sync(at: arrival)
    try await link.post()
    let received = link.child.lastReceived!
    let end = try JSONDecoder().decode(Date.self, from: received.rules)
    precondition(end == deadline && received.quests?.tasks.first?.bonusUntil == deadline)
    precondition(BonusWindow.activeDeadline(end, now: now) == deadline)
    precondition(BonusWindow.activeDeadline(end, now: arrival) == nil)
    precondition(link.installs == 3 && link.writes == 3 && link.posts == 3)
    precondition(link.parent.outbox.pending == nil && link.parent.receipt == link.child.receipt)
    for view in [displayed, link.parent] {
        try reject {
            try link.parent.changeQuest(.decide(id, .approved), from: view, now: arrival,
                                        currentBonus: end) { _ in fatalError("Duplicate award") }
        }
    }
    print("PASS \(hours)h simulated outage, original reward deadline, no duplicate approval")
}

@MainActor
func stressRelease() async throws {
    let link = Channel(0)
    try link.queue(Data([1]))
    try await link.sync()
    try link.receive()
    let read = try link.child.needsPolicyRead()
    precondition(read)
    try await link.post()
    try link.queue(Data(), disconnect: true)
    try await link.sync()
    try link.receive()
    try await link.post(.offline)
    try await link.post(.lostResponse)
    try await link.sync()
    precondition(link.parent.receipt.result == .released && link.child.dirty)
    link.policy = nil // Guardian removed the rules zone before the retry.
    var corrupt = link.child
    corrupt.installed = nil
    try reject { _ = try corrupt.needsPolicyRead() }
    let readAgain = try link.child.needsPolicyRead()
    precondition(!readAgain)
    let exact = link.reply
    link.reply = try JSONEncoder().encode(LinkReceipt(pair: UUID()))
    do {
        try await link.post()
        fatalError("Accepted a different pair")
    } catch LinkFailure.conflict {}
    precondition(link.child.dirty)
    link.reply = exact
    try await link.post()
    precondition(link.posts == 2 && link.installs == 2 && !link.child.dirty)
    print("PASS lost release response after guardian zone removal")
}

try await stressProfiles()
for hours in [24, 48, 72] { try await stressReward(hours: hours) }
try await stressRelease()
