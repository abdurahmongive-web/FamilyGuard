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
                  (s.repeats || !s.isEnabled || s.oneTimeEndDate != nil)
              }), (bonusUntil?.timeIntervalSinceNow ?? 0) <= 86400 else { throw LinkFailure.invalidRules }
        if let block, block.applicationTokens.isEmpty && block.categoryTokens.isEmpty && block.webDomainTokens.isEmpty {
            throw LinkFailure.invalidRules
        }
    }

    // The child owns all Screen Time writes. Keep existing, unchanged monitors
    // running across updates so an unrelated edit doesn't restart a daily limit.
    @MainActor
    func install() throws {
        try validate()
        let storage = AppGroupStorage.shared
        guard storage.loadUserRole() == UserRole.child.rawValue, storage.isAppGroupAvailable,
              AuthorizationCenter.shared.authorizationStatus == .approved,
              FamilyControlsService.shared.isAuthorized else { throw LinkFailure.authorization }
        let monitor = DeviceActivityService.shared
        let settings = ManagedSettingsService.shared
        let oldLimits = storage.loadLimits()
        let oldSchedules = storage.loadSchedules()
        let activeSchedules = schedules.filter { !$0.isExpiredOneTime() }
        let oldBonus = storage.getBonusTimeExpiration()
        let activeBonus = bonusUntil.flatMap { $0 > Date() ? $0 : nil }
        monitor.refreshActiveMonitorings()
        let active = Set(monitor.activeMonitorings)
        let changedLimits = limits.filter { rule in
            if rule.isEnabled && !active.contains("com.familyguard.limit.\(rule.id.uuidString)") { return true }
            return !oldLimits.contains { $0.id == rule.id && $0.minutesPerDay == rule.minutesPerDay &&
                $0.selection == rule.selection && $0.isEnabled == rule.isEnabled }
        }
        let changedSchedules = activeSchedules.filter { rule in
            if rule.isEnabled && !active.contains(rule.activityName.rawValue) { return true }
            return !oldSchedules.contains { $0.id == rule.id && $0.startHour == rule.startHour &&
                $0.startMinute == rule.startMinute && $0.endHour == rule.endHour &&
                $0.endMinute == rule.endMinute && $0.selection == rule.selection &&
                $0.isEnabled == rule.isEnabled && $0.repeats == rule.repeats &&
                $0.warningMinutesBefore == rule.warningMinutesBefore && $0.oneTimeEndDate == rule.oneTimeEndDate }
        }
        storage.saveLimits(limits)
        storage.saveSchedules(activeSchedules)
        do {
            guard storage.loadLimits().map(\.id) == limits.map(\.id),
                  storage.loadSchedules().map(\.id) == activeSchedules.map(\.id) else { throw LinkFailure.storage }
            for rule in changedLimits where rule.isEnabled {
                guard monitor.startDailyLimitMonitoring(for: rule) else { throw LinkFailure.monitoring }
            }
            for rule in changedSchedules where rule.isEnabled {
                guard monitor.startScheduleMonitoring(for: rule) else { throw LinkFailure.monitoring }
            }
            if let expiration = activeBonus, oldBonus != expiration || !active.contains(DeviceActivityName.bonusExpiration.rawValue) {
                try settings.scheduleBonusExpiration(until: expiration)
            }
        } catch {
            storage.saveLimits(oldLimits)
            storage.saveSchedules(oldSchedules)
            for rule in changedLimits {
                if let old = oldLimits.first(where: { $0.id == rule.id && $0.isEnabled }) {
                    monitor.startDailyLimitMonitoring(for: old)
                } else { monitor.stopDailyLimitMonitoring(for: rule) }
            }
            for rule in changedSchedules {
                if let old = oldSchedules.first(where: { $0.id == rule.id && $0.isEnabled }) {
                    monitor.startScheduleMonitoring(for: old)
                } else { monitor.stopScheduleMonitoring(for: rule) }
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
        for rule in changedLimits where oldLimits.contains(where: { $0.id == rule.id && $0.minutesPerDay < rule.minutesPerDay }) {
            settings.clearReachedStatus(for: rule.id)
        }
        storage.setBonusTimeExpiration(activeBonus)
        if let block {
            guard settings.blockNow(selection: block) else { throw LinkFailure.authorization }
        } else { settings.unblock() }
        settings.refreshFromStorage()
    }
}
