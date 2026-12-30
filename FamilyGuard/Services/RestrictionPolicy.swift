import Foundation
import DeviceActivity

// Shared by the application and DeviceActivityMonitor. A callback only asks
// for a fresh evaluation. Its order is not evidence that a rule is active.
struct RestrictionPolicy {
    static let monitorCapacity = 20

    static func ruleMonitors(limits: [AppLimit], schedules: [BlockSchedule], at now: Date) -> Set<String> {
        var names = Set(limits.filter(\.isEnabled).map { "com.familyguard.limit.\($0.id.uuidString)" })
        for schedule in schedules where schedule.isEnabled && !schedule.isExpiredOneTime(at: now) {
            names.insert(schedule.activityName.rawValue)
        }
        return names
    }

    // Reserve room for a replacement without stopping unrelated monitors.
    static func retireBeforeInstalling(active: Set<String>, requested: Set<String>) -> Set<String> {
        let shortage = active.union(requested).count - monitorCapacity
        guard shortage > 0 else { return [] }
        let old = active.subtracting(requested).filter {
            $0.hasPrefix("com.familyguard.limit.") || $0.hasPrefix("com.familyguard.custom.")
        }
        return Set(old.sorted().prefix(shortage))
    }

    // Missing data on a new device is distinct from a malformed saved rule list.
    static func readRules<T: Decodable & Identifiable>(_ key: String, from defaults: UserDefaults,
                                                       as type: [T].Type, required: Bool) -> [T]? {
        guard let value = defaults.object(forKey: key) else { return required ? nil : [] }
        guard let data = value as? Data, let rules = try? PropertyListDecoder().decode(type, from: data),
              Set(rules.map(\.id)).count == rules.count else { return nil }
        // Don't turn a malformed configuration into an empty rule set.
        // Both the app and the monitor must leave the existing shield intact.
        if let schedules = rules as? [BlockSchedule] {
            guard schedules.allSatisfy({ $0.isValidInterval && (0...1440).contains($0.warningMinutesBefore) })
            else { return nil }
        }
        if let limits = rules as? [AppLimit] {
            guard limits.allSatisfy({ (1...1440).contains($0.minutesPerDay) }) else { return nil }
        }
        return rules
    }

    // A failed install must not replace unreadable data with an encoded
    // empty array. Preserve absence too, including on the first install.
    struct RuleBackup {
        private let defaults: UserDefaults
        private let entries: [(String, Any?)]

        init(_ defaults: UserDefaults) {
            self.defaults = defaults
            entries = [StorageKeys.limitsConfiguration, StorageKeys.schedulesConfiguration].map {
                ($0, defaults.object(forKey: $0))
            }
        }

        func restore() {
            for (key, value) in entries {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
    }

    func backupRules() -> RuleBackup { RuleBackup(defaults) }

    let defaults: UserDefaults
    let now: Date
    let calendar: Calendar

    init(_ defaults: UserDefaults, now: Date = Date(), calendar: Calendar = .current) {
        self.defaults = defaults
        self.now = now
        self.calendar = calendar
    }

    // Keep the local calendar day as it was at the time of the decision.
    // Reinterpreting both dates in a new time zone can resurrect yesterday.
    private var day: String {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = calendar.timeZone
        let c = local.dateComponents([.year, .month, .day], from: now)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    func stamp(_ key: String, active: Bool) {
        if active {
            defaults.set(now, forKey: key)
            defaults.set(day, forKey: key + ".localDay")
        } else {
            defaults.removeObject(forKey: key)
            defaults.removeObject(forKey: key + ".localDay")
        }
    }

    func isToday(_ key: String) -> Bool {
        guard let recorded = defaults.object(forKey: key) as? Date else { return false }
        if let saved = defaults.string(forKey: key + ".localDay") { return saved == day }
        return calendar.isDate(now, inSameDayAs: recorded)
    }

    var dailySuspended: Bool {
        defaults.bool(forKey: StorageKeys.isDailyLimitSuspendedToday) && isToday(StorageKeys.dailyLimitSuspendedDate)
    }

    var bonusActive: Bool {
        guard let end = defaults.object(forKey: StorageKeys.bonusTimeExpiration) as? Date else { return false }
        return end > now
    }

    var reached: Set<String> {
        guard isToday(StorageKeys.reachedLimitIDsDate) else { return [] }
        return Set(defaults.stringArray(forKey: StorageKeys.reachedLimitIDs) ?? [])
    }

    func saveReached(_ ids: Set<String>) {
        defaults.set(Array(ids), forKey: StorageKeys.reachedLimitIDs)
        stamp(StorageKeys.reachedLimitIDsDate, active: !ids.isEmpty)
        defaults.set(!ids.isEmpty, forKey: StorageKeys.isDailyLimitReachedToday)
        stamp(StorageKeys.dailyLimitReachedDate, active: !ids.isEmpty)
    }

    func dailyRules(_ limits: [AppLimit], threshold: String? = nil, prune: Bool = false) -> [AppLimit] {
        let enabled = limits.filter(\.isEnabled)
        let valid = Set(enabled.map { $0.id.uuidString })
        let previous = reached
        // The extension may observe an intermediate configuration during
        // installation. Only the app prunes IDs after the update commits.
        var ids = prune ? previous.intersection(valid) : previous
        if let threshold, valid.contains(threshold) { ids.insert(threshold) }
        // Remember crossings during a pause, even though no daily shield is due.
        if ids != previous || (previous.isEmpty && defaults.object(forKey: StorageKeys.reachedLimitIDsDate) != nil) {
            saveReached(ids)
        }
        if !dailySuspended && defaults.bool(forKey: StorageKeys.isDailyLimitSuspendedToday) {
            defaults.set(false, forKey: StorageKeys.isDailyLimitSuspendedToday)
            stamp(StorageKeys.dailyLimitSuspendedDate, active: false)
        }
        guard !dailySuspended && !bonusActive else { return [] }
        return enabled.filter { ids.contains($0.id.uuidString) }
    }

    var bedtimeSuspended: Bool {
        guard defaults.bool(forKey: StorageKeys.isBedtimeSuspendedTonight),
              let start = defaults.object(forKey: StorageKeys.bedtimeSuspendedDate) as? Date,
              start <= now, now.timeIntervalSince(start) < 14 * 3600 else { return false }
        let end = defaults.object(forKey: StorageKeys.bedtimeSuspendedDate + ".end") as? Date
        return end.map { now < $0 } ?? true
    }

    // Skip the first night and its overlapping windows, within the existing
    // 14-hour cap. One schedule ending must not cancel another's exception.
    func setBedtimeSkip(_ skip: Bool, schedules: [BlockSchedule]) {
        let key = StorageKeys.bedtimeSuspendedDate
        defaults.set(skip, forKey: StorageKeys.isBedtimeSuspendedTonight)
        defaults.removeObject(forKey: key + ".end")
        guard skip else { defaults.removeObject(forKey: key); return }
        defaults.set(now, forKey: key)
        let windows = schedules.filter { $0.isEnabled && $0.isBedtime }
            .compactMap { $0.window(at: now, calendar: calendar) }
            .sorted { $0.start < $1.start }
        guard let first = windows.first else { return }
        var end = first.end
        for window in windows.dropFirst() {
            if window.start > end { break }
            end = max(end, window.end)
        }
        defaults.set(end, forKey: key + ".end")
    }

    func activeSchedules(_ schedules: [BlockSchedule]) -> [BlockSchedule] {
        let skipped = bedtimeSuspended
        return schedules.filter {
            $0.isCurrentlyActive(at: now, calendar: calendar) && !(skipped && $0.isBedtime)
        }
    }
}
