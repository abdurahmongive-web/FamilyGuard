// BlockSchedule.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Модель данных для расписания блокировки.
//
// Пример: "Время сна — с 22:00 до 07:00 каждый день"
//
// Во время расписания выбранные приложения/категории блокируются.
// DeviceActivityMonitor Extension получает уведомление, когда
// расписание начинается и заканчивается.

import Foundation
import FamilyControls
import DeviceActivity

/// Модель расписания блокировки.
///
/// Расписание определяет КОГДА блокировать и ЧТО блокировать.
///
/// Пример:
/// ```
/// let bedtime = BlockSchedule(
///     name: "Bedtime",
///     startHour: 22, startMinute: 0,    // Начало в 22:00
///     endHour: 7, endMinute: 0,          // Конец в 07:00
///     selection: familyActivitySelection, // Что блокировать
///     isEnabled: true
/// )
/// ```
struct BlockSchedule: Codable, Identifiable, Equatable {
    
    /// Уникальный идентификатор расписания.
    let id: UUID
    
    /// Название расписания (например: "Bedtime", "School", "Homework").
    var name: String
    
    /// Час начала (0–23). Например: 22 = 10 вечера.
    var startHour: Int
    
    /// Минута начала (0–59). Например: 0 = ровно.
    var startMinute: Int
    
    /// Час окончания (0–23). Например: 7 = 7 утра.
    var endHour: Int
    
    /// Минута окончания (0–59).
    var endMinute: Int
    
    /// Выбранные приложения и категории для блокировки.
    var selection: FamilyActivitySelection
    
    /// Включено ли расписание.
    var isEnabled: Bool
    
    /// Повторяется ли расписание каждый день.
    var repeats: Bool
    
    /// Время предупреждения до начала расписания (в минутах).
    /// Например: 15 = "Bedtime starts in 15 minutes"
    var warningMinutesBefore: Int
    
    /// Дата создания.
    let createdAt: Date

    /// Момент завершения одноразового расписания (nil для повторяющихся расписаний).
    var oneTimeEndDate: Date?
    // Keep a one-off interval fixed when the device changes time zones.
    // An older record without a start still uses its original end.
    private(set) var oneTimeStartDate: Date?
    
    // MARK: - Init
    
    init(
        id: UUID = UUID(),
        name: String,
        startHour: Int,
        startMinute: Int,
        endHour: Int,
        endMinute: Int,
        selection: FamilyActivitySelection,
        isEnabled: Bool = true,
        repeats: Bool = true,
        warningMinutesBefore: Int = 15,
        createdAt: Date = Date(),
        oneTimeEndDate: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.startHour = startHour
        self.startMinute = startMinute
        self.endHour = endHour
        self.endMinute = endMinute
        self.selection = selection
        self.isEnabled = isEnabled
        self.repeats = repeats
        self.warningMinutesBefore = warningMinutesBefore
        self.createdAt = createdAt
        if repeats {
            self.oneTimeEndDate = nil
        } else if let oneTimeEndDate {
            self.oneTimeEndDate = oneTimeEndDate
        } else if isEnabled {
            self.oneTimeEndDate = Self.computeOneTimeWindow(
                startHour: startHour,
                startMinute: startMinute,
                endHour: endHour,
                endMinute: endMinute,
                relativeTo: createdAt
            )?.end
        } else {
            self.oneTimeEndDate = nil
        }
        self.oneTimeStartDate = oneTimeWindow(forEndDate: self.oneTimeEndDate)?.start
    }
    
    // MARK: - Computed Properties

    mutating func setOneTimeWindow(at date: Date, calendar: Calendar = .current) {
        let next = isEnabled && !repeats ? Self.computeOneTimeWindow(
            startHour: startHour, startMinute: startMinute, endHour: endHour, endMinute: endMinute,
            relativeTo: date, calendar: calendar) : nil
        oneTimeStartDate = next?.start
        oneTimeEndDate = next?.end
    }

    func window(at date: Date, calendar: Calendar = .current) -> (start: Date, end: Date)? {
        guard isEnabled, isValidInterval else { return nil }
        if !repeats {
            guard let end = effectiveOneTimeEndDate, end > date else { return nil }
            return oneTimeWindow(forEndDate: end, calendar: calendar)
        }
        return Self.computeOneTimeWindow(startHour: startHour, startMinute: startMinute,
                                         endHour: endHour, endMinute: endMinute,
                                         relativeTo: date, calendar: calendar)
    }
    
    /// DateComponents для начала расписания.
    /// Для одноразовых расписаний содержит полную дату (year/month/day/hour/minute).
    var startDateComponents: DateComponents {
        scheduledDateComponents().start
    }
    
    /// DateComponents для окончания расписания.
    /// Для одноразовых расписаний содержит полную дату (year/month/day/hour/minute).
    var endDateComponents: DateComponents {
        scheduledDateComponents().end
    }
    
