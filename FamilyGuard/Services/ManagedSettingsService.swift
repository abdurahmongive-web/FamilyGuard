// ManagedSettingsService.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Сервис управления блокировками через ManagedSettingsStore.
// Включает:
// 1. Продление времени (+15м, +30м, +1-3 часа или полное снятие лимита на сегодня).
// 2. Пропуск ночного режима на сегодня (разрешение играть ночью без удаления расписания).
// 3. Режим фокуса на учёбе (отдельное хранилище studyFocus).

import Foundation
import Combine
import DeviceActivity
import ManagedSettings
import FamilyControls

@MainActor
public final class ManagedSettingsService: ObservableObject {
    
    public static let shared = ManagedSettingsService()
    
    // Хранилища правил Apple
    private let dailyLimitStore = ManagedSettingsStore(named: .dailyLimit)
    private let scheduleStore = ManagedSettingsStore(named: .schedule)
    private let blockNowStore = ManagedSettingsStore(named: .blockNow)
    private let protectionStore = ManagedSettingsStore(named: .protection)
    private let studyFocusStore = ManagedSettingsStore(named: .studyFocus)
    
    @Published public var isBlockNowActive: Bool = false
    @Published public var isChildProtectionActive: Bool = false
    @Published public var isBedtimeSuspendedTonight: Bool = false
    @Published public var isDailyLimitSuspendedToday: Bool = false
    @Published public var isDailyLimitReachedToday: Bool = false
    @Published public var bonusTimeRemainingMinutes: Int = 0
    @Published public var isStudyFocusActive: Bool = false
    
    private var bonusTimerTask: Task<Void, Never>?
    private var scheduledBonusMonitorExpiration: Date?
    
    private init() {
        refreshFromStorage()
    }
    
    // MARK: - Foreground / Storage Sync
    
    public func refreshFromStorage() {
        self.isBlockNowActive = AppGroupStorage.shared.isBlockNowActive()
        self.isChildProtectionActive = AppGroupStorage.shared.isChildProtectionEnabled()
        self.isBedtimeSuspendedTonight = AppGroupStorage.shared.isBedtimeSuspendedTonight()
        self.isDailyLimitSuspendedToday = AppGroupStorage.shared.isDailyLimitSuspendedToday()
        self.isDailyLimitReachedToday = AppGroupStorage.shared.isDailyLimitReachedToday() || !AppGroupStorage.shared.loadReachedLimitIDs().isEmpty
        self.isStudyFocusActive = AppGroupStorage.shared.loadParentalSettings().isStudyFocusEnabled
        
        syncBonusTimeState()
        syncDailyLimitStoreAfterRuleChange()
        syncScheduleStoreAfterRuleChange()
    }
    
    private func syncBonusTimeState() {
        guard let expiration = AppGroupStorage.shared.getBonusTimeExpiration() else {
            bonusTimerTask?.cancel()
            bonusTimerTask = nil
            bonusTimeRemainingMinutes = 0
            scheduledBonusMonitorExpiration = nil
            if AppGroupStorage.shared.isAppGroupAvailable {
                let center = DeviceActivityCenter()
                if center.activities.contains(.bonusExpiration) {
                    center.stopMonitoring([.bonusExpiration])
                }
            }
            return
        }
        
        let remainingSeconds = expiration.timeIntervalSinceNow
        if remainingSeconds <= 0 {
            reapplyLimitAfterBonus()
        } else {
            let remainingMins = max(1, Int(ceil(remainingSeconds / 60.0)))
            bonusTimeRemainingMinutes = remainingMins
            scheduleBonusExpirationTask(until: expiration)
            scheduleBonusExpirationMonitoringIfNeeded(from: Date(), until: expiration)
        }
    }
    
