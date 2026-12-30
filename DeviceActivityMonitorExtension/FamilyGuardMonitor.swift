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

public final class FamilyGuardMonitor: DeviceActivityMonitor {
    private let dailyLimitStore = ManagedSettingsStore(named: .dailyLimit)
    private let scheduleStore = ManagedSettingsStore(named: .schedule)
    private let defaults: UserDefaults? = {
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupID) != nil
        else { return nil }
        return UserDefaults(suiteName: AppConstants.appGroupID)
    }()

    // An old end callback can arrive after a schedule was edited or a bonus
    // extended. Never edit the rules or clear a deadline from a callback.
    public override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        refresh()
    }

    public override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        refresh()
    }

    public override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventDidReachThreshold(event, activity: activity)
        if event == .dailyLimitReached {
            refresh(threshold: limitID(from: activity))
        } else if event == .dailyLimitWarning {
            warnLimit(activity)
        }
    }

    private func read<T: Decodable & Identifiable>(_ key: String, as type: [T].Type) -> [T]? {
        guard let defaults else { return nil }
        return RestrictionPolicy.readRules(key, from: defaults, as: type, required: true)
    }

    private func refresh(threshold: String? = nil) {
        guard let defaults, !RecoveryBarrier.paused else { return }
        defer {
            // Recovery may have begun while this process was reading old rules.
            if RecoveryBarrier.paused {
                dailyLimitStore.clearAllSettings()
                scheduleStore.clearAllSettings()
            }
        }
        let policy = RestrictionPolicy(defaults)
        if let limits = read(StorageKeys.limitsConfiguration, as: [AppLimit].self) {
            let enforced = policy.dailyRules(limits, threshold: threshold)
            applyCombinedSelections(enforced.map(\.selection), to: dailyLimitStore)
        }
        if let schedules = read(StorageKeys.schedulesConfiguration, as: [BlockSchedule].self) {
            let active = policy.activeSchedules(schedules)
            defaults.set(active.map { $0.id.uuidString }, forKey: StorageKeys.activeScheduleIDs)
            applyCombinedSelections(active.map(\.selection), to: scheduleStore)
        }
    }

    public override func intervalWillStartWarning(for activity: DeviceActivityName) {
        super.intervalWillStartWarning(for: activity)
        refresh()
        guard let defaults, let schedules = read(StorageKeys.schedulesConfiguration, as: [BlockSchedule].self),
              let rule = schedules.first(where: { $0.activityName == activity }),
              rule.isEnabled, !rule.isExpiredOneTime(), rule.warningMinutesBefore > 0,
              !(rule.isBedtime && RestrictionPolicy(defaults).bedtimeSuspended) else { return }
        sendLocalWarning(title: "📅 Скоро: \(rule.name)",
                         body: "Через \(rule.warningMinutesBefore) мин. начнётся действие расписания.")
    }

    public override func eventWillReachThresholdWarning(_ event: DeviceActivityEvent.Name,
                                                       activity: DeviceActivityName) {
        super.eventWillReachThresholdWarning(event, activity: activity)
        guard event == .dailyLimitReached else { return }
        warnLimit(activity)
    }

    private func warnLimit(_ activity: DeviceActivityName) {
        refresh()
        guard let defaults, let id = limitID(from: activity),
              let limits = read(StorageKeys.limitsConfiguration, as: [AppLimit].self),
              let rule = limits.first(where: { $0.id.uuidString == id && $0.isEnabled }) else { return }
        let policy = RestrictionPolicy(defaults)
        guard !policy.dailySuspended, !policy.bonusActive, !policy.reached.contains(id) else { return }
        sendLocalWarning(title: "⏰ \(rule.name)", body: "Осталось \(min(10, rule.minutesPerDay)) мин. доступного времени.")
    }

    private func limitID(from activity: DeviceActivityName) -> String? {
        let prefix = "com.familyguard.limit."
        guard activity.rawValue.hasPrefix(prefix) else { return nil }
        return String(activity.rawValue.dropFirst(prefix.count))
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
        guard !RecoveryBarrier.paused else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
}