    /// DateComponents для предупреждения.
    /// Если warningMinutesBefore = 15, вернёт DateComponents(minute: 15)
    var warningDateComponents: DateComponents? {
        guard warningMinutesBefore > 0 else { return nil }
        return DateComponents(minute: warningMinutesBefore)
    }
    
    /// Форматированное время начала (например: "22:00").
    var formattedStartTime: String {
        String(format: "%02d:%02d", startHour, startMinute)
    }
    
    /// Форматированное время окончания (например: "07:00").
    var formattedEndTime: String {
        String(format: "%02d:%02d", endHour, endMinute)
    }
    
    /// Полное описание расписания (например: "22:00 — 07:00").
    var formattedTimeRange: String {
        "\(formattedStartTime) — \(formattedEndTime)"
    }
    
    /// DeviceActivityName для этого расписания.
    /// Каждое расписание получает уникальное имя на основе UUID.
    var activityName: DeviceActivityName {
        .custom(id.uuidString)
    }

    /// Есть ли хотя бы один выбранный элемент (приложение, категория или веб-домен).
    var hasSelection: Bool {
        !selection.applicationTokens.isEmpty ||
        !selection.categoryTokens.isEmpty ||
        !selection.webDomainTokens.isEmpty
    }

    /// Длительность расписания в минутах (с учётом перехода через полночь).
    var durationMinutes: Int {
        guard Self.validClock(startHour, startMinute, endHour, endMinute) else { return 0 }
        let startTotal = startHour * 60 + startMinute
        let endTotal = endHour * 60 + endMinute
        return (endTotal - startTotal + 1440) % 1440
    }

    // A decoded integer can be outside the clock's range. Validate before
    // doing arithmetic, including on legacy one-time schedules.
    private static func validClock(_ h1: Int, _ m1: Int, _ h2: Int, _ m2: Int) -> Bool {
        (0...23).contains(h1) && (0...59).contains(m1) &&
        (0...23).contains(h2) && (0...59).contains(m2)
    }

    /// Apple DeviceActivitySchedule требует ненулевой интервал минимум 15 минут.
    var isValidInterval: Bool {
        (startHour != endHour || startMinute != endMinute) && durationMinutes >= 15
    }

    /// Определяет, относится ли расписание к ночному режиму (сну).
    var isBedtime: Bool {
        let lower = name.lowercased()
        if lower.contains("bedtime") || lower.contains("sleep") || lower.contains("сон") || lower.contains("ноч") {
            return true
        }
        return startHour >= 20 && endHour <= 10 && startHour > endHour
    }

    /// Итоговая дата завершения одноразового расписания (с обратной совместимостью для старых записей).
    var effectiveOneTimeEndDate: Date? {
        guard !repeats else { return nil }
        if let oneTimeEndDate {
            return oneTimeEndDate
        }
        guard isEnabled else { return nil }
        return Self.computeOneTimeWindow(
            startHour: startHour,
            startMinute: startMinute,
            endHour: endHour,
            endMinute: endMinute,
            relativeTo: createdAt
        )?.end
    }

    /// Проверяет, завершилось ли одноразовое расписание к указанному моменту времени.
    func isExpiredOneTime(at date: Date = Date()) -> Bool {
        guard !repeats, let endDate = effectiveOneTimeEndDate else {
            return false
        }
        return date >= endDate
    }

    var hasValidDeadline: Bool {
        if repeats || !isEnabled { return true }
        guard let end = oneTimeEndDate else { return false }
        guard let start = oneTimeStartDate else { return true }
        return start < end
    }

