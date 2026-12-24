import Foundation

let clock = Date(timeIntervalSinceReferenceDate: 810_000_000)
let pair = UUID()
let rules = Data("untouched policy".utf8)
func reject(_ action: () throws -> Void) {
    do { try action(); fatalError("Unsafe quest transition") }
    catch LinkFailure.conflict {}
    catch { fatalError("Unexpected error: \(error)") }
}

func restored(_ state: LinkState) throws -> LinkState {
    let data = try JSONEncoder().encode(LinkArchive().replacing(nil, with: state))
    return try JSONDecoder().decode(LinkArchive.self, from: data).entries[0]
}

func act(_ state: LinkState, _ action: QuestAction, displayed: LinkState? = nil,
         bonus: Date? = nil) throws -> LinkState {
    var updated = state
    try updated.changeQuest(action, from: displayed ?? state, now: clock, currentBonus: bonus) {
        try JSONEncoder().encode($0)
    }
    return try restored(updated)
}

func sent(_ state: LinkState) throws -> LinkState {
    var updated = state
    let message = state.outbox.pending!
    let write = try state.outbox.needsWrite(over: state.lastSent)
    let retry = try state.outbox.needsWrite(over: message)
    precondition(write && !retry)
    updated.outbox.previous = message.stamp
    updated.outbox.pending = nil
    updated.lastSent = message
    return try restored(updated)
}

func received(_ message: LinkEnvelope, by state: LinkState, authorized: Bool = true) throws -> LinkState {
    var copy = state
    try copy.receipt.receive(message, installed: &copy.installed, authorized: authorized, previous: state.lastReceived) {
        precondition(authorized && state.installed != message.stamp)
    }
    copy.lastReceived = message
    return try restored(copy)
}

@MainActor
func reply(_ child: LinkState, to parent: LinkState) async throws -> LinkState {
    let sync = GuardianSync(outbox: parent.outbox, lastSent: parent.lastSent, receipt: parent.receipt)
    let next = try await sync.reconcile(pair: parent.identity.pair, incoming: child.receipt, modifiedAt: clock) { _, _ in
        fatalError("Unexpected command")
    }
    var updated = parent
    updated.receipt = next.receipt
    return try restored(updated)
}

var parent = LinkState(LinkIdentity(pair: pair, role: .parent, account: "p", peer: "c"), profileID: UUID())
var child = LinkState(LinkIdentity(pair: pair, role: .child, account: "c", peer: "p"))
parent.connected = true
child.connected = true
try parent.outbox.enqueue(pair: pair, rules: rules, disconnect: false, request: nil)
parent = try sent(parent)
child = try received(parent.lastSent!, by: child)
var oldClient = child
oldClient.receipt.submittedQuests = nil
let legacy = try await reply(oldClient, to: parent)
precondition(!legacy.canChangeQuests)
let upgraded = try received(parent.lastSent!, by: oldClient)
parent = try await reply(upgraded, to: legacy)
precondition(parent.canChangeQuests)

reject { _ = try act(parent, .create(" ", 10)) }
reject { _ = try act(parent, .create("Long", 481)) }
reject { _ = try act(parent, .create(String(repeating: "a", count: 513), 10)) }
reject { _ = try act(child, .create("Forged", 60)) }
let pending = try act(parent, .create("Read", 30))
let id = pending.latest!.quests!.tasks[0].id
precondition(pending.latest?.rules == rules && !pending.canChangeQuests)
parent = try sent(pending)
child = try received(parent.lastSent!, by: child)
parent = try await reply(child, to: parent)
reject { _ = try act(parent, .decide(id, .approved)) }
reject { _ = try act(parent, .submit(id)) }
reject { _ = try act(child, .submit(UUID())) }
reject { _ = try act(child, .decide(id, .approved)) }

let stale = parent
child = try act(child, .submit(id))
precondition(child.dirty && child.submitted == [id])
reject { _ = try act(child, .submit(id)) }
// An ordinary rule update races an offline submission.
var edited = parent
try edited.queue(rules, from: parent, disconnect: false, answer: false)
parent = try sent(edited)
child = try received(parent.lastSent!, by: child)
precondition(child.submitted == [id])
parent = try await reply(child, to: parent)
reject { _ = try act(parent, .decide(id, .approved), displayed: stale) }
reject { _ = try act(parent, .decide(id, .cancelled)) }
var wrong = parent
wrong.profileID = UUID()
reject { _ = try act(parent, .decide(id, .approved), displayed: wrong) }
var foreign = QuestBoard(pair: UUID())
try foreign.create(title: "Foreign", minutes: 10, now: clock)
reject { try foreign.validate(for: pair) }

do {
    _ = try act(parent, .decide(id, .approved), bonus: clock.addingTimeInterval(86000))
    fatalError("Allowed a pause exceeding 24 hours")
} catch LinkFailure.rewardLimit {}
let approved = try act(parent, .decide(id, .approved), bonus: clock.addingTimeInterval(600))
let end = clock.addingTimeInterval(2400)
let deadline = try JSONDecoder().decode(Date.self, from: approved.latest!.rules)
precondition(deadline == end && approved.latest?.quests?.tasks.first?.bonusUntil == end)
reject { _ = try act(approved, .decide(id, .approved)) }
var altered = approved.latest!
altered.quests = nil
reject { _ = try approved.outbox.needsWrite(over: altered) }
parent = try sent(approved)
let denied = try received(parent.lastSent!, by: child, authorized: false)
precondition(!denied.canChangeQuests && denied.receipt.result == .permissionRequired)
child = try received(parent.lastSent!, by: denied)
let duplicate = try received(parent.lastSent!, by: child)
precondition(duplicate == child && child.submitted.isEmpty)
parent = try await reply(child, to: parent)
reject { _ = try act(parent, .decide(id, .approved)) }
reject { _ = try act(child, .submit(id)) }

for decision in [FamilyQuest.Decision.rejected, .cancelled] {
    let newQuest = try act(parent, .create("Another", 5))
    let another = newQuest.latest!.quests!.tasks[0].id
    parent = try sent(newQuest)
    child = try received(parent.lastSent!, by: child)
    if decision == .rejected { child = try act(child, .submit(another)) }
    parent = try await reply(child, to: parent)
    let decided = try act(parent, .decide(another, decision))
    precondition(decided.latest?.rules == parent.lastSent?.rules)
    parent = try sent(decided)
    child = try received(parent.lastSent!, by: child)
    parent = try await reply(child, to: parent)
    precondition(child.lastReceived?.quests?.tasks.first?.decision == decision && child.submitted.isEmpty)
}
precondition(parent.latest?.quests?.tasks.count == 3)
var released = parent
try released.queue(Data(), from: parent, disconnect: true, answer: false)
precondition(released.latest?.quests == nil && !released.canChangeQuests)
print("Passed: quest roles, migration, offline delivery, review, absolute deadlines, replay, rejection and cancellation")