    private func scheduleBonusExpirationTask(until expireDate: Date) {
        bonusTimerTask?.cancel()
        bonusTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let remaining = expireDate.timeIntervalSinceNow
                if remaining <= 0 {
                    self.reapplyLimitAfterBonus()
                    return
                }
                self.bonusTimeRemainingMinutes = max(1, Int(ceil(remaining / 60.0)))
                let step = min(remaining, 15.0)
                try? await Task.sleep(nanoseconds: UInt64(max(step, 0.5) * 1_000_000_000))
            }
        }
    }

    // Do not lift a limit unless iOS accepted a background expiration monitor.
    func scheduleRemoteBonus(until end: Date) throws {
        let calendar = Calendar.current
        let start = min(Date(), end.addingTimeInterval(-16 * 60))
        let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        let schedule = DeviceActivitySchedule(intervalStart: calendar.dateComponents(fields, from: start),
                                              intervalEnd: calendar.dateComponents(fields, from: end),
                                              repeats: false)
        try DeviceActivityCenter().startMonitoring(.bonusExpiration, during: schedule)
        scheduledBonusMonitorExpiration = end
    }

    private func scheduleBonusExpirationMonitoringIfNeeded(from startDate: Date, until expireDate: Date) {
        guard AppGroupStorage.shared.isAppGroupAvailable else { return }
        let remaining = expireDate.timeIntervalSince(startDate)
        // Не отменяем уже запланированный фоновый монитор .bonusExpiration, когда осталось < 15 минут.
        guard remaining >= 15 * 60 else { return }
        
        // Ограничиваем интервал < 24 часов, чтобы start и end не совпали
        let cappedEnd = min(expireDate, startDate.addingTimeInterval(23 * 3600 + 59 * 60))
        guard cappedEnd.timeIntervalSince(startDate) >= 15 * 60 else { return }

        let center = DeviceActivityCenter()
        if center.activities.contains(.bonusExpiration),
           let scheduledEnd = scheduledBonusMonitorExpiration,
           abs(scheduledEnd.timeIntervalSince(cappedEnd)) < 5 {
            return
        }

        center.stopMonitoring([.bonusExpiration])
        scheduledBonusMonitorExpiration = nil
        
        let calendar = Calendar.current
        let startComponents = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: startDate)
        let endComponents = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: cappedEnd)
        let schedule = DeviceActivitySchedule(
            intervalStart: startComponents,
            intervalEnd: endComponents,
            repeats: false
        )
        do {
            try center.startMonitoring(.bonusExpiration, during: schedule, events: [:])
            scheduledBonusMonitorExpiration = cappedEnd
        } catch {
            print("⚠️ [ManagedSettingsService] Не удалось запланировать фоновое истечение бонуса: \(error)")
        }
    }
    
    // MARK: - Block Now (Мгновенная блокировка)
    
    @discardableResult
    public func blockNow(selection: FamilyActivitySelection) -> Bool {
        guard AppGroupStorage.shared.isAppGroupAvailable,
              FamilyControlsService.shared.isAuthorized else { return false }
        guard hasAnySelection(selection) else {
            print("⚠️ [ManagedSettingsService] Невозможно заблокировать: ничего не выбрано")
            return false
        }
        
        applySelection(selection, to: blockNowStore)
        isBlockNowActive = true
        AppGroupStorage.shared.setBlockNowActive(true)
        return true
    }
    
    public func unblock() {
        blockNowStore.clearAllSettings()
        isBlockNowActive = false
        AppGroupStorage.shared.setBlockNowActive(false)
    }
    
    // MARK: - Bonus Time (+15м, +30м, +1ч, +2ч, +3ч)
    
    /// Выдаёт ребёнку бонусное дополнительное время сверх лимита (макс. 1440 мин = 24 ч)
    public func grantBonusTime(minutes: Int) {
        let clampedMinutes = min(max(minutes, 1), 1440)
        guard minutes > 0 else { return }
        
        // Снимаем текущую блокировку дневного лимита
        dailyLimitStore.clearAllSettings()
        
        let now = Date()
        let existingExpiration = AppGroupStorage.shared.getBonusTimeExpiration()
        let baseDate: Date
        if let existingExpiration, existingExpiration > now {
            baseDate = existingExpiration
        } else {
            baseDate = now
        }
        let addedSeconds = TimeInterval(clampedMinutes) * 60.0
        let maxExpiration = now.addingTimeInterval(1440 * 60.0)
        let expireDate = min(baseDate.addingTimeInterval(addedSeconds), maxExpiration)
        let totalRemainingSeconds = max(expireDate.timeIntervalSince(now), 1)
        
        bonusTimeRemainingMinutes = max(1, Int(ceil(totalRemainingSeconds / 60.0)))
        AppGroupStorage.shared.setBonusTimeExpiration(expireDate)
        
        print("🎁 [ManagedSettingsService] Выдано бонусное время: +\(clampedMinutes) минут (до \(expireDate))")
        
        scheduleBonusExpirationTask(until: expireDate)
        scheduleBonusExpirationMonitoringIfNeeded(from: now, until: expireDate)
    }
    
    /// Полное снятие лимита до конца сегодняшнего дня
    public func removeDailyLimitForToday() {
        bonusTimerTask?.cancel()
        bonusTimerTask = nil
        bonusTimeRemainingMinutes = 0
        scheduledBonusMonitorExpiration = nil
        if AppGroupStorage.shared.isAppGroupAvailable {
            DeviceActivityCenter().stopMonitoring([.bonusExpiration])
        }
        
        dailyLimitStore.clearAllSettings()
        isDailyLimitSuspendedToday = true
        AppGroupStorage.shared.setDailyLimitSuspendedToday(true)
        AppGroupStorage.shared.setBonusTimeExpiration(nil)
        print("🔓 [ManagedSettingsService] Дневной лимит полностью снят на сегодня!")
    }
    
    private func reapplyLimitAfterBonus() {
        bonusTimerTask?.cancel()
        bonusTimerTask = nil
        scheduledBonusMonitorExpiration = nil
        if AppGroupStorage.shared.isAppGroupAvailable {
            DeviceActivityCenter().stopMonitoring([.bonusExpiration])
        }
        
        let suspendedToday = AppGroupStorage.shared.isDailyLimitSuspendedToday()
        let reachedToday = AppGroupStorage.shared.isDailyLimitReachedToday()
        let reachedIDs = AppGroupStorage.shared.loadReachedLimitIDs()
        self.isDailyLimitSuspendedToday = suspendedToday
        self.isDailyLimitReachedToday = reachedToday || !reachedIDs.isEmpty
        
        // Возвращаем щит только если лимит реально был исчерпан сегодня и не снят на весь день
        if !suspendedToday && (reachedToday || !reachedIDs.isEmpty) {
            let limits = AppGroupStorage.shared.loadLimits()
            let reachedLimits = limits.filter { $0.isEnabled && reachedIDs.contains($0.id.uuidString) }
            
            if !reachedLimits.isEmpty {
                let merged = mergeSelections(reachedLimits.map { $0.selection })
                applyDailyLimitShield(selection: merged)
            }
        }
        
        bonusTimeRemainingMinutes = 0
        AppGroupStorage.shared.setBonusTimeExpiration(nil)
        print("⏰ [ManagedSettingsService] Бонусное время истекло.")
    }
    
    // MARK: - Skip Bedtime Tonight (Отключение сна на эту ночь)
    
    /// Переключает ночной режим на сегодняшнюю ночь
    public func toggleBedtimeForTonight() {
        setBedtimeSuspendedTonight(!isBedtimeSuspendedTonight)
    }
    
    public func setBedtimeSuspendedTonight(_ suspend: Bool) {
        isBedtimeSuspendedTonight = suspend
        AppGroupStorage.shared.setBedtimeSuspendedTonight(suspend)
        
        let now = Date()
        let schedules = loadAndDisableExpiredSchedules(at: now)
        
        if suspend {
            // Снимаем только ночные расписания; дневные активные расписания сохраняем
            let remainingActive = schedules.filter { schedule in
                schedule.isEnabled &&
                !schedule.isBedtime &&
                schedule.isCurrentlyActive(at: now)
            }
            AppGroupStorage.shared.saveActiveScheduleIDs(Set(remainingActive.map { $0.id.uuidString }))
            if remainingActive.isEmpty {
                scheduleStore.clearAllSettings()
            } else {
                let merged = mergeSelections(remainingActive.map { $0.selection })
                applySelection(merged, to: scheduleStore)
            }
            print("🌙 [ManagedSettingsService] Ночной режим ОТКЛЮЧЁН на эту ночь. Ребёнок может играть!")
        } else {
            // Восстанавливаем щит только если расписание активно прямо сейчас
            let activeNow = schedules.filter { schedule in
                schedule.isEnabled &&
                schedule.isCurrentlyActive(at: now)
            }
            AppGroupStorage.shared.saveActiveScheduleIDs(Set(activeNow.map { $0.id.uuidString }))
            if activeNow.isEmpty {
                scheduleStore.clearAllSettings()
            } else {
                let merged = mergeSelections(activeNow.map { $0.selection })
                applySelection(merged, to: scheduleStore)
            }
            print("🌙 [ManagedSettingsService] Ночной режим ВОССТАНОВЛЕН на эту ночь.")
        }
    }
    
    /// Сбрасывает статус достижения для конкретного лимита (например, при увеличении минут)
    public func clearReachedStatus(for limitID: UUID) {
        var reached = AppGroupStorage.shared.loadReachedLimitIDs()
        guard reached.remove(limitID.uuidString) != nil else { return }
        AppGroupStorage.shared.saveReachedLimitIDs(reached)
        if reached.isEmpty {
            AppGroupStorage.shared.setDailyLimitReachedToday(false)
            self.isDailyLimitReachedToday = false
        }
    }

    /// Синхронизирует dailyLimitStore после изменения, отключения или удаления лимита
    public func syncDailyLimitStoreAfterRuleChange() {
        let limits = AppGroupStorage.shared.loadLimits()
        let validEnabledIDs = Set(limits.filter { $0.isEnabled }.map { $0.id.uuidString })
        let filteredReached = AppGroupStorage.shared.loadReachedLimitIDs().intersection(validEnabledIDs)
        AppGroupStorage.shared.saveReachedLimitIDs(filteredReached)
        
        let suspendedToday = AppGroupStorage.shared.isDailyLimitSuspendedToday()
        self.isDailyLimitSuspendedToday = suspendedToday
        
        if filteredReached.isEmpty {
            AppGroupStorage.shared.setDailyLimitReachedToday(false)
            self.isDailyLimitReachedToday = false
            dailyLimitStore.clearAllSettings()
            return
        }
        
        self.isDailyLimitReachedToday = AppGroupStorage.shared.isDailyLimitReachedToday() || !filteredReached.isEmpty
        
        let bonusActive = AppGroupStorage.shared.getBonusTimeExpiration().map { $0 > Date() } ?? false
        guard !suspendedToday && !bonusActive else {
            dailyLimitStore.clearAllSettings()
            return
        }
        
        let reachedLimits = limits.filter { $0.isEnabled && filteredReached.contains($0.id.uuidString) }
        if reachedLimits.isEmpty {
            dailyLimitStore.clearAllSettings()
        } else {
            applyDailyLimitShield(selection: mergeSelections(reachedLimits.map { $0.selection }))
        }
    }
    
    /// Синхронизирует scheduleStore после изменения, отключения или удаления расписания
    public func syncScheduleStoreAfterRuleChange() {
        let now = Date()
        let schedules = loadAndDisableExpiredSchedules(at: now)
        let suspendBedtime = AppGroupStorage.shared.isBedtimeSuspendedTonight()
        self.isBedtimeSuspendedTonight = suspendBedtime
        let activeNow = schedules.filter { schedule in
            schedule.isEnabled &&
            schedule.isCurrentlyActive(at: now) &&
            !(schedule.isBedtime && suspendBedtime)
        }
        AppGroupStorage.shared.saveActiveScheduleIDs(Set(activeNow.map { $0.id.uuidString }))
        
        if activeNow.isEmpty {
            scheduleStore.clearAllSettings()
        } else {
            applySelection(mergeSelections(activeNow.map { $0.selection }), to: scheduleStore)
        }
    }

    private func loadAndDisableExpiredSchedules(at now: Date = Date()) -> [BlockSchedule] {
        var schedules = AppGroupStorage.shared.loadSchedules()
        var expiredSchedules: [BlockSchedule] = []

        for index in schedules.indices where schedules[index].isEnabled && schedules[index].isExpiredOneTime(at: now) {
            schedules[index].oneTimeEndDate = schedules[index].effectiveOneTimeEndDate ?? now
            schedules[index].isEnabled = false
            expiredSchedules.append(schedules[index])
        }

        if !expiredSchedules.isEmpty {
            AppGroupStorage.shared.saveSchedules(schedules)
            if AppGroupStorage.shared.isAppGroupAvailable {
                DeviceActivityCenter().stopMonitoring(expiredSchedules.map { $0.activityName })
            }
        }
        return schedules
    }
    
    // MARK: - Study Focus Mode
    
    public func setStudyFocusEnabled(_ enabled: Bool, selection: FamilyActivitySelection) {
        isStudyFocusActive = enabled
        if enabled && hasAnySelection(selection) {
            applySelection(selection, to: studyFocusStore)
        } else {
            studyFocusStore.clearAllSettings()
        }
    }
    
    // MARK: - Daily Limits & Schedules
    
    public func applyDailyLimitShield(selection: FamilyActivitySelection) {
        guard !isDailyLimitSuspendedToday else { return }
        guard hasAnySelection(selection) else {
            dailyLimitStore.clearAllSettings()
            return
        }
        applySelection(selection, to: dailyLimitStore)
    }
    
    public func removeDailyLimitShield() {
        dailyLimitStore.clearAllSettings()
    }
    
    public func applyScheduleShield(selection: FamilyActivitySelection) {
        guard !isBedtimeSuspendedTonight else {
            print("🌙 [ManagedSettingsService] Расписание пропущено: активен режим разрешения на сегодня")
            return
        }
        guard hasAnySelection(selection) else {
            scheduleStore.clearAllSettings()
            return
        }
        applySelection(selection, to: scheduleStore)
    }
    
    public func removeScheduleShield() {
        scheduleStore.clearAllSettings()
    }
    
    // MARK: - Child Protection
    
    public func enableChildProtection() {
        guard AppGroupStorage.shared.isAppGroupAvailable,
              FamilyControlsService.shared.isAuthorized else { return }
        protectionStore.application.denyAppRemoval = true
        protectionStore.application.denyAppInstallation = true
        protectionStore.dateAndTime.requireAutomaticDateAndTime = true
        protectionStore.passcode.lockPasscode = true
        protectionStore.account.lockAccounts = true
        
        isChildProtectionActive = true
        AppGroupStorage.shared.setChildProtectionEnabled(true)
    }
    
    public func disableChildProtection() {
        protectionStore.clearAllSettings()
        isChildProtectionActive = false
        AppGroupStorage.shared.setChildProtectionEnabled(false)
    }
    
    public func removeAllRestrictions() {
        bonusTimerTask?.cancel()
        bonusTimerTask = nil
        scheduledBonusMonitorExpiration = nil
        if AppGroupStorage.shared.isAppGroupAvailable {
            DeviceActivityCenter().stopMonitoring([.bonusExpiration])
        }
        
        dailyLimitStore.clearAllSettings()
        scheduleStore.clearAllSettings()
        blockNowStore.clearAllSettings()
        protectionStore.clearAllSettings()
        studyFocusStore.clearAllSettings()
        
        isBlockNowActive = false
        isChildProtectionActive = false
        isDailyLimitSuspendedToday = false
        isDailyLimitReachedToday = false
        isBedtimeSuspendedTonight = false
        isStudyFocusActive = false
        bonusTimeRemainingMinutes = 0
        
        AppGroupStorage.shared.setBlockNowActive(false)
        AppGroupStorage.shared.setChildProtectionEnabled(false)
        AppGroupStorage.shared.setDailyLimitSuspendedToday(false)
        AppGroupStorage.shared.setDailyLimitReachedToday(false)
        AppGroupStorage.shared.setBedtimeSuspendedTonight(false)
        AppGroupStorage.shared.setBonusTimeExpiration(nil)
        AppGroupStorage.shared.saveActiveScheduleIDs([])
        AppGroupStorage.shared.saveReachedLimitIDs([])
        
        var updatedSettings = AppGroupStorage.shared.loadParentalSettings()
        if updatedSettings.isStudyFocusEnabled {
            updatedSettings.isStudyFocusEnabled = false
            AppGroupStorage.shared.saveParentalSettings(updatedSettings)
        }
        ParentalSettingsService.shared.refreshFromStorage()
    }
    
    // MARK: - Helpers
    
    private func hasAnySelection(_ selection: FamilyActivitySelection) -> Bool {
        !selection.applicationTokens.isEmpty ||
        !selection.categoryTokens.isEmpty ||
        !selection.webDomainTokens.isEmpty
    }
    
    private func applySelection(_ selection: FamilyActivitySelection, to store: ManagedSettingsStore) {
        store.shield.applications = selection.applicationTokens.isEmpty ? nil : selection.applicationTokens
        store.shield.applicationCategories = selection.categoryTokens.isEmpty ? nil : .specific(selection.categoryTokens)
        store.shield.webDomains = selection.webDomainTokens.isEmpty ? nil : selection.webDomainTokens
    }
    
    private func mergeSelections(_ selections: [FamilyActivitySelection]) -> FamilyActivitySelection {
        var combined = FamilyActivitySelection()
        for item in selections {
            combined.applicationTokens.formUnion(item.applicationTokens)
            combined.categoryTokens.formUnion(item.categoryTokens)
            combined.webDomainTokens.formUnion(item.webDomainTokens)
        }
        return combined
    }
}
