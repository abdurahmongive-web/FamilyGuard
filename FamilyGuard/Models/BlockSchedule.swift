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
struct BlockSchedule: Codable, Identifiable {
    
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
        createdAt: Date = Date()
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
    }
    
    // MARK: - Computed Properties
    
    /// DateComponents для начала расписания.
    /// Apple DeviceActivitySchedule принимает именно DateComponents.
    var startDateComponents: DateComponents {
        DateComponents(hour: startHour, minute: startMinute)
    }
    
    /// DateComponents для окончания расписания.
    var endDateComponents: DateComponents {
        DateComponents(hour: endHour, minute: endMinute)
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
        let startTotal = startHour * 60 + startMinute
        let endTotal = endHour * 60 + endMinute
        return (endTotal - startTotal + 1440) % 1440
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

    /// Проверяет, активно ли расписание в указанный момент времени.
    func isCurrentlyActive(at date: Date = Date()) -> Bool {
        guard isEnabled else { return false }
        let calendar = Calendar.current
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
