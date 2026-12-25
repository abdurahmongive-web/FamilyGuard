// ChoreRewardService.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Управляет списком полезных дел и начислением бонусного времени.
// Опекун создаёт произвольные задания с любым количеством минут,
// ребёнок отмечает выполнение, а опекун подтверждает начисление времени.

import Foundation
import Combine

@MainActor
public final class ChoreRewardService: ObservableObject {
    
    public static let shared = ChoreRewardService()
    
    private let storageKey = "familyguard.choresList"
    
    @Published public var chores: [ChoreTask] = []
    
    private init() {
        let hasExistingData = loadChores()
        if !hasExistingData && !AppGroupStorage.shared.hasChoresSeeded() {
            seedDefaultChores()
        }
    }
    
    // MARK: - CRUD
    
    /// Опекун создаёт кастомное задание со своим условием и своим временем (от 5 до 480 минут)
    public func createChore(title: String, rewardMinutes: Int, childName: String = "Ребёнок") {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        
        let clampedMinutes = min(max(rewardMinutes, 5), 480)
        let newChore = ChoreTask(
            title: trimmed,
            rewardMinutes: clampedMinutes,
            assignedChildName: childName
        )
        chores.insert(newChore, at: 0)
        saveChores()
        print("📝 [ChoreRewardService] Создано задание: '\(trimmed)' на +\(clampedMinutes) мин")
    }
    
    /// Ребёнок отмечает, что выполнил задание
    public func markCompletedByChild(choreId: UUID) {
        guard let index = chores.firstIndex(where: { $0.id == choreId }),
              chores[index].status == .pending else {
            return
        }
        chores[index].status = .waitingApproval
        saveChores()
        print("🙋 [ChoreRewardService] Ребёнок отметил выполнение: \(chores[index].title)")
    }
    
    /// Опекун одобряет задание (однократно): время автоматически начисляется ребёнку!
    public func approveChore(choreId: UUID) {
        guard let index = chores.firstIndex(where: { $0.id == choreId }),
              chores[index].status == .waitingApproval else {
            return
        }
        let chore = chores[index]
        chores[index].status = .approved
        chores[index].completedAt = Date()
        saveChores()
        
        // Начисляем заработанное время через ManagedSettingsService
        ManagedSettingsService.shared.grantBonusTime(minutes: chore.rewardMinutes)
        print("🏆 [ChoreRewardService] Задание одобрено! Начислено +\(chore.rewardMinutes) минут ребёнку")
    }
    
    /// Опекун отклоняет выполнение задания
    public func rejectChore(choreId: UUID) {
        guard let index = chores.firstIndex(where: { $0.id == choreId }),
              chores[index].status == .waitingApproval else {
            return
        }
        chores[index].status = .rejected
        saveChores()
    }
    
    public func deleteChore(choreId: UUID) {
        chores.removeAll { $0.id == choreId }
        saveChores()
    }
    
    // MARK: - Storage
    
    private func saveChores() {
        if let data = try? JSONEncoder().encode(chores) {
            AppGroupStorage.shared.saveChoresData(data)
        }
    }
    
    @discardableResult
    private func loadChores() -> Bool {
        guard let data = AppGroupStorage.shared.loadChoresData() ?? UserDefaults.standard.data(forKey: storageKey),
              let loaded = try? JSONDecoder().decode([ChoreTask].self, from: data) else {
            return false
        }
        self.chores = loaded
        AppGroupStorage.shared.setChoresSeeded(true)
        return true
    }
    
    private func seedDefaultChores() {
        let language = LocalizationManager.shared
        let child = language.tr("Ребёнок", "Child")
        chores = [
            ChoreTask(title: language.tr("Сделать домашнее задание", "Finish homework"), rewardMinutes: 45, assignedChildName: child),
            ChoreTask(title: language.tr("Убрать в своей комнате", "Tidy my room"), rewardMinutes: 30, assignedChildName: child),
            ChoreTask(title: language.tr("Почитать книгу 30 минут", "Read for 30 minutes"), rewardMinutes: 30, assignedChildName: child)
        ]
        AppGroupStorage.shared.setChoresSeeded(true)
        saveChores()
    }
}
