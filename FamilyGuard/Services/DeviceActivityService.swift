// DeviceActivityService.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Этот сервис управляет РАСПИСАНИЯМИ и МОНИТОРИНГОМ.
//
// Он говорит Apple: "Следи за использованием YouTube.
// Когда ребёнок использует его 60 минут — сообщи мне."
//
// Apple потом вызывает DeviceActivityMonitor Extension
// (отдельный файл в отдельном target) с уведомлением.
//
// ВАЖНО: Этот сервис НЕ следит за использованием сам!
// Он только СОЗДАЁТ правила мониторинга.
// Apple система следит за использованием в фоне.
// Наше расширение (DeviceActivityMonitor) получает уведомления.
//
// АНАЛОГИЯ:
// Этот сервис — как будильник. Ты ставишь время (createSchedule),
// но за отсчётом следит часы (Apple система).
// Когда время приходит — звонит будильник (DeviceActivityMonitor Extension).

import Foundation
import DeviceActivity
import FamilyControls

/// Сервис управления расписаниями и мониторингом DeviceActivity.
@MainActor
final class DeviceActivityService: ObservableObject {
    
    // MARK: - Singleton
    
    static let shared = DeviceActivityService()
    
    // MARK: - Properties
    
    /// DeviceActivityCenter — главный API Apple для управления мониторингом.
    /// Через него мы создаём, запускаем и останавливаем мониторинг.
    private let center = DeviceActivityCenter()
    
    /// Список активных мониторингов (для отображения в UI).
    @Published var activeMonitorings: [String] = []
    
    /// Текст ошибки.
    @Published var errorMessage: String?
    
    // MARK: - Init
    
    private init() {
        updateActiveMonitorings()
    }
    
    // MARK: - Daily Limit Monitoring (Мониторинг дневных лимитов)
    
    /// Запускает мониторинг дневного лимита.
    ///
    /// Что делает:
    /// 1. Создаёт расписание на весь день (00:00 — 23:59)
    /// 2. Внутри расписания создаёт "событие": когда суммарное использование
    ///    выбранных приложений достигнет N минут — сработает уведомление
    /// 3. DeviceActivityMonitor Extension получит вызов eventDidReachThreshold()
    ///
    /// - Parameters:
    ///   - limit: Настройки лимита (какие приложения, сколько минут)
    func startDailyLimitMonitoring(for limit: AppLimit) {
        guard limit.isEnabled else {
            print("ℹ️ [DeviceActivityService] Лимит '\(limit.name)' отключён, пропускаем")
            return
        }
        
        guard limit.hasSelection else {
            print("⚠️ [DeviceActivityService] Лимит '\(limit.name)' не имеет выбранных приложений")
            return
        }
        
        // Расписание на весь день с повтором.
        // intervalStart: 00:00 — начало дня
        // intervalEnd: 23:59 — конец дня
        // repeats: true — каждый день заново
        let schedule = DeviceActivitySchedule(
            intervalStart: DateComponents(hour: 0, minute: 0),
            intervalEnd: DateComponents(hour: 23, minute: 59),
            repeats: true
        )
        
        // Событие: когда суммарное использование достигнет лимита.
        //
        // Например, если limit.minutesPerDay = 60:
        // Apple будет считать: YouTube 20 мин + YouTube 15 мин + YouTube 25 мин = 60 мин
        // → eventDidReachThreshold() в DeviceActivityMonitor Extension
        let limitEvent = DeviceActivityEvent(
            applications: limit.selection.applicationTokens,
            categories: limit.selection.categoryTokens,
            webDomains: limit.selection.webDomainTokens,
            threshold: limit.thresholdDateComponents // Например: DateComponents(hour: 1)
        )
        
        // Событие-предупреждение: за 10 минут до лимита.
        // Это позволяет показать ребёнку: "Осталось 10 минут!"
        let warningMinutes = max(limit.minutesPerDay - 10, 1) // Минимум 1 минута
        let warningEvent = DeviceActivityEvent(
            applications: limit.selection.applicationTokens,
            categories: limit.selection.categoryTokens,
            webDomains: limit.selection.webDomainTokens,
            threshold: DateComponents(
                hour: warningMinutes / 60,
                minute: warningMinutes % 60
            )
        )
        
        // Имя мониторинга — уникальное для каждого лимита
        let activityName = DeviceActivityName("com.familyguard.limit.\(limit.id.uuidString)")
        
        do {
            // Запускаем мониторинг!
            // Apple начнёт следить за использованием в фоне.
            try center.startMonitoring(
                activityName,
                during: schedule,
                events: [
                    .dailyLimitReached: limitEvent,
                    .dailyLimitWarning: warningEvent
                ]
            )
            
            print("✅ [DeviceActivityService] Мониторинг лимита '\(limit.name)' запущен")
            print("   Лимит: \(limit.formattedLimit)")
            updateActiveMonitorings()
            
        } catch {
            print("❌ [DeviceActivityService] Ошибка запуска мониторинга: \(error)")
            errorMessage = "Failed to start monitoring for '\(limit.name)': \(error.localizedDescription)"
        }
    }
    
