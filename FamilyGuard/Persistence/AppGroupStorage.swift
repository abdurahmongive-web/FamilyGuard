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
        checkedLimits() ?? []
    }

    func checkedLimits(required: Bool = false) -> [AppLimit]? {
        RestrictionPolicy.readRules(StorageKeys.limitsConfiguration, from: sharedDefaults, as: [AppLimit].self,
                                    required: required)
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
        if !isActive { sharedDefaults.removeObject(forKey: StorageKeys.blockNowSelection) }
    }

    func saveBlockSelection(_ selection: FamilyActivitySelection) -> Bool {
        guard let data = try? PropertyListEncoder().encode(selection) else { return false }
        sharedDefaults.set(data, forKey: StorageKeys.blockNowSelection)
        return loadBlockSelection() == selection
    }

    func loadBlockSelection() -> FamilyActivitySelection? {
        guard let data = sharedDefaults.data(forKey: StorageKeys.blockNowSelection) else { return nil }
        return try? PropertyListDecoder().decode(FamilyActivitySelection.self, from: data)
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
    
    var restrictionPolicy: RestrictionPolicy { RestrictionPolicy(sharedDefaults) }

    func setBedtimeSuspendedTonight(_ suspended: Bool) {
        restrictionPolicy.setBedtimeSkip(suspended, schedules: loadSchedules())
    }

    func isBedtimeSuspendedTonight() -> Bool { restrictionPolicy.bedtimeSuspended }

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
        restrictionPolicy.stamp(StorageKeys.dailyLimitSuspendedDate, active: suspended)
        sharedDefaults.set(suspended, forKey: StorageKeys.isDailyLimitSuspendedToday)
    }

    func isDailyLimitSuspendedToday() -> Bool { restrictionPolicy.dailySuspended }

    func setDailyLimitReachedToday(_ reached: Bool) {
        restrictionPolicy.stamp(StorageKeys.dailyLimitReachedDate, active: reached)
        sharedDefaults.set(reached, forKey: StorageKeys.isDailyLimitReachedToday)
    }

    func isDailyLimitReachedToday() -> Bool { !restrictionPolicy.reached.isEmpty }

    // MARK: - Active Schedule & Limit Tracking
    
    func loadActiveScheduleIDs() -> Set<String> {
        let array = sharedDefaults.stringArray(forKey: StorageKeys.activeScheduleIDs) ?? []
        return Set(array)
    }
    
    func saveActiveScheduleIDs(_ ids: Set<String>) {
        sharedDefaults.set(Array(ids), forKey: StorageKeys.activeScheduleIDs)
    }
    
    func loadReachedLimitIDs() -> Set<String> { restrictionPolicy.reached }

    func saveReachedLimitIDs(_ ids: Set<String>) { restrictionPolicy.saveReached(ids) }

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
        checkedSchedules() ?? []
    }

    func checkedSchedules(required: Bool = false) -> [BlockSchedule]? {
        RestrictionPolicy.readRules(StorageKeys.schedulesConfiguration, from: sharedDefaults, as: [BlockSchedule].self,
                                    required: required)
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

    // MARK: - Child Profiles

    func saveChildProfiles(_ profiles: [ChildProfile]) {
        if let data = try? JSONEncoder().encode(profiles) {
            sharedDefaults.set(data, forKey: StorageKeys.childProfiles)
        }
    }

    func loadChildProfiles() -> [ChildProfile]? {
        guard let value = sharedDefaults.object(forKey: StorageKeys.childProfiles) else { return [] }
        guard let data = value as? Data else { return nil }
        return try? JSONDecoder().decode([ChildProfile].self, from: data)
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
}
