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
    @Published public var bonusTimeRemainingMinutes: Int = 0
    @Published public var isStudyFocusActive: Bool = false
    
    private var bonusTimerTask: Task<Void, Never>?
    
    private init() {
        refreshFromStorage()
    }
    
    // MARK: - Foreground / Storage Sync
    
    public func refreshFromStorage() {
        self.isBlockNowActive = AppGroupStorage.shared.isBlockNowActive()
        self.isChildProtectionActive = AppGroupStorage.shared.isChildProtectionEnabled()
        self.isBedtimeSuspendedTonight = AppGroupStorage.shared.isBedtimeSuspendedTonight()
        self.isDailyLimitSuspendedToday = AppGroupStorage.shared.isDailyLimitSuspendedToday()
        self.isStudyFocusActive = AppGroupStorage.shared.loadParentalSettings().isStudyFocusEnabled
        
        syncBonusTimeState()
    }
    
    private func syncBonusTimeState() {
        guard let expiration = AppGroupStorage.shared.getBonusTimeExpiration() else {
            bonusTimerTask?.cancel()
            bonusTimerTask = nil
            bonusTimeRemainingMinutes = 0
            return
        }
        
        let remainingSeconds = expiration.timeIntervalSinceNow
        if remainingSeconds <= 0 {
            reapplyLimitAfterBonus()
        } else {
            let remainingMins = max(1, Int(ceil(remainingSeconds / 60.0)))
            bonusTimeRemainingMinutes = remainingMins
            scheduleBonusExpirationTask(afterSeconds: remainingSeconds)
        }
    }
    
    private func scheduleBonusExpirationTask(afterSeconds seconds: TimeInterval) {
        bonusTimerTask?.cancel()
        let clampedSeconds = min(max(seconds, 1), 86_400)
        let nanoseconds = UInt64(clampedSeconds * 1_000_000_000)
        
        bonusTimerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }
            self?.reapplyLimitAfterBonus()
        }
    }
    
    // MARK: - Block Now (Мгновенная блокировка)
    
    @discardableResult
    public func blockNow(selection: FamilyActivitySelection) -> Bool {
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
        
        // Фиксируем, был ли дневной лимит уже достигнут/заблокирован до выдачи бонуса
        let hasActiveDailyShield =
            dailyLimitStore.shield.applications != nil ||
            dailyLimitStore.shield.applicationCategories != nil ||
            dailyLimitStore.shield.webDomains != nil
        let shouldReapply = hasActiveDailyShield || AppGroupStorage.shared.isDailyLimitReachedToday()
        AppGroupStorage.shared.setBonusShouldReapplyDailyLimit(shouldReapply)
        
        // Снимаем текущую блокировку дневного лимита
        dailyLimitStore.clearAllSettings()
        bonusTimeRemainingMinutes = clampedMinutes
        
        let durationSeconds = TimeInterval(clampedMinutes) * 60.0
        let expireDate = Date().addingTimeInterval(durationSeconds)
        AppGroupStorage.shared.setBonusTimeExpiration(expireDate)
        
        print("🎁 [ManagedSettingsService] Выдано бонусное время: +\(clampedMinutes) минут (до \(expireDate))")
        
        scheduleBonusExpirationTask(afterSeconds: durationSeconds)
    }
    
    /// Полное снятие лимита до конца сегодняшнего дня
    public func removeDailyLimitForToday() {
        bonusTimerTask?.cancel()
        bonusTimerTask = nil
        bonusTimeRemainingMinutes = 0
        
        dailyLimitStore.clearAllSettings()
        isDailyLimitSuspendedToday = true
        AppGroupStorage.shared.setDailyLimitSuspendedToday(true)
        AppGroupStorage.shared.setBonusTimeExpiration(nil)
        AppGroupStorage.shared.setBonusShouldReapplyDailyLimit(false)
        print("🔓 [ManagedSettingsService] Дневной лимит полностью снят на сегодня!")
    }
    
    private func reapplyLimitAfterBonus() {
        bonusTimerTask?.cancel()
        bonusTimerTask = nil
        
        let shouldReapply = AppGroupStorage.shared.shouldReapplyDailyLimitAfterBonus()
        let suspendedToday = AppGroupStorage.shared.isDailyLimitSuspendedToday()
        let reachedToday = AppGroupStorage.shared.isDailyLimitReachedToday()
        self.isDailyLimitSuspendedToday = suspendedToday
        
        // Возвращаем щит только если лимит реально был исчерпан сегодня и не снят на весь день
        if !suspendedToday && shouldReapply && reachedToday {
            let limits = AppGroupStorage.shared.loadLimits()
            let reachedIDs = AppGroupStorage.shared.loadReachedLimitIDs()
            let reachedLimits = limits.filter { $0.isEnabled && reachedIDs.contains($0.id.uuidString) }
            
            if !reachedLimits.isEmpty {
                let merged = mergeSelections(reachedLimits.map { $0.selection })
                applyDailyLimitShield(selection: merged)
            } else if limits.isEmpty,
                      let selection = AppGroupStorage.shared.loadSelection(),
                      hasAnySelection(selection) {
                applyDailyLimitShield(selection: selection)
            }
        }
        
        bonusTimeRemainingMinutes = 0
        AppGroupStorage.shared.setBonusTimeExpiration(nil)
        AppGroupStorage.shared.setBonusShouldReapplyDailyLimit(false)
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
        
        let schedules = AppGroupStorage.shared.loadSchedules()
        
        if suspend {
            // Снимаем только ночные расписания; дневные активные расписания сохраняем
            let remainingActive = schedules.filter { schedule in
                schedule.isEnabled &&
                !schedule.isBedtime &&
                schedule.isCurrentlyActive()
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
                schedule.isCurrentlyActive()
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
    
    /// Синхронизирует dailyLimitStore после изменения, отключения или удаления лимита
    public func syncDailyLimitStoreAfterRuleChange() {
        let limits = AppGroupStorage.shared.loadLimits()
        let validEnabledIDs = Set(limits.filter { $0.isEnabled }.map { $0.id.uuidString })
        let filteredReached = AppGroupStorage.shared.loadReachedLimitIDs().intersection(validEnabledIDs)
        AppGroupStorage.shared.saveReachedLimitIDs(filteredReached)
        
        if filteredReached.isEmpty {
            AppGroupStorage.shared.setDailyLimitReachedToday(false)
            dailyLimitStore.clearAllSettings()
            return
        }
        
        let suspendedToday = AppGroupStorage.shared.isDailyLimitSuspendedToday()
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
        let schedules = AppGroupStorage.shared.loadSchedules()
        let suspendBedtime = AppGroupStorage.shared.isBedtimeSuspendedTonight()
        let activeNow = schedules.filter { schedule in
            schedule.isEnabled &&
            schedule.isCurrentlyActive() &&
            !(schedule.isBedtime && suspendBedtime)
        }
        AppGroupStorage.shared.saveActiveScheduleIDs(Set(activeNow.map { $0.id.uuidString }))
        
        if activeNow.isEmpty {
            scheduleStore.clearAllSettings()
        } else {
            applySelection(mergeSelections(activeNow.map { $0.selection }), to: scheduleStore)
        }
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
        
        dailyLimitStore.clearAllSettings()
        scheduleStore.clearAllSettings()
        blockNowStore.clearAllSettings()
        protectionStore.clearAllSettings()
        studyFocusStore.clearAllSettings()
        
        isBlockNowActive = false
        isChildProtectionActive = false
        isDailyLimitSuspendedToday = false
        isBedtimeSuspendedTonight = false
        isStudyFocusActive = false
        bonusTimeRemainingMinutes = 0
        
        AppGroupStorage.shared.setBlockNowActive(false)
        AppGroupStorage.shared.setChildProtectionEnabled(false)
        AppGroupStorage.shared.setDailyLimitSuspendedToday(false)
        AppGroupStorage.shared.setDailyLimitReachedToday(false)
        AppGroupStorage.shared.setBedtimeSuspendedTonight(false)
        AppGroupStorage.shared.setBonusTimeExpiration(nil)
        AppGroupStorage.shared.setBonusShouldReapplyDailyLimit(false)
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
