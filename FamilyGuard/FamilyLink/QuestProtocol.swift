import Foundation

// Only the guardian writes this snapshot. The child's return channel contains
// task IDs only, scoped to the acknowledged pair and policy revision.
struct FamilyQuest: Codable, Equatable, Identifiable {
    enum Decision: String, Codable { case approved, rejected, cancelled }
    let id: UUID
    let title: String
    let minutes: Int
    let createdAt: Date
    var decision: Decision?
    var decidedAt: Date?
    var bonusUntil: Date?
}

struct QuestBoard: Codable, Equatable {
    static let activeLimit = 50
    static let historyLimit = 100
    let pair: UUID
    private(set) var tasks: [FamilyQuest] = []

    var openIDs: Set<UUID> { Set(tasks.filter { $0.decision == nil }.map(\.id)) }

    func validate(for expected: UUID) throws {
        guard pair == expected, tasks.count <= Self.activeLimit + Self.historyLimit,
              Set(tasks.map(\.id)).count == tasks.count, openIDs.count <= Self.activeLimit,
              tasks.count - openIDs.count <= Self.historyLimit else { throw LinkFailure.conflict }
        for task in tasks {
            guard !task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  task.title.utf8.count <= 512, (5...480).contains(task.minutes),
                  (task.decision == nil) == (task.decidedAt == nil),
                  (task.decision == .approved) == (task.bonusUntil != nil) else { throw LinkFailure.conflict }
            if let end = task.bonusUntil, let start = task.decidedAt {
                guard end > start, end.timeIntervalSince(start) <= 86400 else { throw LinkFailure.conflict }
            }
        }
    }

    mutating func create(title: String, minutes: Int, now: Date) throws {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf8.count <= 512, (5...480).contains(minutes),
              openIDs.count < Self.activeLimit else { throw LinkFailure.conflict }
        tasks.insert(FamilyQuest(id: UUID(), title: clean, minutes: minutes, createdAt: now), at: 0)
    }

    // Persist the exact deadline with the decision and outgoing rules. A
    // retried write or a duplicate receipt cannot start the reward again.
    mutating func decide(id: UUID, decision: FamilyQuest.Decision, submitted: Set<UUID>,
                         currentBonus: Date?, now: Date) throws -> Date? {
        guard let index = tasks.firstIndex(where: { $0.id == id && $0.decision == nil }),
              submitted.contains(id) == (decision != .cancelled) else { throw LinkFailure.conflict }
        var task = tasks[index]
        if decision == .approved {
            let deadline = max(now, currentBonus ?? now).addingTimeInterval(Double(task.minutes) * 60)
            guard deadline.timeIntervalSince(now) <= 86400 else { throw LinkFailure.rewardLimit }
            task.bonusUntil = deadline
        }
        task.decision = decision
        task.decidedAt = now
        tasks.remove(at: index)
        tasks.insert(task, at: 0)
        if tasks.count - openIDs.count > Self.historyLimit,
           let oldest = tasks.lastIndex(where: { $0.decision != nil }) {
            tasks.remove(at: oldest)
        }
        return task.bonusUntil ?? currentBonus
    }
}

enum QuestAction {
    case create(String, Int)
    case decide(UUID, FamilyQuest.Decision)
    case submit(UUID)
}
