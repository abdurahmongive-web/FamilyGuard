// AppGroupStorage.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Мост между основным приложением и фоновыми системными расширениями.
// Хранит состояние блокировок, расписаний, бонусного времени и настроек на сегодняшнюю ночь.
// В standalone/nerfed-сборках без entitlement application-groups автоматически
// использует UserDefaults.standard для надёжного сохранения данных.

import Foundation
import FamilyControls

final class AppGroupStorage {
    
    static let shared = AppGroupStorage()
    
    let isAppGroupAvailable: Bool
    private let sharedDefaults: UserDefaults
    
    private init() {
        let hasGroupContainer = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: AppConstants.appGroupID
        ) != nil
        self.isAppGroupAvailable = hasGroupContainer
        if hasGroupContainer, let groupDefaults = UserDefaults(suiteName: AppConstants.appGroupID) {
            self.sharedDefaults = groupDefaults
        } else {
            self.sharedDefaults = .standard
        }
    }
    
    // MARK: - Limits
    
    func saveLimits(_ limits: [AppLimit]) {
        if let data = try? PropertyListEncoder().encode(limits) {
            sharedDefaults.set(data, forKey: StorageKeys.limitsConfiguration)
        }
    }
    
    func loadLimits() -> [AppLimit] {
        guard let data = sharedDefaults.data(forKey: StorageKeys.limitsConfiguration) else { return [] }
        return (try? PropertyListDecoder().decode([AppLimit].self, from: data)) ?? []
    }

    // MARK: - Selection
    
    func saveSelection(_ selection: FamilyActivitySelection) {
        if let data = try? PropertyListEncoder().encode(selection) {
            sharedDefaults.set(data, forKey: StorageKeys.selectedActivities)
        }
    }
    
    func loadSelection() -> FamilyActivitySelection? {
        guard let data = sharedDefaults.data(forKey: StorageKeys.selectedActivities) else { return nil }
        return try? PropertyListDecoder().decode(FamilyActivitySelection.self, from: data)
    }
    
    func clearSelection() {
        sharedDefaults.removeObject(forKey: StorageKeys.selectedActivities)
    }
    
    // MARK: - User Role & Onboarding
    
    func saveUserRole(_ role: String) {
        sharedDefaults.set(role, forKey: StorageKeys.userRole)
    }
    
    func loadUserRole() -> String? {
        sharedDefaults.string(forKey: StorageKeys.userRole)
    }
    
    func setOnboardingCompleted() {
        sharedDefaults.set(true, forKey: StorageKeys.hasCompletedOnboarding)
    }
    
    func hasCompletedOnboarding() -> Bool {
        sharedDefaults.bool(forKey: StorageKeys.hasCompletedOnboarding)
    }
    
    func resetOnboardingAndRole() {
        sharedDefaults.removeObject(forKey: StorageKeys.hasCompletedOnboarding)
        sharedDefaults.removeObject(forKey: StorageKeys.userRole)
    }
    
    // MARK: - Block Now & Protection
    
    func setBlockNowActive(_ isActive: Bool) {
        sharedDefaults.set(isActive, forKey: StorageKeys.isBlockNowActive)
    }
    
    func isBlockNowActive() -> Bool {
        sharedDefaults.bool(forKey: StorageKeys.isBlockNowActive)
    }
    
    func setChildProtectionEnabled(_ enabled: Bool) {
        sharedDefaults.set(enabled, forKey: StorageKeys.childProtectionEnabled)
    }
    
    func isChildProtectionEnabled() -> Bool {
        sharedDefaults.bool(forKey: StorageKeys.childProtectionEnabled)
    }
    
    // MARK: - Bedtime Tonight Suspension (Отключение сна на сегодня)
    
    func setBedtimeSuspendedTonight(_ suspended: Bool) {
        sharedDefaults.set(suspended, forKey: StorageKeys.isBedtimeSuspendedTonight)
        if suspended {
            sharedDefaults.set(Date(), forKey: StorageKeys.bedtimeSuspendedDate)
        } else {
            sharedDefaults.removeObject(forKey: StorageKeys.bedtimeSuspendedDate)
        }
    }
    
    func isBedtimeSuspendedTonight() -> Bool {
        guard sharedDefaults.bool(forKey: StorageKeys.isBedtimeSuspendedTonight) else {
            return false
        }
        // Автоматический сброс через 14 часов, чтобы пропуск не остался навсегда при отсутствии extension/перезагрузке
        if let suspendedAt = sharedDefaults.object(forKey: StorageKeys.bedtimeSuspendedDate) as? Date,
           Date().timeIntervalSince(suspendedAt) > 14 * 3600 {
            setBedtimeSuspendedTonight(false)
            return false
        }
        return true
    }
    
    // MARK: - Bonus Extra Time & Daily Limit State
    
    func setBonusTimeExpiration(_ date: Date?) {
        if let date = date {
            sharedDefaults.set(date, forKey: StorageKeys.bonusTimeExpiration)
        } else {
            sharedDefaults.removeObject(forKey: StorageKeys.bonusTimeExpiration)
        }
    }
    
    func getBonusTimeExpiration() -> Date? {
        sharedDefaults.object(forKey: StorageKeys.bonusTimeExpiration) as? Date
    }
    
    func setDailyLimitSuspendedToday(_ suspended: Bool) {
        sharedDefaults.set(suspended, forKey: StorageKeys.isDailyLimitSuspendedToday)
        if suspended {
            sharedDefaults.set(Date(), forKey: StorageKeys.dailyLimitSuspendedDate)
        } else {
            sharedDefaults.removeObject(forKey: StorageKeys.dailyLimitSuspendedDate)
        }
    }
    
    func isDailyLimitSuspendedToday() -> Bool {
        guard sharedDefaults.bool(forKey: StorageKeys.isDailyLimitSuspendedToday) else {
            return false
        }
        guard let date = sharedDefaults.object(forKey: StorageKeys.dailyLimitSuspendedDate) as? Date,
              Calendar.current.isDateInToday(date) else {
            setDailyLimitSuspendedToday(false)
            return false
        }
        return true
    }
    
    func setDailyLimitReachedToday(_ reached: Bool) {
        sharedDefaults.set(reached, forKey: StorageKeys.isDailyLimitReachedToday)
        if reached {
            sharedDefaults.set(Date(), forKey: StorageKeys.dailyLimitReachedDate)
        } else {
            sharedDefaults.removeObject(forKey: StorageKeys.dailyLimitReachedDate)
        }
    }
    
    func isDailyLimitReachedToday() -> Bool {
        guard sharedDefaults.bool(forKey: StorageKeys.isDailyLimitReachedToday) else {
            return false
        }
        guard let date = sharedDefaults.object(forKey: StorageKeys.dailyLimitReachedDate) as? Date,
              Calendar.current.isDateInToday(date) else {
            setDailyLimitReachedToday(false)
            return false
        }
        return true
    }
    
    // MARK: - Active Schedule & Limit Tracking
    
    func loadActiveScheduleIDs() -> Set<String> {
        let array = sharedDefaults.stringArray(forKey: StorageKeys.activeScheduleIDs) ?? []
        return Set(array)
    }
    
    func saveActiveScheduleIDs(_ ids: Set<String>) {
        sharedDefaults.set(Array(ids), forKey: StorageKeys.activeScheduleIDs)
    }
    
    func loadReachedLimitIDs() -> Set<String> {
        let array = sharedDefaults.stringArray(forKey: StorageKeys.reachedLimitIDs) ?? []
        guard !array.isEmpty else { return [] }
        guard let date = sharedDefaults.object(forKey: StorageKeys.reachedLimitIDsDate) as? Date,
              Calendar.current.isDateInToday(date) else {
            saveReachedLimitIDs([])
            return []
        }
        return Set(array)
    }
    
    func saveReachedLimitIDs(_ ids: Set<String>) {
        sharedDefaults.set(Array(ids), forKey: StorageKeys.reachedLimitIDs)
        if ids.isEmpty {
            sharedDefaults.removeObject(forKey: StorageKeys.reachedLimitIDsDate)
        } else {
            sharedDefaults.set(Date(), forKey: StorageKeys.reachedLimitIDsDate)
        }
    }
    
    // MARK: - Chores & Habit Streak
    
    func saveChoresData(_ data: Data) {
        sharedDefaults.set(data, forKey: StorageKeys.choresList)
    }
    
    func loadChoresData() -> Data? {
        sharedDefaults.data(forKey: StorageKeys.choresList)
    }

    func setChoresSeeded(_ seeded: Bool) {
        sharedDefaults.set(seeded, forKey: StorageKeys.choresSeeded)
    }

    func hasChoresSeeded() -> Bool {
        sharedDefaults.bool(forKey: StorageKeys.choresSeeded)
    }
    
    func saveHabitStreakData(_ data: Data) {
        sharedDefaults.set(data, forKey: StorageKeys.habitStreak)
    }
    
    func loadHabitStreakData() -> Data? {
        sharedDefaults.data(forKey: StorageKeys.habitStreak)
    }
    
    // MARK: - Schedules
    
    func saveSchedules(_ schedules: [BlockSchedule]) {
        if let data = try? PropertyListEncoder().encode(schedules) {
            sharedDefaults.set(data, forKey: StorageKeys.schedulesConfiguration)
        }
    }
    
    func loadSchedules() -> [BlockSchedule] {
        guard let data = sharedDefaults.data(forKey: StorageKeys.schedulesConfiguration) else { return [] }
        return (try? PropertyListDecoder().decode([BlockSchedule].self, from: data)) ?? []
    }
    
    // MARK: - Parental Settings
    
    func saveParentalSettings(_ settings: ParentalSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            sharedDefaults.set(data, forKey: StorageKeys.parentalSettings)
        }
    }
    
    func loadParentalSettings() -> ParentalSettings {
        guard let data = sharedDefaults.data(forKey: StorageKeys.parentalSettings),
              let decoded = try? JSONDecoder().decode(ParentalSettings.self, from: data) else {
            // По умолчанию quickPasscode выключен, пока родитель сам не задаст код
            return ParentalSettings(
                isStudyFocusEnabled: false,
                isQuickPasscodeEnabled: false,
                quickPasscodeHash: "",
                isHabitStreakEnabled: true,
                weekendBonusMinutesForStreak: 30
            )
        }
        return decoded
    }

    // MARK: - Child Profiles & Pro Status

    func saveChildProfiles(_ profiles: [ChildProfile]) {
        if let data = try? JSONEncoder().encode(profiles) {
            sharedDefaults.set(data, forKey: StorageKeys.childProfiles)
        }
    }

    func loadChildProfiles() -> [ChildProfile] {
        guard let data = sharedDefaults.data(forKey: StorageKeys.childProfiles) else { return [] }
        return (try? JSONDecoder().decode([ChildProfile].self, from: data)) ?? []
    }

    func saveActiveChildProfileID(_ id: UUID?) {
        if let id {
            sharedDefaults.set(id.uuidString, forKey: StorageKeys.activeChildProfileID)
        } else {
            sharedDefaults.removeObject(forKey: StorageKeys.activeChildProfileID)
        }
    }

    func loadActiveChildProfileID() -> UUID? {
        guard let raw = sharedDefaults.string(forKey: StorageKeys.activeChildProfileID) else { return nil }
        return UUID(uuidString: raw)
    }

    func setProActive(_ isPro: Bool) {
        sharedDefaults.set(isPro, forKey: StorageKeys.isProActive)
    }

    func isProActive() -> Bool {
        sharedDefaults.bool(forKey: StorageKeys.isProActive)
    }
}