    /// Вычисляет DateComponents для DeviceActivitySchedule (полные компоненты даты для repeats == false).
    func scheduledDateComponents(
        at referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> (start: DateComponents, end: DateComponents) {
        if repeats {
            return (
                DateComponents(hour: startHour, minute: startMinute),
                DateComponents(hour: endHour, minute: endMinute)
            )
        }

        // Never roll a previously fixed deadline into the next day.
        if let window = oneTimeWindow(forEndDate: effectiveOneTimeEndDate, calendar: calendar) {
            return (
                calendar.dateComponents([.timeZone, .year, .month, .day, .hour, .minute], from: window.start),
                calendar.dateComponents([.timeZone, .year, .month, .day, .hour, .minute], from: window.end)
            )
        }

        return (
            DateComponents(hour: startHour, minute: startMinute),
            DateComponents(hour: endHour, minute: endMinute)
        )
    }

    /// Проверяет, активно ли расписание в указанный момент времени.
    func isCurrentlyActive(at date: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard isEnabled, isValidInterval, !isExpiredOneTime(at: date) else { return false }

        if !repeats {
            guard let window = oneTimeWindow(forEndDate: effectiveOneTimeEndDate, calendar: calendar) else {
                return false
            }
            return date >= window.start && date < window.end
        }

        let currentHour = calendar.component(.hour, from: date)
        let currentMinute = calendar.component(.minute, from: date)
        let currentTotal = currentHour * 60 + currentMinute
        let startTotal = startHour * 60 + startMinute
        let endTotal = endHour * 60 + endMinute

        if startTotal < endTotal {
            return currentTotal >= startTotal && currentTotal < endTotal
        } else if startTotal > endTotal {
            return currentTotal >= startTotal || currentTotal < endTotal
        } else {
            return false
        }
    }

    /// Возвращает ближайшую дату старта расписания после указанного момента времени.
    func nextStartDate(after date: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard isEnabled, isValidInterval, !isExpiredOneTime(at: date) else { return nil }

        if !repeats {
            guard let window = oneTimeWindow(forEndDate: effectiveOneTimeEndDate, calendar: calendar) else {
                return nil
            }
            return window.start > date ? window.start : nil
        }

        let currentTotal = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        let startTotal = startHour * 60 + startMinute
        let todayMidnight = calendar.startOfDay(for: date)
        let dayOffset = startTotal > currentTotal ? 0 : 1
        guard let targetDay = calendar.date(byAdding: .day, value: dayOffset, to: todayMidnight) else {
            return nil
        }
        return calendar.date(bySettingHour: startHour, minute: startMinute, second: 0, of: targetDay)
    }

    /// Вычисляет текущее или ближайшее окно (start, end) для одноразового расписания относительно referenceDate.
    static func computeOneTimeWindow(
        startHour: Int,
        startMinute: Int,
        endHour: Int,
        endMinute: Int,
        relativeTo referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> (start: Date, end: Date)? {
        guard validClock(startHour, startMinute, endHour, endMinute) else { return nil }
        let startTotal = startHour * 60 + startMinute
        let endTotal = endHour * 60 + endMinute
        let duration = (endTotal - startTotal + 1440) % 1440
        guard (startHour != endHour || startMinute != endMinute), duration >= 15 else {
            return nil
        }

        let currentTotal = calendar.component(.hour, from: referenceDate) * 60 + calendar.component(.minute, from: referenceDate)
        let todayMidnight = calendar.startOfDay(for: referenceDate)

        let startDayOffset: Int
        let endDayOffset: Int

        if startTotal < endTotal {
            if currentTotal < endTotal {
                startDayOffset = 0
                endDayOffset = 0
            } else {
                startDayOffset = 1
                endDayOffset = 1
            }
        } else {
            if currentTotal < endTotal {
                startDayOffset = -1
                endDayOffset = 0
            } else {
                startDayOffset = 0
                endDayOffset = 1
            }
        }

        guard let startDay = calendar.date(byAdding: .day, value: startDayOffset, to: todayMidnight),
              let endDay = calendar.date(byAdding: .day, value: endDayOffset, to: todayMidnight),
              let start = calendar.date(bySettingHour: startHour, minute: startMinute, second: 0, of: startDay),
              let end = calendar.date(bySettingHour: endHour, minute: endMinute, second: 0, of: endDay),
              start < end else {
            return nil
        }
        return (start, end)
    }

    private func oneTimeWindow(
        forEndDate endDate: Date?,
        calendar: Calendar = .current
    ) -> (start: Date, end: Date)? {
        guard let endDate, isValidInterval else { return nil }
        if let start = oneTimeStartDate {
            guard start < endDate else { return nil }
            return (start, endDate)
        }
        let startTotal = startHour * 60 + startMinute
        let endTotal = endHour * 60 + endMinute
        let endDayMidnight = calendar.startOfDay(for: endDate)
        let startDayOffset = startTotal > endTotal ? -1 : 0
        guard let startDay = calendar.date(byAdding: .day, value: startDayOffset, to: endDayMidnight),
              let start = calendar.date(bySettingHour: startHour, minute: startMinute, second: 0, of: startDay),
              start < endDate else {
            return nil
        }
        return (start, endDate)
    }
}

// MARK: - Preset Schedules (Шаблоны расписаний)

extension BlockSchedule {
    
    /// Шаблон "Время сна" — 22:00 до 07:00
    static func bedtimePreset(selection: FamilyActivitySelection) -> BlockSchedule {
        BlockSchedule(
            name: "Bedtime",
            startHour: 22, startMinute: 0,
            endHour: 7, endMinute: 0,
            selection: selection,
            warningMinutesBefore: 15
        )
    }
    
    /// Шаблон "Школа" — 08:00 до 14:00
    static func schoolPreset(selection: FamilyActivitySelection) -> BlockSchedule {
        BlockSchedule(
            name: "School",
            startHour: 8, startMinute: 0,
            endHour: 14, endMinute: 0,
            selection: selection,
            warningMinutesBefore: 10
        )
    }
    
    /// Шаблон "Домашнее задание" — 16:00 до 18:00
    static func homeworkPreset(selection: FamilyActivitySelection) -> BlockSchedule {
        BlockSchedule(
            name: "Homework",
            startHour: 16, startMinute: 0,
            endHour: 18, endMinute: 0,
            selection: selection,
            warningMinutesBefore: 5
        )
    }
}
