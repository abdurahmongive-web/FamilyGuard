// NotificationService.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Управляет локальными уведомлениями (push-уведомления, которые
// НЕ требуют сервера — они создаются прямо на устройстве).
//
// Примеры уведомлений:
// - "10 minutes remaining" (осталось 10 минут до лимита)
// - "Daily limit reached" (лимит достигнут)
// - "Bedtime starts in 15 minutes" (сон через 15 минут)

import Foundation
import UserNotifications

/// Сервис локальных уведомлений.
final class NotificationService {
    
    static let shared = NotificationService()
    
    private init() {}
    
    // MARK: - Permission (Запрос разрешения)
    
    /// Запрашивает у пользователя разрешение на показ уведомлений.
    ///
    /// iOS покажет системный диалог:
    /// "FamilyGuard would like to send you notifications"
    /// [Don't Allow] [Allow]
    func requestPermission() async -> Bool {
        do {
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .badge, .sound])
            
            if granted {
                print("✅ [NotificationService] Разрешение на уведомления получено")
            } else {
                print("❌ [NotificationService] Пользователь отказал в уведомлениях")
            }
            
            return granted
        } catch {
            print("❌ [NotificationService] Ошибка запроса: \(error)")
            return false
        }
    }
    
    // MARK: - Send Notifications
    
    /// Отправляет уведомление о приближении к лимиту.
    ///
    /// Вызывается из DeviceActivityMonitor Extension, когда
    /// eventWillReachThresholdWarning() срабатывает.
    func sendLimitWarning(limitName: String, minutesRemaining: Int) {
        let content = UNMutableNotificationContent()
        content.title = "⏰ \(limitName)"
        content.body = "\(minutesRemaining) minutes remaining"
        content.sound = .default
        
        let request = UNNotificationRequest(
            identifier: "limit-warning-\(limitName)",
            content: content,
            trigger: nil // nil = показать немедленно
        )
        
        UNUserNotificationCenter.current().add(request)
    }
    
    /// Отправляет уведомление о достижении лимита.
    func sendLimitReached(limitName: String) {
        let content = UNMutableNotificationContent()
        content.title = "🚫 Daily limit reached"
        content.body = "\(limitName) has been blocked for today."
        content.sound = .default
        
        let request = UNNotificationRequest(
            identifier: "limit-reached-\(limitName)",
            content: content,
            trigger: nil
        )
        
        UNUserNotificationCenter.current().add(request)
    }
    
    /// Отправляет уведомление о приближении расписания.
    func sendScheduleWarning(scheduleName: String, minutesBefore: Int) {
        let content = UNMutableNotificationContent()
        content.title = "📅 \(scheduleName)"
        content.body = "\(scheduleName) starts in \(minutesBefore) minutes"
        content.sound = .default
        
        let request = UNNotificationRequest(
            identifier: "schedule-warning-\(scheduleName)",
            content: content,
            trigger: nil
        )
        
        UNUserNotificationCenter.current().add(request)
    }
    
    /// Отправляет уведомление о начале расписания.
    func sendScheduleStarted(scheduleName: String) {
        let content = UNMutableNotificationContent()
        content.title = "🔒 \(scheduleName) Active"
        content.body = "Selected apps are now restricted."
        content.sound = .default
        
        let request = UNNotificationRequest(
            identifier: "schedule-started-\(scheduleName)",
            content: content,
            trigger: nil
        )
        
        UNUserNotificationCenter.current().add(request)
    }
}
