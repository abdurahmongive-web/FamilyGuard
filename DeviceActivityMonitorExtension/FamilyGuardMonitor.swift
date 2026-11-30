// FamilyGuardMonitor.swift
// DeviceActivityMonitorExtension
//
// Фоновый системный сторож.
// Автоматически обрабатывает расписания и лимиты с учётом конкретного activity/event,
// статуса "Отключить сон на сегодня" и активного бонусного времени.

import DeviceActivity
import ManagedSettings
import FamilyControls
import Foundation
import UserNotifications

// MARK: - Локальные расширения для имён хранилищ и событий (должны совпадать с Constants.swift)

private extension ManagedSettingsStore.Name {
    static let dailyLimit = ManagedSettingsStore.Name("com.familyguard.store.dailyLimit")
    static let schedule = ManagedSettingsStore.Name("com.familyguard.store.schedule")
}

private extension DeviceActivityEvent.Name {
    static let dailyLimitReached = Self("com.familyguard.event.dailyLimitReached")
    static let dailyLimitWarning = Self("com.familyguard.event.dailyLimitWarning")
}

// MARK: - Codable-зеркала моделей из основного приложения

private struct MonitorLimitRecord: Codable {
    let id: UUID
    var name: String
    var minutesPerDay: Int
    var selection: FamilyActivitySelection
    var isEnabled: Bool
    let createdAt: Date
}

private struct MonitorScheduleRecord: Codable {
    let id: UUID
    var name: String
    var startHour: Int
    var startMinute: Int
    var endHour: Int
    var endMinute: Int
    var selection: FamilyActivitySelection
    var isEnabled: Bool
    var repeats: Bool
    var warningMinutesBefore: Int
    let createdAt: Date
    
    var isBedtime: Bool {
        let lower = name.lowercased()
        if lower.contains("bedtime") || lower.contains("sleep") || lower.contains("сон") || lower.contains("ноч") {
            return true
        }
        return startHour >= 20 && endHour <= 10 && startHour > endHour
    }
}

// MARK: - Локальный доступ к AppGroup (ключи совпадают с Constants.swift / AppGroupStorage.swift)

private enum MonitorStorage {
    static let suiteName = "group.com.familyguard.shared"
    
    static var defaults: UserDefaults? {
        UserDefaults(suiteName: suiteName)
    }
    
    static func isBedtimeSuspendedTonight() -> Bool {
        guard defaults?.bool(forKey: "familyguard.isBedtimeSuspendedTonight") == true else {
            return false
        }
        if let suspendedAt = defaults?.object(forKey: "familyguard.bedtimeSuspendedDate") as? Date,
           Date().timeIntervalSince(suspendedAt) > 14 * 3600 {
            setBedtimeSuspendedTonight(false)
            return false
        }
        return true
    }
    
    static func setBedtimeSuspendedTonight(_ value: Bool) {
        defaults?.set(value, forKey: "familyguard.isBedtimeSuspendedTonight")
        if value {
            defaults?.set(Date(), forKey: "familyguard.bedtimeSuspendedDate")
        } else {
            defaults?.removeObject(forKey: "familyguard.bedtimeSuspendedDate")
        }
    }
    
    static func isDailyLimitSuspendedToday() -> Bool {
        guard defaults?.bool(forKey: "familyguard.isDailyLimitSuspendedToday") == true else {
            return false
        }
        if let date = defaults?.object(forKey: "familyguard.dailyLimitSuspendedDate") as? Date,
           !Calendar.current.isDateInToday(date) {
            setDailyLimitSuspendedToday(false)
            return false
        }
        return true
    }
    
    static func setDailyLimitSuspendedToday(_ value: Bool) {
        defaults?.set(value, forKey: "familyguard.isDailyLimitSuspendedToday")
        if value {
            defaults?.set(Date(), forKey: "familyguard.dailyLimitSuspendedDate")
        } else {
            defaults?.removeObject(forKey: "familyguard.dailyLimitSuspendedDate")
        }
    }
    
    static func setDailyLimitReachedToday(_ value: Bool) {
        defaults?.set(value, forKey: "familyguard.isDailyLimitReachedToday")
        if value {
            defaults?.set(Date(), forKey: "familyguard.dailyLimitReachedDate")
        } else {
            defaults?.removeObject(forKey: "familyguard.dailyLimitReachedDate")
        }
    }
    