    /// Останавливает мониторинг конкретного лимита.
    func stopDailyLimitMonitoring(for limit: AppLimit) {
        let activityName = DeviceActivityName("com.familyguard.limit.\(limit.id.uuidString)")
        center.stopMonitoring([activityName])
        
        print("⏹️ [DeviceActivityService] Мониторинг лимита '\(limit.name)' остановлен")
        updateActiveMonitorings()
    }
    
    // MARK: - Schedule Monitoring (Мониторинг расписаний)
    
    /// Запускает мониторинг расписания.
    ///
    /// Что делает:
    /// 1. Создаёт DeviceActivitySchedule с временем начала и конца
    /// 2. Когда наступает время начала → intervalDidStart() в Extension
    /// 3. Extension применяет shield через ManagedSettingsStore
    /// 4. Когда наступает время конца → intervalDidEnd() в Extension
    /// 5. Extension снимает shield
    ///
    /// Пример: "Школа" 08:00–14:00
    /// - В 08:00 Apple вызывает intervalDidStart() → игры блокируются
    /// - В 14:00 Apple вызывает intervalDidEnd() → игры разблокируются
    ///
    /// - Parameter schedule: Настройки расписания
    func startScheduleMonitoring(for schedule: BlockSchedule) {
        guard schedule.isEnabled else {
            print("ℹ️ [DeviceActivityService] Расписание '\(schedule.name)' отключено")
            return
        }
        
        // Создаём DeviceActivitySchedule из нашей модели
        let deviceSchedule = DeviceActivitySchedule(
            intervalStart: schedule.startDateComponents,
            intervalEnd: schedule.endDateComponents,
            repeats: schedule.repeats,
            warningTime: schedule.warningDateComponents
        )
        
        do {
            try center.startMonitoring(
                schedule.activityName,
                during: deviceSchedule,
                events: [:] // Для расписаний не нужны events — нас интересует interval
            )
            
            print("✅ [DeviceActivityService] Расписание '\(schedule.name)' запущено")
            print("   Время: \(schedule.formattedTimeRange)")
            updateActiveMonitorings()
            
        } catch {
            print("❌ [DeviceActivityService] Ошибка запуска расписания: \(error)")
            errorMessage = "Failed to start schedule '\(schedule.name)': \(error.localizedDescription)"
        }
    }
    
    /// Останавливает мониторинг расписания.
    func stopScheduleMonitoring(for schedule: BlockSchedule) {
        center.stopMonitoring([schedule.activityName])
        
        print("⏹️ [DeviceActivityService] Расписание '\(schedule.name)' остановлено")
        updateActiveMonitorings()
    }
    
    // MARK: - Stop All (Остановка всего)
    
    /// Останавливает ВСЕ активные мониторинги.
    func stopAllMonitoring() {
        center.stopMonitoring()
        
        print("⏹️ [DeviceActivityService] ВСЕ мониторинги остановлены")
        updateActiveMonitorings()
    }
    
    // MARK: - Status (Статус)
    
    /// Обновляет список активных мониторингов.
    private func updateActiveMonitorings() {
        activeMonitorings = center.activities.map { $0.rawValue }
    }
    
    /// Проверяет, есть ли активные мониторинги.
    var hasActiveMonitorings: Bool {
        !center.activities.isEmpty
    }
}
