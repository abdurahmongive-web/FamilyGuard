// DeviceActivityService.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Этот сервис управляет РАСПИСАНИЯМИ и МОНИТОРИНГОМ через DeviceActivityCenter.
// Проверяет ограничения Apple (минимум 15 минут интервала, start != end,
// не более 20 активных мониторингов) и сообщает об ошибках в UI.

import Foundation
import Combine
import DeviceActivity
import FamilyControls

@MainActor
final class DeviceActivityService: ObservableObject {
    
    // MARK: - Singleton
    
    static let shared = DeviceActivityService()
    
    // MARK: - Constants
    
    private let maxSimultaneousActivities = RestrictionPolicy.monitorCapacity
    
    // MARK: - Properties
    
    private let center = DeviceActivityCenter()
    
    @Published var activeMonitorings: [String] = []
    @Published var errorMessage: String?
    
    // MARK: - Init
    
    private init() {
        refreshActiveMonitorings()
    }
    
    // MARK: - Daily Limit Monitoring
    
    @discardableResult
    func startDailyLimitMonitoring(for limit: AppLimit) -> Bool {
        errorMessage = nil
        guard AppGroupStorage.shared.isAppGroupAvailable,
              FamilyControlsService.shared.isAuthorized else {
            errorMessage = "Screen Time authorization or App Groups access is unavailable. Check app signing and permissions."
            return false
        }
        
        guard limit.isEnabled else {
            print("ℹ️ [DeviceActivityService] Лимит '\(limit.name)' отключён, пропускаем")
            return false
        }
        
        guard limit.hasSelection else {
            errorMessage = "Limit '\(limit.name)' has no selected apps, categories, or websites."
            return false
        }
        
        guard limit.minutesPerDay > 0 else {
            errorMessage = "Limit '\(limit.name)' must be greater than 0 minutes."
            return false
        }
        
        let activityName = DeviceActivityName("com.familyguard.limit.\(limit.id.uuidString)")
        let existingActivities = center.activities
        if !existingActivities.contains(activityName) && existingActivities.count >= maxSimultaneousActivities {
            errorMessage = "Maximum limit of \(maxSimultaneousActivities) active DeviceActivity schedules reached. Disable or delete an existing rule first."
            return false
        }
        
        let schedule = DeviceActivitySchedule(
            intervalStart: DateComponents(hour: 0, minute: 0),
            intervalEnd: DateComponents(hour: 23, minute: 59),
            repeats: true
        )
        
        let limitEvent = DeviceActivityEvent(
            applications: limit.selection.applicationTokens,
            categories: limit.selection.categoryTokens,
            webDomains: limit.selection.webDomainTokens,
            threshold: limit.thresholdDateComponents
        )
        
        var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [
            .dailyLimitReached: limitEvent
        ]
        
        // Предупреждение за 10 минут добавляем только если лимит строго больше 10 минут
        if limit.minutesPerDay > 10 {
            let warningMinutes = limit.minutesPerDay - 10
            let warningEvent = DeviceActivityEvent(
                applications: limit.selection.applicationTokens,
                categories: limit.selection.categoryTokens,
                webDomains: limit.selection.webDomainTokens,
                threshold: DateComponents(
                    hour: warningMinutes / 60,
                    minute: warningMinutes % 60
                )
            )
            events[.dailyLimitWarning] = warningEvent
        }
        
        do {
            try center.startMonitoring(
                activityName,
                during: schedule,
                events: events
            )
            
            print("✅ [DeviceActivityService] Мониторинг лимита '\(limit.name)' запущен (\(limit.formattedLimit))")
            refreshActiveMonitorings()
            return true
        } catch {
            print("❌ [DeviceActivityService] Ошибка запуска мониторинга: \(error)")
            errorMessage = "Failed to start monitoring for '\(limit.name)': \(error.localizedDescription)"
            return false
        }
    }
    
    func stopDailyLimitMonitoring(for limit: AppLimit) {
        let activityName = DeviceActivityName("com.familyguard.limit.\(limit.id.uuidString)")
        center.stopMonitoring([activityName])
        
        print("⏹️ [DeviceActivityService] Мониторинг лимита '\(limit.name)' остановлен")
        refreshActiveMonitorings()
    }
    
    // MARK: - Schedule Monitoring
    
