// AppGroupStorage.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Мост между основным приложением и фоновыми системными расширениями.
// Хранит состояние блокировок, расписаний, бонусного времени и настроек на сегодняшнюю ночь.

import Foundation
import FamilyControls

public final class AppGroupStorage {
    
    public static let shared = AppGroupStorage()
    
    private let sharedDefaults: UserDefaults?
    
    private enum Keys {
        static let selectedActivities = "familyguard.selectedActivities"
        static let userRole = "familyguard.userRole"
        static let hasCompletedOnboarding = "familyguard.hasCompletedOnboarding"
        static let isBlockNowActive = "familyguard.isBlockNowActive"
        static let childProtectionEnabled = "familyguard.childProtectionEnabled"
        static let isBedtimeSuspendedTonight = "familyguard.isBedtimeSuspendedTonight"
        static let isDailyLimitSuspendedToday = "familyguard.isDailyLimitSuspendedToday"
        static let bonusTimeExpiration = "familyguard.bonusTimeExpiration"
        static let limitsConfig = "familyguard.limitsConfig"
        static let schedulesConfig = "familyguard.schedulesConfig"
    }
    
    private init() {
        self.sharedDefaults = UserDefaults(suiteName: Constants.appGroupID)
    }
    
    // MARK: - Selection
    
    public func saveSelection(_ selection: FamilyActivitySelection) {
        if let data = try? PropertyListEncoder().encode(selection) {
            sharedDefaults?.set(data, forKey: Keys.selectedActivities)
        }
    }
    
    public func loadSelection() -> FamilyActivitySelection? {
        guard let data = sharedDefaults?.data(forKey: Keys.selectedActivities) else { return nil }
        return try? PropertyListDecoder().decode(FamilyActivitySelection.self, from: data)
    }
    
    public func clearSelection() {
        sharedDefaults?.removeObject(forKey: Keys.selectedActivities)
    }
    
    // MARK: - User Role & Onboarding
    
    public func saveUserRole(_ role: String) {
        sharedDefaults?.set(role, forKey: Keys.userRole)
    }
    
    public func loadUserRole() -> String? {
        sharedDefaults?.string(forKey: Keys.userRole)
    }
    
    public func setOnboardingCompleted() {
        sharedDefaults?.set(true, forKey: Keys.hasCompletedOnboarding)
    }
    
    public func hasCompletedOnboarding() -> Bool {
        sharedDefaults?.bool(forKey: Keys.hasCompletedOnboarding) ?? false
    }
    
    // MARK: - Block Now & Protection
    
    public func setBlockNowActive(_ isActive: Bool) {
        sharedDefaults?.set(isActive, forKey: Keys.isBlockNowActive)
    }
    
    public func isBlockNowActive() -> Bool {
        sharedDefaults?.bool(forKey: Keys.isBlockNowActive) ?? false
    }
    
    public func setChildProtectionEnabled(_ enabled: Bool) {
        sharedDefaults?.set(enabled, forKey: Keys.childProtectionEnabled)
    }
    
    public func isChildProtectionEnabled() -> Bool {
        sharedDefaults?.bool(forKey: Keys.childProtectionEnabled) ?? false
    }
    
    // MARK: - Bedtime Tonight Suspension (Отключение сна на сегодня)
    
    public func setBedtimeSuspendedTonight(_ suspended: Bool) {
        sharedDefaults?.set(suspended, forKey: Keys.isBedtimeSuspendedTonight)
    }
    
    public func isBedtimeSuspendedTonight() -> Bool {
        sharedDefaults?.bool(forKey: Keys.isBedtimeSuspendedTonight) ?? false
    }
    
    // MARK: - Bonus Extra Time (Продление времени)
    
    public func setBonusTimeExpiration(_ date: Date?) {
        sharedDefaults?.set(date, forKey: Keys.bonusTimeExpiration)
    }
    
    public func getBonusTimeExpiration() -> Date? {
        sharedDefaults?.object(forKey: Keys.bonusTimeExpiration) as? Date
    }
    
    public func setDailyLimitSuspendedToday(_ suspended: Bool) {
        sharedDefaults?.set(suspended, forKey: Keys.isDailyLimitSuspendedToday)
    }
    
    public func isDailyLimitSuspendedToday() -> Bool {
        sharedDefaults?.bool(forKey: Keys.isDailyLimitSuspendedToday) ?? false
    }
    
    // MARK: - Schedules & Limits
    
    public func saveSchedules(_ schedules: [BlockSchedule]) {
        if let data = try? PropertyListEncoder().encode(schedules) {
            sharedDefaults?.set(data, forKey: Keys.schedulesConfig)
        }
    }
    
    public func loadSchedules() -> [BlockSchedule] {
        guard let data = sharedDefaults?.data(forKey: Keys.schedulesConfig) else { return [] }
        return (try? PropertyListDecoder().decode([BlockSchedule].self, from: data)) ?? []
    }
}
