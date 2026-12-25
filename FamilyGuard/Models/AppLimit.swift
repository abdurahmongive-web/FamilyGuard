// AppLimit.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Модель данных для дневного лимита.
//
// Пример: "YouTube — 1 час в день"
//
// Когда родитель создаёт лимит, создаётся экземпляр AppLimit.
// Он сохраняется в App Group, чтобы DeviceActivityMonitor Extension
// мог прочитать его и применить ограничение при достижении лимита.

import Foundation
import FamilyControls

/// Модель дневного лимита использования.
///
/// Пример использования:
/// ```
/// let limit = AppLimit(
///     name: "Social Media",
///     minutesPerDay: 60,  // 1 час
///     selection: familyActivitySelection,  // Выбранные приложения
///     isEnabled: true
/// )
/// ```
struct AppLimit: Codable, Identifiable, Equatable {
    
    /// Уникальный идентификатор лимита.
    /// UUID генерируется автоматически при создании.
    let id: UUID
    
    /// Название лимита (например: "Social Media", "Games", "YouTube").
    /// Это название видит только родитель — для удобства управления.
    var name: String
    
    /// Лимит в минутах на день.
    ///
    /// Примеры:
    /// - 30 = полчаса
    /// - 60 = 1 час
    /// - 120 = 2 часа
    var minutesPerDay: Int
    
    /// Выбранные приложения и категории, к которым применяется лимит.
    ///
    /// Содержит privacy-preserving токены от Apple.
    /// Мы не знаем настоящих bundle ID — только зашифрованные токены.
    var selection: FamilyActivitySelection
    
    /// Включён ли лимит.
    /// Родитель может временно отключить лимит, не удаляя его.
    var isEnabled: Bool
    
    /// Дата создания лимита.
    let createdAt: Date
    
    // MARK: - Init
    
    init(
        id: UUID = UUID(),
        name: String,
        minutesPerDay: Int,
        selection: FamilyActivitySelection,
        isEnabled: Bool = true,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.minutesPerDay = minutesPerDay
        self.selection = selection
        self.isEnabled = isEnabled
        self.createdAt = createdAt
    }
    
    // MARK: - Computed Properties
    
    /// Лимит как DateComponents (нужен для DeviceActivityEvent).
    ///
    /// Apple принимает лимиты в формате DateComponents, а не в минутах.
    /// Пример: 90 минут → DateComponents(hour: 1, minute: 30)
    var thresholdDateComponents: DateComponents {
        let hours = minutesPerDay / 60
        let minutes = minutesPerDay % 60
        return DateComponents(hour: hours, minute: minutes)
    }
    
    /// Форматированная строка лимита (например: "1h 30m").
    var formattedLimit: String {
        let hours = minutesPerDay / 60
        let minutes = minutesPerDay % 60
        
        if hours > 0 && minutes > 0 {
            return "\(hours)h \(minutes)m"
        } else if hours > 0 {
            return "\(hours)h"
        } else {
            return "\(minutes)m"
        }
    }
    
    /// Есть ли выбранные приложения или категории.
    var hasSelection: Bool {
        return !selection.applicationTokens.isEmpty ||
               !selection.categoryTokens.isEmpty ||
               !selection.webDomainTokens.isEmpty
    }
}