    @discardableResult
    func startScheduleMonitoring(for schedule: BlockSchedule) -> Bool {
        errorMessage = nil
        guard AppGroupStorage.shared.isAppGroupAvailable,
              FamilyControlsService.shared.isAuthorized else {
            errorMessage = "Screen Time authorization or App Groups access is unavailable. Check app signing and permissions."
            return false
        }
        
        guard schedule.isEnabled else {
            print("ℹ️ [DeviceActivityService] Расписание '\(schedule.name)' отключено")
            return false
        }
        
        guard schedule.hasSelection else {
            errorMessage = "Schedule '\(schedule.name)' has no selected apps, categories, or websites."
            return false
        }
        
        guard schedule.isValidInterval else {
            errorMessage = "Schedule '\(schedule.name)' must be at least 15 minutes long and have different start and end times."
            return false
        }

        guard !schedule.isExpiredOneTime() else {
            errorMessage = "One-time schedule '\(schedule.name)' has already ended."
            return false
        }
        
        let existingActivities = center.activities
        if !existingActivities.contains(schedule.activityName) && existingActivities.count >= maxSimultaneousActivities {
            errorMessage = "Maximum limit of \(maxSimultaneousActivities) active DeviceActivity schedules reached. Disable or delete an existing rule first."
            return false
        }
        
        let components = schedule.scheduledDateComponents()
        let deviceSchedule = DeviceActivitySchedule(
            intervalStart: components.start,
            intervalEnd: components.end,
            repeats: schedule.repeats,
            warningTime: schedule.warningDateComponents
        )
        
        do {
            try center.startMonitoring(
                schedule.activityName,
                during: deviceSchedule,
                events: [:]
            )
            
            print("✅ [DeviceActivityService] Расписание '\(schedule.name)' запущено (\(schedule.formattedTimeRange))")
            refreshActiveMonitorings()
            return true
        } catch {
            print("❌ [DeviceActivityService] Ошибка запуска расписания: \(error)")
            errorMessage = "Failed to start schedule '\(schedule.name)': \(error.localizedDescription)"
            return false
        }
    }
    
    func stopScheduleMonitoring(for schedule: BlockSchedule) {
        center.stopMonitoring([schedule.activityName])
        
        print("⏹️ [DeviceActivityService] Расписание '\(schedule.name)' остановлено")
        refreshActiveMonitorings()
    }
    
    // MARK: - Stop All
    
    func stopAllMonitoring() {
        center.stopMonitoring()
        print("⏹️ [DeviceActivityService] ВСЕ мониторинги остановлены")
        refreshActiveMonitorings()
    }
    
    // MARK: - Status
    
    func refreshActiveMonitorings() {
        activeMonitorings = center.activities.map { $0.rawValue }
    }

    // Restart only missing activities, so a foreground refresh never resets
    // the accumulated use of another daily limit.
    func restoreMissingMonitoring() {
        guard !RecoveryBarrier.paused, FamilyLink.shared.archive.recovery == nil else { return }
        refreshActiveMonitorings()
        let storage = AppGroupStorage.shared
        guard storage.isAppGroupAvailable, FamilyControlsService.shared.isAuthorized,
              !FamilyLink.shared.blocked else { return }
        if let child = FamilyLink.shared.archive.entries.first(where: { $0.identity.role == .child }) {
            guard child.installing == nil, child.receipt.result == .installed,
                  child.installed == child.receipt.stamp else { return }
            if let limits = storage.checkedLimits(required: true), let schedules = storage.checkedSchedules(required: true) {
                ManagedSettingsService.shared.protectRuleClock(limits.contains(where: \.isEnabled) ||
                                                              schedules.contains(where: \.isEnabled))
            }
        }
        ManagedSettingsService.shared.restoreManualBlockIfNeeded()
        let existing = Set(activeMonitorings)
        for limit in storage.loadLimits() where limit.isEnabled &&
            !existing.contains("com.familyguard.limit.\(limit.id.uuidString)") {
            startDailyLimitMonitoring(for: limit)
        }
        for schedule in storage.loadSchedules() where schedule.isEnabled &&
            !schedule.isExpiredOneTime() && !existing.contains(schedule.activityName.rawValue) {
            startScheduleMonitoring(for: schedule)
        }
    }
    
    var hasActiveMonitorings: Bool {
        !center.activities.isEmpty
    }
}
