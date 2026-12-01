// HabitStreakService.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Сервис подсчёта серии хороших привычек ребёнка (Streak).
// Если ребёнок провёл день без нарушений, серия растёт,
// а в конце недели он получает бейдж и бонусное время.

import Foundation
import Combine

@MainActor
public final class HabitStreakService: ObservableObject {
    
    public static let shared = HabitStreakService()
    
    private let storageKey = "familyguard.habitStreak"
    
    @Published public var streak: HabitStreak = HabitStreak()
    
    private init() {
        loadStreak()
    }
    
    public func recordCleanDay() {
        let calendar = Calendar.current
        if let lastDate = streak.lastRecordedDate {
            if calendar.isDateInToday(lastDate) {
                return
            }
            if calendar.isDateInYesterday(lastDate) {
                streak.currentStreakDays += 1
            } else {
                streak.currentStreakDays = 1
            }
        } else {
            streak.currentStreakDays = 1
        }
        
        if streak.currentStreakDays > streak.bestStreakDays {
            streak.bestStreakDays = streak.currentStreakDays
        }
        streak.lastRecordedDate = Date()
        
        // Открытие бейджей
        if streak.currentStreakDays >= 1 && !streak.unlockedBadges.contains("first_step") {
            streak.unlockedBadges.append("first_step")
        }
        if streak.currentStreakDays >= 3 && !streak.unlockedBadges.contains("three_days") {
            streak.unlockedBadges.append("three_days")
        }
        if streak.currentStreakDays >= 7 && !streak.unlockedBadges.contains("week_champion") {
            streak.unlockedBadges.append("week_champion")
        }
        saveStreak()
        print("🔥 [HabitStreakService] Серия увеличена: \(streak.currentStreakDays) дней!")
    }
    
    public func resetStreak() {
        streak.currentStreakDays = 0
        streak.lastRecordedDate = nil
        saveStreak()
    }
    
    private func saveStreak() {
        if let data = try? JSONEncoder().encode(streak) {
            AppGroupStorage.shared.saveHabitStreakData(data)
        }
    }
    
    private func loadStreak() {
        guard let data = AppGroupStorage.shared.loadHabitStreakData() ?? UserDefaults.standard.data(forKey: storageKey),
              let loaded = try? JSONDecoder().decode(HabitStreak.self, from: data) else {
            return
        }
        self.streak = loaded
    }
}
