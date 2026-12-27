// ChoreTask.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Модель полезного задания (квеста), которое опекун создаёт для ребёнка.
// Опекун сам пишет условие (текст) и указывает награду (любое количество минут).

import Foundation

public enum ChoreStatus: String, Codable {
    /// Задание активно и ждёт выполнения ребёнком
    case pending = "pending"
    /// Ребёнок нажал "Я выполнил", ждёт проверки и одобрения опекуна
    case waitingApproval = "waitingApproval"
    /// Опекун одобрил задание, награда зачислена на баланс
    case approved = "approved"
    /// Отклонено опекуном
    case rejected = "rejected"
}

public struct ChoreTask: Identifiable, Codable {
    public let id: UUID
    /// Условие задания, написанное опекуном (например "Убрать в комнате", "Сделать математику")
    public var title: String
    /// Количество бонусных минут, которые назначил опекун (например 15, 30, 45, 60 мин)
    public var rewardMinutes: Int
    /// Имя ребёнка, для которого создано задание
    public var assignedChildName: String
    // Names can change or be shared by siblings. Only the saved ID grants access.
    var assignedChildID: UUID?
    var reservedUntil: Date?
    /// Текущий статус выполнения
    public var status: ChoreStatus
    /// Дата создания
    public var createdAt: Date
    /// Дата выполнения
    public var completedAt: Date?
    
    public init(
        id: UUID = UUID(),
        title: String,
        rewardMinutes: Int,
        assignedChildName: String = "Ребёнок",
        assignedChildID: UUID? = nil,
        status: ChoreStatus = .pending,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.rewardMinutes = rewardMinutes
        self.assignedChildName = assignedChildName
        self.assignedChildID = assignedChildID
        self.status = status
        self.createdAt = createdAt
    }
    
    public var formattedReward: String {
        return "+\(rewardMinutes) мин"
    }

    func belongs(to profile: UUID?) -> Bool {
        profile != nil && assignedChildID == profile
    }

    // Resolve old name-only assignments once, without guessing between siblings.
    mutating func migrate(profiles: [(id: UUID, name: String)]) {
        guard assignedChildID == nil else { return }
        let matches = profiles.filter { $0.name == assignedChildName }
        if matches.count == 1 { assignedChildID = matches[0].id }
        else if profiles.count == 1 && ["Ребёнок", "Child"].contains(assignedChildName) {
            assignedChildID = profiles[0].id
        }
    }

    // Save the exact deadline before any Screen Time side effect. A retry can
    // complete the same approval, never add the reward to itself.
    func approve(for profile: UUID?, now: Date, current: Date?,
                 save: (ChoreTask) -> Bool, grant: (Date) -> Bool) -> Bool {
        guard belongs(to: profile), status == .waitingApproval, (5...480).contains(rewardMinutes),
              let end = reservedUntil ?? BonusWindow.extending(current, minutes: rewardMinutes, now: now),
              end > now, end.timeIntervalSince(now) <= 86400 else { return false }
        var updated = self
        if reservedUntil == nil {
            updated.reservedUntil = end
            guard save(updated) else { return false }
        }
        if (current ?? now) < end {
            guard grant(end) else {
                if reservedUntil == nil { _ = save(self) }
                return false
            }
        }
        updated.status = .approved
        updated.completedAt = now
        updated.reservedUntil = nil
        return save(updated)
    }
}
