import XCTest
import FamilyControls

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
}
