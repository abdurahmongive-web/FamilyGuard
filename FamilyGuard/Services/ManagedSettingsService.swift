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
    private let linkedClock = ManagedSettingsStore(named: .init("com.familyguard.store.linkedClock"))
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
    
    private init() {
        refreshFromStorage()
    }
    
    // MARK: - Foreground / Storage Sync
    
    private var remoteRulesExpected: Bool {
        FamilyLink.shared.archive.entry(for: nil)?.installed != nil
    }

    // Local fallback defaults cannot describe the shields shared with extensions.
    private var canRefreshRestrictions: Bool {
        AppGroupStorage.shared.isAppGroupAvailable && !FamilyLink.shared.blocked &&
        !RecoveryBarrier.paused && FamilyLink.shared.archive.recovery == nil
    }

    public func refreshFromStorage() {
        guard !RecoveryBarrier.paused, FamilyLink.shared.archive.recovery == nil else { return }
        self.isBlockNowActive = AppGroupStorage.shared.isBlockNowActive()
        self.isChildProtectionActive = AppGroupStorage.shared.isChildProtectionEnabled()
        self.isBedtimeSuspendedTonight = AppGroupStorage.shared.isBedtimeSuspendedTonight()
        self.isDailyLimitSuspendedToday = AppGroupStorage.shared.isDailyLimitSuspendedToday()
        self.isDailyLimitReachedToday = AppGroupStorage.shared.isDailyLimitReachedToday() || !AppGroupStorage.shared.loadReachedLimitIDs().isEmpty
        self.isStudyFocusActive = AppGroupStorage.shared.loadParentalSettings().isStudyFocusEnabled
        
        guard canRefreshRestrictions else { return }
        syncBonusTimeState()
        syncDailyLimitStoreAfterRuleChange()
        syncScheduleStoreAfterRuleChange()
    }
    
    private func syncBonusTimeState() {
        guard let expiration = AppGroupStorage.shared.getBonusTimeExpiration() else {
            bonusTimerTask?.cancel()
            bonusTimerTask = nil
            bonusTimeRemainingMinutes = 0
            if AppGroupStorage.shared.isAppGroupAvailable {
                let center = DeviceActivityCenter()
                if center.activities.contains(.bonusExpiration) {
                    center.stopMonitoring([.bonusExpiration])
                }
            }
            return
        }
        
        let remainingSeconds = expiration.timeIntervalSinceNow
        guard let remainingMins = Int(exactly: ceil(remainingSeconds / 60.0)) else {
            bonusTimerTask?.cancel()
            bonusTimerTask = nil
            bonusTimeRemainingMinutes = 0
            AppGroupStorage.shared.setBonusTimeExpiration(nil)
            return
        }
        if remainingSeconds <= 0 {
            reapplyLimitAfterBonus(expected: expiration)
        } else {
            bonusTimeRemainingMinutes = max(1, remainingMins)
            scheduleBonusExpirationTask(until: expiration)
            if !DeviceActivityCenter().activities.contains(.bonusExpiration) {
                do { try scheduleBonusExpiration(until: expiration) }
                catch { reapplyLimitAfterBonus(expected: expiration) }
            }
        }
    }
    
    private func scheduleBonusExpirationTask(until expireDate: Date) {
        bonusTimerTask?.cancel()
        bonusTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let remaining = expireDate.timeIntervalSinceNow
                if remaining <= 0 {
                    self.reapplyLimitAfterBonus(expected: expireDate)
                    return
                }
                guard let minutes = Int(exactly: ceil(remaining / 60.0)) else { return }
                self.bonusTimeRemainingMinutes = max(1, minutes)
                let step = min(remaining, 15.0)
                try? await Task.sleep(nanoseconds: UInt64(max(step, 0.5) * 1_000_000_000))
            }
        }
    }

    // Do not lift a limit unless iOS accepted a background expiration monitor.
    func scheduleBonusExpiration(until end: Date) throws {
        guard AppGroupStorage.shared.isAppGroupAvailable,
              AuthorizationCenter.shared.authorizationStatus == .approved else { throw LinkFailure.authorization }
        let calendar = Calendar.current
        let start = BonusWindow.monitorStart(for: end, now: Date())
        let fields: Set<Calendar.Component> = [.timeZone, .year, .month, .day, .hour, .minute, .second]
        let schedule = DeviceActivitySchedule(intervalStart: calendar.dateComponents(fields, from: start),
                                              intervalEnd: calendar.dateComponents(fields, from: BonusWindow.monitorEnd(for: end)),
                                              repeats: false)
        try DeviceActivityCenter().startMonitoring(.bonusExpiration, during: schedule)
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
        
        guard AppGroupStorage.shared.saveBlockSelection(selection) else { return false }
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

    // The ordinary picker and the manual block can have different selections.
    func restoreManualBlockIfNeeded() {
        let storage = AppGroupStorage.shared
        guard storage.isAppGroupAvailable, storage.isBlockNowActive(),
              AuthorizationCenter.shared.authorizationStatus == .approved,
              let selection = storage.loadBlockSelection(), hasAnySelection(selection) else { return }
        applySelection(selection, to: blockNowStore)
    }
    
    // MARK: - Bonus Time (+15м, +30м, +1ч, +2ч, +3ч)
    
    /// Выдаёт ребёнку бонусное дополнительное время сверх лимита (макс. 1440 мин = 24 ч)
    @discardableResult
    public func grantBonusTime(minutes: Int) -> Bool {
        let storage = AppGroupStorage.shared
        let now = Date()
        guard let end = BonusWindow.extending(storage.getBonusTimeExpiration(), minutes: minutes, now: now)
        else { return false }
        return grantBonus(until: end)
    }

    func grantBonus(until end: Date) -> Bool {
        let storage = AppGroupStorage.shared
        let now = Date()
        guard end > now, end.timeIntervalSince(now) <= 86400,
              end >= (storage.getBonusTimeExpiration() ?? now) else { return false }
        do { try scheduleBonusExpiration(until: end) }
        catch { return false }

        storage.setBonusTimeExpiration(end)
        guard storage.getBonusTimeExpiration() == end else { return false }
        bonusTimeRemainingMinutes = max(1, Int(ceil(end.timeIntervalSince(now) / 60)))
        scheduleBonusExpirationTask(until: end)
        dailyLimitStore.clearAllSettings()
        return true
    }
    
    /// Полное снятие лимита до конца сегодняшнего дня
    public func removeDailyLimitForToday() {
        bonusTimerTask?.cancel()
        bonusTimerTask = nil
        bonusTimeRemainingMinutes = 0
        if AppGroupStorage.shared.isAppGroupAvailable {
            DeviceActivityCenter().stopMonitoring([.bonusExpiration])
        }
        
        dailyLimitStore.clearAllSettings()
        isDailyLimitSuspendedToday = true
        AppGroupStorage.shared.setDailyLimitSuspendedToday(true)
        AppGroupStorage.shared.setBonusTimeExpiration(nil)
        print("🔓 [ManagedSettingsService] Дневной лимит полностью снят на сегодня!")
    }
    
    private func reapplyLimitAfterBonus(expected: Date) {
        let storage = AppGroupStorage.shared
        guard storage.getBonusTimeExpiration() == expected else {
            syncBonusTimeState()
            syncDailyLimitStoreAfterRuleChange()
            return
        }
        bonusTimerTask?.cancel()
        bonusTimerTask = nil
        if storage.isAppGroupAvailable {
            DeviceActivityCenter().stopMonitoring([.bonusExpiration])
        }
        storage.setBonusTimeExpiration(nil)
        bonusTimeRemainingMinutes = 0
        syncDailyLimitStoreAfterRuleChange()
    }

    // MARK: - Skip Bedtime Tonight (Отключение сна на эту ночь)
    
    /// Переключает ночной режим на сегодняшнюю ночь
    public func toggleBedtimeForTonight() {
        setBedtimeSuspendedTonight(!isBedtimeSuspendedTonight)
    }
    
    public func setBedtimeSuspendedTonight(_ suspend: Bool) {
        AppGroupStorage.shared.setBedtimeSuspendedTonight(suspend)
        syncScheduleStoreAfterRuleChange()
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
        guard canRefreshRestrictions else { return }
        let storage = AppGroupStorage.shared
        let policy = storage.restrictionPolicy
        guard let limits = storage.checkedLimits(required: remoteRulesExpected) else { return }
        let enforced = policy.dailyRules(limits, prune: true)
        isDailyLimitSuspendedToday = policy.dailySuspended
        isDailyLimitReachedToday = !policy.reached.isEmpty
        if enforced.isEmpty {
            dailyLimitStore.clearAllSettings()
        } else {
            applyDailyLimitShield(selection: mergeSelections(enforced.map(\.selection)))
        }
    }

    public func syncScheduleStoreAfterRuleChange() {
        guard canRefreshRestrictions else { return }
        let policy = AppGroupStorage.shared.restrictionPolicy
        guard let saved = AppGroupStorage.shared.checkedSchedules(required: remoteRulesExpected) else { return }
        let schedules = loadAndDisableExpiredSchedules(saved, at: policy.now)
        isBedtimeSuspendedTonight = policy.bedtimeSuspended
        let activeNow = policy.activeSchedules(schedules)
        AppGroupStorage.shared.saveActiveScheduleIDs(Set(activeNow.map { $0.id.uuidString }))
        
        if activeNow.isEmpty {
            scheduleStore.clearAllSettings()
        } else {
            applySelection(mergeSelections(activeNow.map { $0.selection }), to: scheduleStore)
        }
    }

    private func loadAndDisableExpiredSchedules(_ saved: [BlockSchedule], at now: Date) -> [BlockSchedule] {
        var schedules = saved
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
    
    // This policy belongs only to the child's remote rules. Do not change the
    // guardian's local protection settings or lock unrelated device features.
    func protectRuleClock(_ enabled: Bool) {
        linkedClock.dateAndTime.requireAutomaticDateAndTime = enabled ? true : nil
    }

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
        if AppGroupStorage.shared.isAppGroupAvailable {
            DeviceActivityCenter().stopMonitoring([.bonusExpiration])
        }
        
        dailyLimitStore.clearAllSettings()
        scheduleStore.clearAllSettings()
        blockNowStore.clearAllSettings()
        protectionStore.clearAllSettings()
        protectRuleClock(false)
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
