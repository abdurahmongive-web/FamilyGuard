import Foundation
import FamilyControls
import DeviceActivity

struct RemoteRules: Codable {
    var limits: [AppLimit] = []
    var schedules: [BlockSchedule] = []
    var block: FamilyActivitySelection?
    var bonusUntil: Date?

    func validate() throws {
        let ids = limits.map(\.id) + schedules.map(\.id)
        guard ids.count <= 19, Set(ids).count == ids.count,
              limits.allSatisfy({ $0.hasSelection && (1...1440).contains($0.minutesPerDay) }),
              schedules.allSatisfy({ s in
                  (0...23).contains(s.startHour) && (0...23).contains(s.endHour) &&
                  (0...59).contains(s.startMinute) && (0...59).contains(s.endMinute) &&
                  (0...1440).contains(s.warningMinutesBefore) && s.hasSelection && s.isValidInterval &&
                  s.hasValidDeadline
              }), (bonusUntil?.timeIntervalSinceNow ?? 0) <= 86400 else { throw LinkFailure.invalidRules }
        if let block, block.applicationTokens.isEmpty && block.categoryTokens.isEmpty && block.webDomainTokens.isEmpty {
            throw LinkFailure.invalidRules
        }
    }

    // The child owns all Screen Time writes. Keep existing, unchanged monitors
    // running across updates so an unrelated edit doesn't restart a daily limit.
    @MainActor
    func install(interrupted: Bool = false) throws {
        try validate()
        let storage = AppGroupStorage.shared
        guard storage.loadUserRole() == UserRole.child.rawValue, storage.isAppGroupAvailable,
              AuthorizationCenter.shared.authorizationStatus == .approved,
              FamilyControlsService.shared.isAuthorized else { throw LinkFailure.authorization }
        let monitor = DeviceActivityService.shared
        let settings = ManagedSettingsService.shared
        let previous = storage.restrictionPolicy.backupRules()
        let storedLimits = storage.checkedLimits()
        let storedSchedules = storage.checkedSchedules()
        let incomplete = storedLimits == nil || storedSchedules == nil
        let oldLimits = storedLimits ?? []
        let oldSchedules = storedSchedules ?? []
        let now = Date()
        let activeSchedules = schedules.filter { !$0.isExpiredOneTime(at: now) }
        let oldBonus = storage.getBonusTimeExpiration()
        let activeBonus = BonusWindow.activeDeadline(bonusUntil, now: now)
        monitor.refreshActiveMonitorings()
        let active = Set(monitor.activeMonitorings)
        let changedLimits = limits.filter { rule in
            if interrupted { return true }
            if rule.isEnabled && !active.contains("com.familyguard.limit.\(rule.id.uuidString)") { return true }
            return !oldLimits.contains { $0.id == rule.id && $0.minutesPerDay == rule.minutesPerDay &&
                $0.selection == rule.selection && $0.isEnabled == rule.isEnabled }
        }
        let changedSchedules = activeSchedules.filter { rule in
            if interrupted { return true }
            if rule.isEnabled && !active.contains(rule.activityName.rawValue) { return true }
            return !oldSchedules.contains { $0.id == rule.id && $0.startHour == rule.startHour &&
                $0.startMinute == rule.startMinute && $0.endHour == rule.endHour &&
                $0.endMinute == rule.endMinute && $0.selection == rule.selection &&
                $0.isEnabled == rule.isEnabled && $0.repeats == rule.repeats &&
                $0.warningMinutesBefore == rule.warningMinutesBefore &&
                $0.oneTimeStartDate == rule.oneTimeStartDate && $0.oneTimeEndDate == rule.oneTimeEndDate }
        }
        var requested = RestrictionPolicy.ruleMonitors(limits: limits, schedules: activeSchedules, at: now)
        if activeBonus != nil { requested.insert(DeviceActivityName.bonusExpiration.rawValue) }
        let retire = RestrictionPolicy.retireBeforeInstalling(active: active, requested: requested)
        // Never retire unknown timers to free slots we cannot restore on failure.
        guard !incomplete || retire.isEmpty else { throw LinkFailure.storage }
        storage.saveLimits(limits)
        storage.saveSchedules(activeSchedules)
        do {
            guard storage.checkedLimits(required: true) == limits, storage.checkedSchedules(required: true) == activeSchedules else {
                throw LinkFailure.storage
            }
            if !retire.isEmpty {
                DeviceActivityCenter().stopMonitoring(retire.map { DeviceActivityName($0) })
            }
            for rule in changedLimits where rule.isEnabled {
                guard monitor.startDailyLimitMonitoring(for: rule) else { throw LinkFailure.monitoring }
            }
            for rule in changedSchedules where rule.isEnabled {
                guard monitor.startScheduleMonitoring(for: rule) else { throw LinkFailure.monitoring }
            }
            if let expiration = activeBonus, interrupted || oldBonus != expiration || !active.contains(DeviceActivityName.bonusExpiration.rawValue) {
                try settings.scheduleBonusExpiration(until: expiration)
            }
        } catch {
            previous.restore()
            // Free newly allocated slots before restoring the previous set.
            for rule in changedLimits where !active.contains("com.familyguard.limit.\(rule.id.uuidString)") {
                monitor.stopDailyLimitMonitoring(for: rule)
            }
            for rule in changedSchedules where !active.contains(rule.activityName.rawValue) {
                monitor.stopScheduleMonitoring(for: rule)
            }
            for old in oldLimits where old.isEnabled && (retire.contains("com.familyguard.limit.\(old.id.uuidString)") ||
                changedLimits.contains(where: { $0.id == old.id })) {
                monitor.startDailyLimitMonitoring(for: old)
            }
            for old in oldSchedules where old.isEnabled && (retire.contains(old.activityName.rawValue) ||
                changedSchedules.contains(where: { $0.id == old.id })) {
                monitor.startScheduleMonitoring(for: old)
            }
            settings.refreshFromStorage()
            throw error
        }
        for old in oldLimits where !limits.contains(where: { $0.id == old.id && $0.isEnabled }) {
            monitor.stopDailyLimitMonitoring(for: old)
        }
        for old in oldSchedules where !activeSchedules.contains(where: { $0.id == old.id && $0.isEnabled }) {
            monitor.stopScheduleMonitoring(for: old)
        }
        if interrupted || incomplete {
            // Storage may already contain the new list while removed timers
            // still exist in iOS. Only remove obsolete FamilyGuard rule timers.
            let center = DeviceActivityCenter()
            let obsolete = center.activities.filter {
                ($0.rawValue.hasPrefix("com.familyguard.limit.") || $0.rawValue.hasPrefix("com.familyguard.custom.")) &&
                !requested.contains($0.rawValue)
            }
            if !obsolete.isEmpty { center.stopMonitoring(obsolete) }
        }
        for rule in changedLimits where oldLimits.contains(where: { $0.id == rule.id && $0.minutesPerDay < rule.minutesPerDay }) {
            settings.clearReachedStatus(for: rule.id)
        }
        // Local day/night exceptions must not silently override a guardian's policy.
        storage.setDailyLimitSuspendedToday(false)
        storage.setBedtimeSuspendedTonight(false)
        storage.setBonusTimeExpiration(activeBonus)
        if let block {
            guard settings.blockNow(selection: block) else { throw LinkFailure.authorization }
        } else { settings.unblock() }
        guard !storage.isDailyLimitSuspendedToday(), !storage.isBedtimeSuspendedTonight(),
              storage.isBlockNowActive() == (block != nil),
              storage.getBonusTimeExpiration() == activeBonus else { throw LinkFailure.storage }
        settings.protectRuleClock(limits.contains(where: \.isEnabled) || activeSchedules.contains(where: \.isEnabled))
        settings.refreshFromStorage()
    }
}
