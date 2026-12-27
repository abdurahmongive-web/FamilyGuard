import Foundation

let first = UUID(), second = UUID()
let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
let existing = now.addingTimeInterval(3600)
let deadline = now.addingTimeInterval(5400)
let encoder = JSONEncoder()
let decoder = JSONDecoder()
let task = ChoreTask(title: "Practice", rewardMinutes: 30, assignedChildName: "Sam",
                     assignedChildID: first, status: .waitingApproval)
var legacy = ChoreTask(title: "Legacy", rewardMinutes: 15, assignedChildName: "Sam")
let legacyBytes = try encoder.encode(legacy)
legacy = try decoder.decode(ChoreTask.self, from: legacyBytes)
legacy.migrate(profiles: [(first, "Sam"), (second, "Sam")])
precondition(!legacy.belongs(to: first) && !legacy.belongs(to: second) && !legacy.belongs(to: nil))
legacy.migrate(profiles: [(first, "Sam"), (second, "Alex")])
legacy.migrate(profiles: [(second, "Sam")])
precondition(legacy.belongs(to: first) && !legacy.belongs(to: second))

func denied(_ task: ChoreTask, _ profile: UUID?, _ date: Date, _ bonus: Date?) {
    precondition(!task.approve(for: profile, now: date, current: bonus,
                               save: { _ in fatalError() }, grant: { _ in fatalError() }))
}
denied(task, second, now, nil)
denied(task, nil, now, nil)
denied(task, first, now, now.addingTimeInterval(86400))
var notSubmitted = task
notSubmitted.status = .pending
denied(notSubmitted, first, now, nil)
precondition(!task.approve(for: first, now: now, current: existing,
                           save: { _ in false }, grant: { _ in fatalError() }))
var disk = try encoder.encode(task)
func persist(_ next: ChoreTask) -> Bool {
    disk = try! encoder.encode(next)
    return true
}
precondition(!task.approve(for: first, now: now, current: existing, save: persist, grant: { _ in false }))
let failed = try decoder.decode(ChoreTask.self, from: disk)
precondition(failed.status == .waitingApproval && failed.reservedUntil == nil)

// The OS accepted the grant but the final status write failed.
var timesGranted = 0
precondition(!failed.approve(for: first, now: now, current: existing, save: {
    $0.status != .approved && persist($0)
}, grant: { end in
    let checkpoint = try! decoder.decode(ChoreTask.self, from: disk)
    precondition(checkpoint.reservedUntil == deadline && end == deadline)
    timesGranted += 1
    return true
}))
let interrupted = try decoder.decode(ChoreTask.self, from: disk)
precondition(interrupted.approve(for: first, now: now.addingTimeInterval(10), current: deadline,
                                  save: persist, grant: { _ in fatalError() }))
let completed = try decoder.decode(ChoreTask.self, from: disk)
precondition(completed.status == .approved && timesGranted == 1)
denied(completed, first, now, deadline)
denied(interrupted, first, deadline, nil)
// Restarting before the OS grant also uses the original absolute deadline.
precondition(interrupted.approve(for: first, now: now.addingTimeInterval(120), current: nil,
                                  save: persist, grant: { $0 == deadline }))
print("Passed: profile identity, migration, approval ordering, disk failure and restart")
