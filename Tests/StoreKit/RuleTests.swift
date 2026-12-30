import XCTest
import FamilyControls
import DeviceActivity

final class RuleTests: XCTestCase {
    func testOvernightScheduleAndOneTimeExpiry() throws {
        let calendar = Calendar.current
        func date(_ day: Int, _ hour: Int, _ minute: Int = 0) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: day, hour: hour, minute: minute)))
        }
        let bedtime = BlockSchedule.bedtimePreset(selection: FamilyActivitySelection())
        XCTAssertFalse(bedtime.isCurrentlyActive(at: try date(10, 21, 59)))
        XCTAssertTrue(bedtime.isCurrentlyActive(at: try date(10, 22)))
        XCTAssertTrue(bedtime.isCurrentlyActive(at: try date(11, 6, 59)))
        XCTAssertFalse(bedtime.isCurrentlyActive(at: try date(11, 7)))
        let once = BlockSchedule(name: "Once", startHour: 22, startMinute: 0, endHour: 7, endMinute: 0,
                                 selection: FamilyActivitySelection(), repeats: false, createdAt: try date(11, 1))
        let restored = try JSONDecoder().decode(BlockSchedule.self, from: JSONEncoder().encode(once))
        XCTAssertEqual(restored.oneTimeEndDate, try date(11, 7))
        XCTAssertTrue(restored.isCurrentlyActive(at: try date(11, 2)))
        XCTAssertFalse(restored.isCurrentlyActive(at: try date(11, 23)))
        XCTAssertNil(restored.nextStartDate(after: try date(11, 7)))
    }

    func testFailedInstallRestoresUnreadableRulesAndMissingKeys() throws {
        try withRules { store, cal, now in
            let limits = StorageKeys.limitsConfiguration
            let schedules = StorageKeys.schedulesConfiguration
            let unreadable = Data([0xff, 0x01])
            store.set(unreadable, forKey: limits)
            store.removeObject(forKey: schedules)
            let backup = RestrictionPolicy(store, now: now, calendar: cal).backupRules()
            store.set(try PropertyListEncoder().encode([AppLimit]()), forKey: limits)
            store.set(try PropertyListEncoder().encode([BlockSchedule]()), forKey: schedules)
            backup.restore()
            XCTAssertEqual(store.data(forKey: limits), unreadable)
            XCTAssertNil(store.object(forKey: schedules))
            XCTAssertNil(RestrictionPolicy.readRules(limits, from: store, as: [AppLimit].self, required: false))
        }
    }

    func testInvalidSavedClockAndLimitDoNotBecomeAnEmptyPolicy() throws {
        try withRules { store, cal, now in
            var bad = BlockSchedule.bedtimePreset(selection: FamilyActivitySelection())
            bad.startHour = Int.max
            bad.endMinute = Int.min
            XCTAssertEqual(bad.durationMinutes, 0)
            XCTAssertFalse(bad.isCurrentlyActive(at: now, calendar: cal))
            XCTAssertNil(bad.nextStartDate(after: now, calendar: cal))
            bad.repeats = false
            bad.setOneTimeWindow(at: now, calendar: cal)
            XCTAssertNil(bad.oneTimeEndDate)
            let key = StorageKeys.schedulesConfiguration
            store.set(try PropertyListEncoder().encode([bad]), forKey: key)
            XCTAssertNil(RestrictionPolicy.readRules(key, from: store, as: [BlockSchedule].self, required: true))
            let invalid = AppLimit(name: "Invalid", minutesPerDay: -1, selection: FamilyActivitySelection())
            store.set(try PropertyListEncoder().encode([invalid]), forKey: StorageKeys.limitsConfiguration)
            XCTAssertNil(RestrictionPolicy.readRules(StorageKeys.limitsConfiguration, from: store,
                                                     as: [AppLimit].self, required: true))
        }
    }

    func testRestartOnlySchedulesMissingActiveRules() throws {
        try withRules { store, cal, now in
            let enabled = AppLimit(name: "Active", minutesPerDay: 30, selection: FamilyActivitySelection())
            let disabled = AppLimit(name: "Off", minutesPerDay: 30, selection: FamilyActivitySelection(), isEnabled: false)
            let night = BlockSchedule.bedtimePreset(selection: FamilyActivitySelection())
            var once = BlockSchedule.bedtimePreset(selection: FamilyActivitySelection())
            once.repeats = false
            once.setOneTimeWindow(at: now, calendar: cal)
            let tomorrow = try XCTUnwrap(once.oneTimeEndDate)
            store.set(try PropertyListEncoder().encode([night, once]), forKey: StorageKeys.schedulesConfiguration)
            let saved = try XCTUnwrap(RestrictionPolicy.readRules(StorageKeys.schedulesConfiguration, from: store,
                                                                  as: [BlockSchedule].self, required: true))
            let expected = RestrictionPolicy.ruleMonitors(limits: [enabled, disabled], schedules: saved, at: tomorrow)
            let running = "com.familyguard.limit.\(enabled.id.uuidString)"
            XCTAssertEqual(expected, Set([running, night.activityName.rawValue]))
            XCTAssertEqual(expected.subtracting([running, "other"]), [night.activityName.rawValue])
            XCTAssertTrue(expected.subtracting(expected).isEmpty)
        }
    }

    func testMidnightInNewTimeZoneDoesNotReviveDailyException() throws {
        try withRules { store, cal, now in
            let old = RestrictionPolicy(store, now: now, calendar: cal)
            old.stamp(StorageKeys.dailyLimitSuspendedDate, active: true)
            store.set(true, forKey: StorageKeys.isDailyLimitSuspendedToday)
            XCTAssertTrue(old.dailySuspended)
            var ahead = cal
            ahead.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 3 * 3600))
            let next = RestrictionPolicy(store, now: now, calendar: ahead)
            XCTAssertFalse(next.dailySuspended)
            let limit = AppLimit(name: "Active", minutesPerDay: 15, selection: FamilyActivitySelection())
            XCTAssertEqual(next.dailyRules([limit], threshold: limit.id.uuidString), [limit])
            XCTAssertFalse(RestrictionPolicy(store, now: now, calendar: cal).dailySuspended)
            XCTAssertTrue(next.activeSchedules([BlockSchedule.bedtimePreset(selection: FamilyActivitySelection())]).count == 1)
        }
    }

    func testSelectionAndIntervalBounds() {
        let limit = AppLimit(name: "Games", minutesPerDay: 90, selection: FamilyActivitySelection())
        XCTAssertFalse(limit.hasSelection)
        XCTAssertEqual(limit.thresholdDateComponents, DateComponents(hour: 1, minute: 30))
        var schedule = BlockSchedule(name: "Midnight", startHour: 23, startMinute: 50, endHour: 0, endMinute: 4,
                                     selection: FamilyActivitySelection())
        XCTAssertFalse(schedule.isValidInterval)
        schedule.endMinute = 5
        XCTAssertTrue(schedule.isValidInterval)
        schedule.endHour = 23
        schedule.endMinute = 50
        XCTAssertFalse(schedule.isValidInterval)
    }

    func testBonusWithActiveAndExpiredRewards() throws {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let end = try XCTUnwrap(BonusWindow.extending(now.addingTimeInterval(3600), minutes: 30, now: now))
        XCTAssertEqual(end.timeIntervalSince(now), 5400)
        XCTAssertEqual(BonusWindow.extending(now.addingTimeInterval(-3600), minutes: 5, now: now), now.addingTimeInterval(300))
        XCTAssertNil(BonusWindow.extending(now.addingTimeInterval(86400), minutes: 1, now: now))
        XCTAssertNil(BonusWindow.extending(nil, minutes: 0, now: now))
        XCTAssertEqual(BonusWindow.extending(nil, minutes: 1440, now: now), now.addingTimeInterval(86400))
        let late = now.addingTimeInterval(15)
        XCTAssertGreaterThanOrEqual(late.timeIntervalSince(BonusWindow.monitorStart(for: late, now: now)), 900)
        XCTAssertEqual(BonusWindow.monitorStart(for: end, now: now), now)
    }

    private func withRules(_ test: (UserDefaults, Calendar, Date) throws -> Void) throws {
        let name = "FamilyGuard.RuleChecks." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 10, hour: 22)))
        try test(defaults, calendar, date)
    }

    func testOverlappingSchedulesAndBedtimeSkip() throws {
        try withRules { store, cal, now in
            func policy(_ minutes: Int) -> RestrictionPolicy {
                RestrictionPolicy(store, now: now.addingTimeInterval(Double(minutes * 60)), calendar: cal)
            }
            let a = BlockSchedule.bedtimePreset(selection: FamilyActivitySelection())
            let b = BlockSchedule(name: "Sleep", startHour: 23, startMinute: 0, endHour: 8, endMinute: 0,
                                  selection: FamilyActivitySelection())
            let study = BlockSchedule(name: "Study", startHour: 21, startMinute: 0, endHour: 23, endMinute: 30,
                                      selection: FamilyActivitySelection())
            let rules = [a, b, study]
            XCTAssertEqual(policy(60).activeSchedules(rules), rules)
            XCTAssertEqual(policy(90).activeSchedules(rules), [a, b])
            XCTAssertEqual(policy(540).activeSchedules(rules), [b])
            policy(0).setBedtimeSkip(true, schedules: rules)
            XCTAssertEqual(policy(60).activeSchedules(rules), [study])
            XCTAssertTrue(policy(540).activeSchedules(rules).isEmpty)
            XCTAssertFalse(policy(600).bedtimeSuspended)
            XCTAssertEqual(policy(1440).activeSchedules(rules), [a, study])
        }
    }

    func testBonusExpiryLeavesOtherLayersAndLaterBonusIntact() throws {
        try withRules { store, cal, now in
            let limit = AppLimit(name: "A", minutesPerDay: 10, selection: FamilyActivitySelection())
            let night = BlockSchedule.bedtimePreset(selection: FamilyActivitySelection())
            let end = now.addingTimeInterval(300.25)
            let extended = end.addingTimeInterval(30)
            store.set(true, forKey: StorageKeys.isBlockNowActive)
            store.set(end, forKey: StorageKeys.bonusTimeExpiration)
            let start = RestrictionPolicy(store, now: now, calendar: cal)
            XCTAssertTrue(start.dailyRules([limit], threshold: limit.id.uuidString).isEmpty)
            XCTAssertEqual(start.reached, [limit.id.uuidString])
            store.set(extended, forKey: StorageKeys.bonusTimeExpiration)
            let stale = RestrictionPolicy(store, now: end, calendar: cal)
            XCTAssertTrue(stale.dailyRules([limit]).isEmpty)
            XCTAssertEqual(stale.activeSchedules([night]), [night])
            XCTAssertEqual(BonusWindow.monitorEnd(for: extended), now.addingTimeInterval(331))
            let expired = RestrictionPolicy(store, now: extended, calendar: cal)
            XCTAssertEqual(expired.dailyRules([limit]), [limit])
            XCTAssertEqual(expired.activeSchedules([night]), [night])
            XCTAssertTrue(store.bool(forKey: StorageKeys.isBlockNowActive))
        }
    }

    func testCorruptRuleDataIsNotAnEmptyPolicy() throws {
        try withRules { store, _, _ in
            let key = StorageKeys.limitsConfiguration
            func read() -> [AppLimit]? {
                RestrictionPolicy.readRules(key, from: store, as: [AppLimit].self, required: true)
            }
            XCTAssertNil(read())
            store.set(Data([1, 2]), forKey: key)
            XCTAssertNil(read())
            let limit = AppLimit(name: "Games", minutesPerDay: 30, selection: FamilyActivitySelection())
            store.set(try PropertyListEncoder().encode([limit, limit]), forKey: key)
            XCTAssertNil(read())
            store.set(try PropertyListEncoder().encode([AppLimit]()), forKey: key)
            XCTAssertEqual(read(), [])
        }
    }

    func testMidnightAndDelayedLimitEnd() throws {
        try withRules { store, cal, now in
            let today = RestrictionPolicy(store, now: now, calendar: cal)
            let a = AppLimit(name: "A", minutesPerDay: 30, selection: FamilyActivitySelection())
            let b = AppLimit(name: "B", minutesPerDay: 20, selection: FamilyActivitySelection())
            XCTAssertEqual(today.dailyRules([a, b], threshold: a.id.uuidString), [a])
            let last = RestrictionPolicy(store, now: now.addingTimeInterval(7199), calendar: cal)
            XCTAssertEqual(last.dailyRules([a, b]), [a])
            store.set(true, forKey: StorageKeys.isDailyLimitSuspendedToday)
            today.stamp(StorageKeys.dailyLimitSuspendedDate, active: true)
            XCTAssertTrue(last.dailyRules([a, b]).isEmpty)
            let tomorrow = RestrictionPolicy(store, now: now.addingTimeInterval(7200), calendar: cal)
            XCTAssertFalse(tomorrow.dailySuspended)
            XCTAssertEqual(tomorrow.dailyRules([a, b], threshold: b.id.uuidString), [b])
            XCTAssertEqual(tomorrow.dailyRules([a, b]), [b])
        }
    }

    func testProfileRuleReplacementAndStaleThreshold() throws {
        try withRules { store, cal, now in
            let policy = RestrictionPolicy(store, now: now, calendar: cal)
            var a = AppLimit(name: "A", minutesPerDay: 30, selection: FamilyActivitySelection())
            let b = AppLimit(name: "B", minutesPerDay: 30, selection: FamilyActivitySelection())
            policy.saveReached([a.id.uuidString, b.id.uuidString])
            a.isEnabled = false
            XCTAssertEqual(policy.dailyRules([a, b], threshold: a.id.uuidString, prune: true), [b])
            XCTAssertEqual(policy.dailyRules([b], threshold: UUID().uuidString), [b])
            XCTAssertEqual(policy.reached, [b.id.uuidString])
            let current = Set((0..<19).map { "com.familyguard.limit.\($0)" } + ["other"])
            let requested = Set((10..<29).map { "com.familyguard.limit.\($0)" })
            let retire = RestrictionPolicy.retireBeforeInstalling(active: current, requested: requested)
            XCTAssertEqual(retire.count, 10)
            XCTAssertTrue(requested.isDisjoint(with: retire))
            XCTAssertFalse(retire.contains("other"))
            XCTAssertEqual(current.subtracting(retire).union(requested).count, 20)
        }
    }

    func testTimeZoneAndFixedOneOffAfterRestart() throws {
        try withRules { store, cal, now in
            var east = cal
            east.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 5 * 3600))
            let before = RestrictionPolicy(store, now: now, calendar: cal)
            before.saveReached(["test"])
            let after = RestrictionPolicy(store, now: now, calendar: east)
            XCTAssertTrue(after.reached.isEmpty)
            var once = BlockSchedule(name: "Once", startHour: 22, startMinute: 0, endHour: 23, endMinute: 0,
                                     selection: FamilyActivitySelection(), repeats: false, createdAt: now)
            once.setOneTimeWindow(at: now, calendar: cal)
            let bytes = try PropertyListEncoder().encode(once)
            let saved = try PropertyListDecoder().decode(BlockSchedule.self, from: bytes)
            XCTAssertTrue(saved.isCurrentlyActive(at: now, calendar: east))
            XCTAssertFalse(saved.isCurrentlyActive(at: now.addingTimeInterval(3600), calendar: east))
            let components = saved.scheduledDateComponents(at: now.addingTimeInterval(7200), calendar: east)
            XCTAssertEqual(east.date(from: components.end), now.addingTimeInterval(3600))
            var daily = saved
            daily.repeats = true
            XCTAssertFalse(daily.isCurrentlyActive(at: now, calendar: east))
            XCTAssertTrue(daily.isCurrentlyActive(at: now, calendar: cal))
        }
    }
}
