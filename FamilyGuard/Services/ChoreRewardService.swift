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
    
    private let file = URL.applicationSupportDirectory.appendingPathComponent("LocalChores-v1.json")
    @Published public private(set) var chores: [ChoreTask] = []
    @Published private(set) var storageError = false

    private init() {
        do {
            let data: Data
            do { data = try Data(contentsOf: file) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                guard !ChildProfileService.shared.storageError else { storageError = true; return }
                let legacy = AppGroupStorage.shared.loadChoresData() ??
                    UserDefaults.standard.data(forKey: "familyguard.choresList")
                if let data = legacy {
                    var old = try JSONDecoder().decode([ChoreTask].self, from: data)
                    let profiles = ChildProfileService.shared.profiles.map { (id: $0.id, name: $0.name) }
                    for index in old.indices { old[index].migrate(profiles: profiles) }
                    _ = save(old)
                } else if !AppGroupStorage.shared.hasChoresSeeded() {
                    seedDefaultChores()
                }
                return
            }
            let loaded = try JSONDecoder().decode([ChoreTask].self, from: data)
            guard Set(loaded.map(\.id)).count == loaded.count else { storageError = true; return }
            chores = loaded
        } catch { storageError = true }
    }

    // The protected file is authoritative after migration. Do not fall back
    // to an older pending approval if a newer archive cannot be read.
    @discardableResult
    private func save(_ next: [ChoreTask]) -> Bool {
        guard !storageError, !ChildProfileService.shared.storageError, Set(next.map(\.id)).count == next.count else { return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(next)
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            AppGroupStorage.shared.saveChoresData(data)
            AppGroupStorage.shared.setChoresSeeded(true)
            chores = next
            return true
        } catch {
            storageError = true
            return false
        }
    }

    func createChore(title: String, rewardMinutes: Int, childID: UUID) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard GuardianActions.current != nil, !ChildProfileService.shared.storageError,
              !trimmed.isEmpty, (5...480).contains(rewardMinutes),
              let child = ChildProfileService.shared.profiles.first(where: { $0.id == childID }) else { return false }
        let newChore = ChoreTask(title: trimmed, rewardMinutes: rewardMinutes,
                                 assignedChildName: child.name, assignedChildID: child.id)
        return save([newChore] + chores)
    }

    public func markCompletedByChild(choreId: UUID) {
        guard AppGroupStorage.shared.loadUserRole() == UserRole.child.rawValue,
              FamilyLink.shared.allowsRoleChange,
              let index = chores.firstIndex(where: { $0.id == choreId }),
              chores[index].belongs(to: ChildProfileService.shared.activeProfile?.id),
              chores[index].status == .pending else { return }
        var next = chores
        next[index].status = .waitingApproval
        save(next)
    }

    public func approveChore(choreId: UUID) -> Bool {
        guard GuardianActions.current != nil, !storageError,
              let index = chores.firstIndex(where: { $0.id == choreId }) else { return false }
        let task = chores[index]
        return task.approve(for: ChildProfileService.shared.activeProfile?.id, now: Date(),
                            current: AppGroupStorage.shared.getBonusTimeExpiration(), save: { updated in
            var next = chores
            next[index] = updated
            return save(next)
        }, grant: { ManagedSettingsService.shared.grantBonus(until: $0) })
    }

    public func rejectChore(choreId: UUID) {
        guard GuardianActions.current != nil,
              let index = chores.firstIndex(where: { $0.id == choreId }),
              chores[index].status == .waitingApproval else { return }
        var next = chores
        next[index].status = .rejected
        save(next)
    }

    public func deleteChore(choreId: UUID) {
        guard GuardianActions.current != nil else { return }
        save(chores.filter { $0.id != choreId })
    }

    private func seedDefaultChores() {
        let language = LocalizationManager.shared
        guard let profile = ChildProfileService.shared.activeProfile else { return }
        save([
            ChoreTask(title: language.tr("Сделать домашнее задание", "Finish homework"), rewardMinutes: 45,
                      assignedChildName: profile.name, assignedChildID: profile.id),
            ChoreTask(title: language.tr("Убрать в своей комнате", "Tidy my room"), rewardMinutes: 30,
                      assignedChildName: profile.name, assignedChildID: profile.id),
            ChoreTask(title: language.tr("Почитать книгу 30 минут", "Read for 30 minutes"), rewardMinutes: 30,
                      assignedChildName: profile.name, assignedChildID: profile.id)
        ])
    }
}
