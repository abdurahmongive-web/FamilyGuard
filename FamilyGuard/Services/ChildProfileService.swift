// ChildProfileService.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Управляет списком профилей детей и активным профилем ребёнка.
// Ограничение бесплатного тарифа: 1 ребёнок бесплатно;
// 2 и более профилей разрешены при активной подписке FamilyGuard Pro.

import Foundation
import Combine

@MainActor
public final class ChildProfileService: ObservableObject {

    public static let shared = ChildProfileService()
    public static let freeChildLimit = SubscriptionAccess.freeProfiles

    @Published public private(set) var profiles: [ChildProfile] = []
    @Published public private(set) var activeProfileID: UUID?

    @Published private(set) var storageError = false

    private init() {
        loadFromStorage()
    }

    public var activeProfile: ChildProfile? {
        guard !storageError, let activeProfileID else { return nil }
        return profiles.first { $0.id == activeProfileID }
    }

    public var canAddAnotherChild: Bool {
        !storageError && SubscriptionService.shared.access.canAddProfile(count: profiles.count, at: Date())
    }

    public func refreshFromStorage() {
        loadFromStorage()
    }

    @discardableResult
    public func addProfile(
        name: String,
        age: Int? = nil,
        avatarSymbol: String = "face.smiling.fill",
        color: ChildProfile.ProfileColor = .blue
    ) -> Bool {
        guard canAddAnotherChild else { return false }
        let trimmedName = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
        guard !trimmedName.isEmpty else { return false }

        let validAge = age.flatMap { (3...18).contains($0) ? $0 : nil }
        let profile = ChildProfile(
            name: trimmedName,
            age: validAge,
            avatarSymbol: avatarSymbol,
            color: color
        )
        profiles.append(profile)
        activeProfileID = profile.id
        saveToStorage()
        return true
    }

    public func updateProfile(_ updated: ChildProfile) {
        let trimmedName = String(updated.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
        guard !storageError, !trimmedName.isEmpty,
              let index = profiles.firstIndex(where: { $0.id == updated.id }) else {
            return
        }
        var sanitized = updated
        sanitized.name = trimmedName
        sanitized.age = updated.age.flatMap { (3...18).contains($0) ? $0 : nil }
        profiles[index] = sanitized
        saveToStorage()
    }

    public func selectActiveProfile(id: UUID) {
        guard !storageError, profiles.contains(where: { $0.id == id }) else { return }
        activeProfileID = id
        AppGroupStorage.shared.saveActiveChildProfileID(id)
    }

    @discardableResult
    public func deleteProfile(id: UUID) -> Bool {
        guard !storageError, profiles.count > 1, FamilyLink.shared.canDeleteProfile(id),
              let index = profiles.firstIndex(where: { $0.id == id }) else {
            return false
        }
        profiles.remove(at: index)
        if activeProfileID == id {
            activeProfileID = profiles.first?.id
        }
        saveToStorage()
        return true
    }

    // MARK: - Persistence

    private func loadFromStorage() {
        guard var loaded = AppGroupStorage.shared.loadChildProfiles(),
              Set(loaded.map(\.id)).count == loaded.count,
              !loaded.isEmpty || AppGroupStorage.shared.loadActiveChildProfileID() == nil else {
            storageError = true
            return
        }
        storageError = false
        if loaded.isEmpty {
            let defaultName = LocalizationManager.shared.tr("Ребёнок 1", "Child 1")
            let defaultProfile = ChildProfile(name: defaultName)
            loaded = [defaultProfile]
            AppGroupStorage.shared.saveChildProfiles(loaded)
        }
        profiles = loaded

        let savedActiveID = AppGroupStorage.shared.loadActiveChildProfileID()
        if let savedActiveID, loaded.contains(where: { $0.id == savedActiveID }) {
            activeProfileID = savedActiveID
        } else if loaded.count == 1 {
            activeProfileID = loaded.first?.id
            AppGroupStorage.shared.saveActiveChildProfileID(activeProfileID)
        } else {
            // Do not silently route a pending review to the first sibling.
            // A guardian can select a valid profile in the existing picker.
            activeProfileID = nil
        }
    }

    private func saveToStorage() {
        AppGroupStorage.shared.saveChildProfiles(profiles)
        AppGroupStorage.shared.saveActiveChildProfileID(activeProfileID)
    }
}