    static func isBonusTimeActive() -> Bool {
        guard let expiration = defaults?.object(forKey: "familyguard.bonusTimeExpiration") as? Date else {
            return false
        }
        return expiration > Date()
    }
    
    static func clearBonusExpiration() {
        defaults?.removeObject(forKey: "familyguard.bonusTimeExpiration")
        defaults?.set(false, forKey: "familyguard.bonusShouldReapplyDailyLimit")
    }
    
    static func loadSelection() -> FamilyActivitySelection? {
        guard let data = defaults?.data(forKey: "familyguard.selectedActivities") else { return nil }
        return try? PropertyListDecoder().decode(FamilyActivitySelection.self, from: data)
    }
    
    static func loadLimits() -> [MonitorLimitRecord] {
        guard let data = defaults?.data(forKey: "familyguard.limitsConfig") else { return [] }
        return (try? PropertyListDecoder().decode([MonitorLimitRecord].self, from: data)) ?? []
    }
    
    static func loadSchedules() -> [MonitorScheduleRecord] {
        guard let data = defaults?.data(forKey: "familyguard.schedulesConfig") else { return [] }
        return (try? PropertyListDecoder().decode([MonitorScheduleRecord].self, from: data)) ?? []
    }
    
    static func loadActiveScheduleIDs() -> Set<String> {
        Set(defaults?.stringArray(forKey: "familyguard.activeScheduleIDs") ?? [])
    }
    
    static func saveActiveScheduleIDs(_ ids: Set<String>) {
        defaults?.set(Array(ids), forKey: "familyguard.activeScheduleIDs")
    }
    
    static func loadReachedLimitIDs() -> Set<String> {
        if let date = defaults?.object(forKey: "familyguard.reachedLimitIDsDate") as? Date,
           !Calendar.current.isDateInToday(date) {
            saveReachedLimitIDs([])
            return []
        }
        return Set(defaults?.stringArray(forKey: "familyguard.reachedLimitIDs") ?? [])
    }
    
    static func saveReachedLimitIDs(_ ids: Set<String>) {
        defaults?.set(Array(ids), forKey: "familyguard.reachedLimitIDs")
        if ids.isEmpty {
            defaults?.removeObject(forKey: "familyguard.reachedLimitIDsDate")
        } else {
            defaults?.set(Date(), forKey: "familyguard.reachedLimitIDsDate")
        }
    }
}

// MARK: - Основной монитор активности

public final class FamilyGuardMonitor: DeviceActivityMonitor {
    
    private let dailyLimitStore = ManagedSettingsStore(named: .dailyLimit)
    private let scheduleStore = ManagedSettingsStore(named: .schedule)
    
    private let limitPrefix = "com.familyguard.limit."
    private let customSchedulePrefix = "com.familyguard.custom."
    
    // MARK: - Interval Lifecycle
    
    public override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        
        if let limitID = limitID(from: activity) {
            // Новый дневной интервал лимита (00:00) — сбрасываем вчерашние состояния лимита
            var reached = MonitorStorage.loadReachedLimitIDs()
            reached.remove(limitID)
            MonitorStorage.saveReachedLimitIDs(reached)
            
            if reached.isEmpty {
                MonitorStorage.setDailyLimitSuspendedToday(false)
                MonitorStorage.setDailyLimitReachedToday(false)
                MonitorStorage.clearBonusExpiration()
            }
            recomputeDailyLimitStore(reachedIDs: reached)
            return
        }
        
        let scheduleID = scheduleID(from: activity)
        let schedules = MonitorStorage.loadSchedules()
        let matchedSchedule = schedules.first { $0.id.uuidString == scheduleID }
        
        let isBedtimeActivity = matchedSchedule?.isBedtime ?? (activity.rawValue == "com.familyguard.bedtime")
        if isBedtimeActivity && MonitorStorage.isBedtimeSuspendedTonight() {
            print("🌙 [FamilyGuardMonitor] Ночной режим ПРОПУЩЕН на эту ночь по разрешению опекуна.")
            return
        }
        
