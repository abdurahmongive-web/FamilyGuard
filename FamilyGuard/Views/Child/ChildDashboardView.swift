// ChildDashboardView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Дружелюбный экран для ребёнка.
// Отображает реальное состояние лимитов, бонусного времени, ближайшего расписания и серии привычек.
// Также содержит экстренную кнопку разблокировки на случай, если опекун потерял свой телефон.

import SwiftUI

public struct ChildDashboardView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var managedSettingsService: ManagedSettingsService
    @EnvironmentObject private var parentalSettingsService: ParentalSettingsService
    @ObservedObject private var streakService = HabitStreakService.shared
    
    @State private var limits: [AppLimit] = []
    @State private var schedules: [BlockSchedule] = []
    @State private var isDailyLimitReached: Bool = false
    @State private var showEmergencyRecovery: Bool = false
    @State private var showQuickPasscode: Bool = false
    
    public init() {}
    
    private var canShowQuickPasscodeButton: Bool {
        parentalSettingsService.settings.isQuickPasscodeEnabled && SecurityService.shared.hasQuickPasscode
    }
    
    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    
                    // Верхний позитивный баннер
                    VStack(spacing: 12) {
                        Image(systemName: "face.smiling.fill")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 72, height: 72)
                            .foregroundColor(.green)
                            .padding(.top, 16)
                        
                        Text("Отличного дня!")
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                        
                        Text("FamilyGuard заботится о балансе твоего времени")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        
                        if parentalSettingsService.settings.isHabitStreakEnabled {
                            HStack(spacing: 8) {
                                Image(systemName: "flame.fill")
                                    .foregroundColor(.orange)
                                Text("Серия без нарушений: \(streakService.streak.currentStreakDays) дн.")
                                    .font(.subheadline)
                                    .fontWeight(.bold)
                                    .foregroundColor(.orange)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Color.orange.opacity(0.12))
                            .cornerRadius(12)
                        }
                    }
                    
                    // Переход к квестам
                    NavigationLink(destination: ChildQuestsView()) {
                        HStack(spacing: 14) {
                            ZStack {
                                Circle()
                                    .fill(Color.yellow.opacity(0.15))
                                    .frame(width: 44, height: 44)
                                Image(systemName: "star.circle.fill")
                                    .foregroundColor(.yellow)
                                    .font(.title2)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Заработай время!")
                                    .font(.subheadline)
                                    .fontWeight(.bold)
                                    .foregroundColor(.primary)
                                Text("Выполняй задания от опекуна")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(14)
                        .background(Color(uiColor: .secondarySystemGroupedBackground))
                        .cornerRadius(16)
                    }
                    .buttonStyle(PlainButtonStyle())
                    
                    // Карточка доступного времени / реального статуса лимитов
                    VStack(spacing: 12) {
                        HStack {
                            Image(systemName: "hourglass")
                                .foregroundColor(.blue)
                            Text(timeCardHeader)
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            Spacer()
                        }
                        
                        HStack(alignment: .lastTextBaseline) {
                            Text(timeHeadlineText)
                                .font(.system(size: 30, weight: .bold, design: .rounded))
                                .foregroundColor(.primary)
                            
                            Spacer()
                            
                            StatusBadgeView(status: statusBadge.status, label: statusBadge.label)
                        }
                        
                        ProgressView(value: progressValue)
                            .tint(progressColor)
                    }
                    .padding(20)
                    .background(Color(uiColor: .secondarySystemGroupedBackground))
                    .cornerRadius(20)
                    .shadow(color: Color.black.opacity(0.04), radius: 8, x: 0, y: 4)
                    
                    // Карточка ближайшего расписания
                    HStack(spacing: 16) {
                        ZStack {
                            Circle()
                                .fill(Color.indigo.opacity(0.12))
                                .frame(width: 50, height: 50)
                            Image(systemName: "moon.stars.fill")
                                .foregroundColor(.indigo)
                                .font(.title3)
                        }
                        
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Расписание")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                            Text(nextScheduleText)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        
                        Spacer()
                    }
                    .padding(16)
                    .background(Color(uiColor: .secondarySystemGroupedBackground))
                    .cornerRadius(16)
                    
                    // Информационный блок безопасности
                    HStack(spacing: 12) {
                        Image(systemName: "shield.checkmark.fill")
                            .foregroundColor(.green)
                        
                        Text("Устройство находится под безопасной защитой опекуна.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        
                        Spacer()
                    }
                    .padding(14)
                    .background(Color.green.opacity(0.08))
                    .cornerRadius(12)
                    
                    // Кнопка экстренного восстановления
                    Button(action: {
                        showEmergencyRecovery = true
                    }) {
                        HStack {
                            Image(systemName: "key.fill")
                                .font(.caption)
                            Text("Экстренное восстановление (для опекуна)")
                                .font(.caption)
                        }
                        .foregroundColor(.secondary)
                        .padding(.top, 10)
                    }
                    
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Моё время")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if canShowQuickPasscodeButton {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(action: { showQuickPasscode = true }) {
                            Image(systemName: "key.horizontal")
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .onAppear {
                reloadData()
            }
            .onChange(of: scenePhase) { newPhase in
                if newPhase == .active {
                    reloadData()
                }
            }
            .sheet(isPresented: $showQuickPasscode, onDismiss: reloadData) {
                QuickPasscodeModalView()
            }
            .sheet(isPresented: $showEmergencyRecovery, onDismiss: reloadData) {
                EmergencyRecoveryView()
            }
        }
    }
    
    // MARK: - Computed Real State
    
    private var enabledLimits: [AppLimit] {
        limits.filter { $0.isEnabled }
    }
    
    private var enabledSchedules: [BlockSchedule] {
        schedules.filter { $0.isEnabled }
    }
    
    private var timeCardHeader: String {
        if managedSettingsService.bonusTimeRemainingMinutes > 0 {
            return "Бонусное время"
        }
        return "Дневной лимит"
    }
    
    private var timeHeadlineText: String {
        if managedSettingsService.isBlockNowActive {
            return "Доступ закрыт"
        }
        if managedSettingsService.isDailyLimitSuspendedToday {
            return "Без лимита"
        }
        if managedSettingsService.bonusTimeRemainingMinutes > 0 {
            return "+\(managedSettingsService.bonusTimeRemainingMinutes) мин"
        }
        if isDailyLimitReached {
            return "Лимит исчерпан"
        }
        if let primaryLimit = enabledLimits.min(by: { $0.minutesPerDay < $1.minutesPerDay }) {
            return formatMinutes(primaryLimit.minutesPerDay)
        }
        return "Не задан"
    }
    
    private var statusBadge: (status: BadgeStatus, label: String) {
        if managedSettingsService.isBlockNowActive {
            return (.blocked, "Заблокировано")
        }
        if managedSettingsService.isDailyLimitSuspendedToday {
            return (.secure, "Снят на сегодня")
        }
        if managedSettingsService.bonusTimeRemainingMinutes > 0 {
            return (.active, "Бонус активен")
        }
        if isDailyLimitReached {
            return (.blocked, "Лимит достигнут")
        }
        if managedSettingsService.isStudyFocusActive {
            return (.active, "Режим учёбы")
        }
        if enabledLimits.isEmpty {
            return (.idle, "Без ограничений")
        }
        return (.secure, "В норме")
    }
    
    private var progressValue: Double {
        if managedSettingsService.isBlockNowActive || isDailyLimitReached {
            return 0.0
        }
        if managedSettingsService.isDailyLimitSuspendedToday || enabledLimits.isEmpty {
            return 1.0
        }
        if managedSettingsService.bonusTimeRemainingMinutes > 0 {
            return min(Double(managedSettingsService.bonusTimeRemainingMinutes) / 60.0, 1.0)
        }
        return 1.0
    }
    
    private var progressColor: Color {
        if managedSettingsService.isBlockNowActive || isDailyLimitReached {
            return .red
        }
        if managedSettingsService.isDailyLimitSuspendedToday {
            return .green
        }
        if managedSettingsService.bonusTimeRemainingMinutes > 0 {
            return .orange
        }
        return .blue
    }
    
    private var nextScheduleText: String {
        guard !enabledSchedules.isEmpty else {
            return "Нет активных расписаний"
        }
        
        let now = Date()
        if let active = enabledSchedules.first(where: { $0.isCurrentlyActive(at: now) }) {
            if active.isBedtime && managedSettingsService.isBedtimeSuspendedTonight {
                return "\(active.name): разрешено на эту ночь"
            }
            return "Сейчас активно: \(active.name) (до \(active.formattedEndTime))"
        }
        
        let calendar = Calendar.current
        let currentTotal = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        
        let upcoming = enabledSchedules.min { lhs, rhs in
            let lhsStart = lhs.startHour * 60 + lhs.startMinute
            let rhsStart = rhs.startHour * 60 + rhs.startMinute
            let lhsDelta = (lhsStart - currentTotal + 1440) % 1440
            let rhsDelta = (rhsStart - currentTotal + 1440) % 1440
            return lhsDelta < rhsDelta
        }
        
        if let next = upcoming {
            return "Далее: \(next.name) в \(next.formattedStartTime)"
        }
        return "Нет активных расписаний"
    }
    
    private func reloadData() {
        limits = AppGroupStorage.shared.loadLimits()
        schedules = AppGroupStorage.shared.loadSchedules()
        isDailyLimitReached = AppGroupStorage.shared.isDailyLimitReachedToday()
        managedSettingsService.refreshFromStorage()
        parentalSettingsService.refreshFromStorage()
    }
    
    private func formatMinutes(_ totalMinutes: Int) -> String {
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 && minutes > 0 {
            return "\(hours) ч \(minutes) мин"
        } else if hours > 0 {
            return "\(hours) ч"
        } else {
            return "\(minutes) мин"
        }
    }
}