        var activeIDs = MonitorStorage.loadActiveScheduleIDs()
        if let id = scheduleID {
            activeIDs.insert(id)
        } else {
            activeIDs.insert(activity.rawValue)
        }
        MonitorStorage.saveActiveScheduleIDs(activeIDs)
        recomputeScheduleStore(activeIDs: activeIDs, schedules: schedules)
    }
    
    public override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        
        if let limitID = limitID(from: activity) {
            var reached = MonitorStorage.loadReachedLimitIDs()
            reached.remove(limitID)
            MonitorStorage.saveReachedLimitIDs(reached)
            recomputeDailyLimitStore(reachedIDs: reached)
            
            MonitorStorage.setDailyLimitSuspendedToday(false)
            MonitorStorage.setDailyLimitReachedToday(false)
            MonitorStorage.clearBonusExpiration()
            print("☀️ [FamilyGuardMonitor] Дневной лимит \(limitID) сброшен на новый день")
            return
        }
        
        let key = scheduleID(from: activity) ?? activity.rawValue
        let schedules = MonitorStorage.loadSchedules()
        let matchedSchedule = schedules.first { $0.id.uuidString == key }
        
        var activeIDs = MonitorStorage.loadActiveScheduleIDs()
        activeIDs.remove(key)
        MonitorStorage.saveActiveScheduleIDs(activeIDs)
        recomputeScheduleStore(activeIDs: activeIDs, schedules: schedules)
        
        let isBedtimeActivity = matchedSchedule?.isBedtime ?? (activity.rawValue == "com.familyguard.bedtime")
        if isBedtimeActivity {
            MonitorStorage.setBedtimeSuspendedTonight(false)
            print("☀️ [FamilyGuardMonitor] Утро наступило: пропуск сна сброшен")
        }
    }
    
    // MARK: - Event Lifecycle (Лимиты)
    
    public override func eventDidReachThreshold(
        _ event: DeviceActivityEvent.Name,
        activity: DeviceActivityName
    ) {
        super.eventDidReachThreshold(event, activity: activity)
        
        let limitUUID = limitID(from: activity)
        let limits = MonitorStorage.loadLimits()
        let matchedLimit = limits.first { $0.id.uuidString == limitUUID }
        
        if event == .dailyLimitWarning {
            guard !MonitorStorage.isDailyLimitSuspendedToday() else { return }
            let remaining = (matchedLimit?.minutesPerDay ?? 0) > 10 ? 10 : max(matchedLimit?.minutesPerDay ?? 10, 1)
            let title = matchedLimit?.name ?? "Дневной лимит"
            sendLocalWarning(
                title: "⏰ \(title)",
                body: "Осталось \(remaining) мин. доступного времени."
            )
            return
        }
        
        guard event == .dailyLimitReached else { return }
        
        if MonitorStorage.isDailyLimitSuspendedToday() {
            print("ℹ️ [FamilyGuardMonitor] Дневной лимит достигнут, но снят родителем на сегодня")
            return
        }
        
        if MonitorStorage.isBonusTimeActive() {
            print("ℹ️ [FamilyGuardMonitor] Дневной лимит достигнут, но активно бонусное время")
            return
        }
        
        var reached = MonitorStorage.loadReachedLimitIDs()
        if let id = limitUUID {
            reached.insert(id)
        } else {
            reached.insert(activity.rawValue)
        }
        MonitorStorage.saveReachedLimitIDs(reached)
        MonitorStorage.setDailyLimitReachedToday(true)
        recomputeDailyLimitStore(reachedIDs: reached, limits: limits)
        
        let title = matchedLimit?.name ?? "Дневной лимит"
        sendLocalWarning(
            title: "🚫 Лимит достигнут",
            body: "\(title): доступ ограничен на сегодня."
        )
    }
    
    // MARK: - Warnings
    
    public override func intervalWillStartWarning(for activity: DeviceActivityName) {
        super.intervalWillStartWarning(for: activity)
        guard limitID(from: activity) == nil else { return }
        
        let key = scheduleID(from: activity) ?? activity.rawValue
        let schedules = MonitorStorage.loadSchedules()
        let matchedSchedule = schedules.first { $0.id.uuidString == key }
        
        let isBedtimeActivity = matchedSchedule?.isBedtime ?? (activity.rawValue == "com.familyguard.bedtime")
        if isBedtimeActivity && MonitorStorage.isBedtimeSuspendedTonight() {
            return
        }
        
        let scheduleName = matchedSchedule?.name ?? "Расписание"
        let mins = max(matchedSchedule?.warningMinutesBefore ?? 15, 1)
        sendLocalWarning(
            title: "📅 Скоро: \(scheduleName)",
            body: "Через \(mins) мин. начнётся действие расписания."
        )
    }
    
    public override func eventWillReachThresholdWarning(
        _ event: DeviceActivityEvent.Name,
        activity: DeviceActivityName
    ) {
        super.eventWillReachThresholdWarning(event, activity: activity)
        guard event == .dailyLimitReached else { return }
        guard !MonitorStorage.isDailyLimitSuspendedToday() else { return }
        
        let limitUUID = limitID(from: activity)
        let matchedLimit = MonitorStorage.loadLimits().first { $0.id.uuidString == limitUUID }
        let limitName = matchedLimit?.name ?? "Дневной лимит"
        let totalMinutes = matchedLimit?.minutesPerDay ?? 0
        let body: String
        if totalMinutes > 10 {
            body = "Осталось около 10 мин. доступного времени."
        } else if totalMinutes > 0 {
            body = "Скоро будет достигнут дневной лимит (\(totalMinutes) мин.)."
        } else {
            body = "Скоро будет достигнут дневной лимит."
        }
        
        sendLocalWarning(
            title: "⏰ \(limitName)",
            body: body
        )
    }
    
    // MARK: - Helpers
    
    private func limitID(from activity: DeviceActivityName) -> String? {
        guard activity.rawValue.hasPrefix(limitPrefix) else { return nil }
        return String(activity.rawValue.dropFirst(limitPrefix.count))
    }
    
    private func scheduleID(from activity: DeviceActivityName) -> String? {
        guard activity.rawValue.hasPrefix(customSchedulePrefix) else { return nil }
        return String(activity.rawValue.dropFirst(customSchedulePrefix.count))
    }
    
    private func recomputeDailyLimitStore(
        reachedIDs: Set<String>,
        limits: [MonitorLimitRecord] = MonitorStorage.loadLimits()
    ) {
        guard !reachedIDs.isEmpty else {
            dailyLimitStore.clearAllSettings()
            return
        }
        
        let matchedLimits = limits.filter { $0.isEnabled && reachedIDs.contains($0.id.uuidString) }
        let selections: [FamilyActivitySelection]
        if !matchedLimits.isEmpty {
            selections = matchedLimits.map { $0.selection }
        } else if limits.isEmpty, let fallback = MonitorStorage.loadSelection() {
            selections = [fallback]
        } else {
            selections = []
        }
        
        applyCombinedSelections(selections, to: dailyLimitStore)
    }
    
    private func recomputeScheduleStore(
        activeIDs: Set<String>,
        schedules: [MonitorScheduleRecord]
    ) {
        guard !activeIDs.isEmpty else {
            scheduleStore.clearAllSettings()
            return
        }
        
        let suspendBedtime = MonitorStorage.isBedtimeSuspendedTonight()
        let activeSchedules = schedules.filter { schedule in
            schedule.isEnabled &&
            activeIDs.contains(schedule.id.uuidString) &&
            !(schedule.isBedtime && suspendBedtime)
        }
        
        let selections: [FamilyActivitySelection]
        if !activeSchedules.isEmpty {
            selections = activeSchedules.map { $0.selection }
        } else if schedules.isEmpty, let fallback = MonitorStorage.loadSelection(), !suspendBedtime {
            selections = [fallback]
        } else {
            selections = []
        }
        
        applyCombinedSelections(selections, to: scheduleStore)
    }
    
    private func applyCombinedSelections(
        _ selections: [FamilyActivitySelection],
        to store: ManagedSettingsStore
    ) {
        var combined = FamilyActivitySelection()
        for item in selections {
            combined.applicationTokens.formUnion(item.applicationTokens)
            combined.categoryTokens.formUnion(item.categoryTokens)
            combined.webDomainTokens.formUnion(item.webDomainTokens)
        }
        
        let hasAny = !combined.applicationTokens.isEmpty ||
                     !combined.categoryTokens.isEmpty ||
                     !combined.webDomainTokens.isEmpty
        
        guard hasAny else {
            store.clearAllSettings()
            return
        }
        
        store.shield.applications = combined.applicationTokens.isEmpty ? nil : combined.applicationTokens
        store.shield.applicationCategories = combined.categoryTokens.isEmpty ? nil : .specific(combined.categoryTokens)
        store.shield.webDomains = combined.webDomainTokens.isEmpty ? nil : combined.webDomainTokens
    }
    
    private func sendLocalWarning(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
}
