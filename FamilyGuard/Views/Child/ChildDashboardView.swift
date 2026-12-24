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
    @EnvironmentObject private var childProfileService: ChildProfileService
    @ObservedObject private var streakService = HabitStreakService.shared
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
    @State private var limits: [AppLimit] = []
    @State private var schedules: [BlockSchedule] = []
    @State private var showEmergencyRecovery: Bool = false
    @State private var showQuickPasscode: Bool = false
    
    public init() {}
    
    @MainActor
    private var canShowQuickPasscodeButton: Bool {
        parentalSettingsService.settings.isQuickPasscodeEnabled && SecurityService.shared.hasQuickPasscode
    }

    @MainActor
    private var greetingTitle: String {
        if let name = childProfileService.activeProfile?.name, !name.isEmpty {
            return localizationManager.tr("Привет, \(name)!", "Hi, \(name)!")
        }
        return localizationManager.tr("Отличного дня!", "Have a Great Day!")
    }
    
    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    
                    // Верхний позитивный баннер
                    VStack(spacing: 12) {
                        Image(systemName: childProfileService.activeProfile?.avatarSymbol ?? "face.smiling.fill")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 72, height: 72)
                            .foregroundColor(childProfileService.activeProfile?.color.swiftUIColor ?? .green)
                            .padding(.top, 16)
                        
                        Text(greetingTitle)
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                        
                        Text(localizationManager.tr(
                            "FamilyGuard заботится о балансе твоего времени",
                            "FamilyGuard helps keep your screen time balanced"
                        ))
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        
                        if parentalSettingsService.settings.isHabitStreakEnabled {
                            HStack(spacing: 8) {
                                Image(systemName: "flame.fill")
                                    .foregroundColor(.orange)
                                Text(localizationManager.tr(
                                    "Серия без нарушений: \(streakService.streak.currentStreakDays) дн.",
                                    "Clean streak: \(streakService.streak.currentStreakDays) d"
                                ))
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
                    
                    NavigationLink {
                        FamilyLinkView(role: .child)
                    } label: {
                        Label(localizationManager.tr("Связь с опекуном", "Guardian connection"), systemImage: "link")
                    }
                    .buttonStyle(.bordered)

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
                                Text(localizationManager.tr("Заработай время!", "Earn Extra Time!"))
                                    .font(.subheadline)
                                    .fontWeight(.bold)
                                    .foregroundColor(.primary)
                                Text(localizationManager.tr("Выполняй задания от опекуна", "Complete quests from your guardian"))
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
                            Text(localizationManager.tr("Расписание", "Schedules"))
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
                        
                        Text(localizationManager.tr(
                            "Устройство находится под безопасной защитой опекуна.",
                            "This device is protected by your guardian."
                        ))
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
                            Text(localizationManager.tr(
                                "Экстренное восстановление (для опекуна)",
                                "Emergency Recovery (for Guardian)"
                            ))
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
            .navigationTitle(localizationManager.tr("Моё время", "My Screen Time"))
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
            .onChange(of: managedSettingsService.bonusTimeRemainingMinutes) { remaining in
                if remaining == 0 {
                    managedSettingsService.syncScheduleStoreAfterRuleChange()
                    limits = AppGroupStorage.shared.loadLimits()
                    schedules = AppGroupStorage.shared.loadSchedules()
                }
            }
            .onReceive(FamilyLink.shared.$archive) { _ in reloadData() }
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
        let now = Date()
        return schedules.filter { $0.isEnabled && !$0.isExpiredOneTime(at: now) }
    }
    
    @MainActor
    private var timeCardHeader: String {
        if managedSettingsService.isBlockNowActive {
            return localizationManager.tr("Мгновенная блокировка", "Instant Block")
        }
        if managedSettingsService.isDailyLimitSuspendedToday {
            return localizationManager.tr("Дневной лимит", "Daily Limit")
        }
        if managedSettingsService.bonusTimeRemainingMinutes > 0 {
            return localizationManager.tr("Бонусное время", "Bonus Time")
        }
        return localizationManager.tr("Дневной лимит", "Daily Limit")
    }
    
    @MainActor
    private var timeHeadlineText: String {
        if managedSettingsService.isBlockNowActive {
            return localizationManager.tr("Доступ закрыт", "Access Blocked")
        }
        if managedSettingsService.isDailyLimitSuspendedToday {
            return localizationManager.tr("Без лимита", "Unlimited Today")
        }
        if managedSettingsService.bonusTimeRemainingMinutes > 0 {
            return localizationManager.tr("+\(managedSettingsService.bonusTimeRemainingMinutes) мин", "+\(managedSettingsService.bonusTimeRemainingMinutes) min")
        }
        if managedSettingsService.isDailyLimitReachedToday {
            return localizationManager.tr("Лимит исчерпан", "Limit Reached")
        }
        if let primaryLimit = enabledLimits.min(by: { $0.minutesPerDay < $1.minutesPerDay }) {
            return formatMinutes(primaryLimit.minutesPerDay)
        }
        return localizationManager.tr("Не задан", "Not Set")
    }
    
    @MainActor
    private var statusBadge: (status: BadgeStatus, label: String) {
        if managedSettingsService.isBlockNowActive {
            return (.blocked, localizationManager.tr("Заблокировано", "Blocked"))
        }
        if managedSettingsService.isDailyLimitSuspendedToday {
            return (.secure, localizationManager.tr("Снят на сегодня", "Lifted Today"))
        }
        if managedSettingsService.bonusTimeRemainingMinutes > 0 {
            return (.active, localizationManager.tr("Бонус активен", "Bonus Active"))
        }
        if managedSettingsService.isDailyLimitReachedToday {
            return (.blocked, localizationManager.tr("Лимит достигнут", "Limit Reached"))
        }
        if managedSettingsService.isStudyFocusActive {
            return (.active, localizationManager.tr("Режим учёбы", "Study Focus"))
        }
        if enabledLimits.isEmpty {
            return (.idle, localizationManager.tr("Без ограничений", "No Limits"))
        }
        return (.secure, localizationManager.tr("В норме", "Safe & Sound"))
    }
    
    @MainActor
    private var progressValue: Double {
        if managedSettingsService.isBlockNowActive || managedSettingsService.isDailyLimitReachedToday {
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
    
    @MainActor
    private var progressColor: Color {
        if managedSettingsService.isBlockNowActive || managedSettingsService.isDailyLimitReachedToday {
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
    
    @MainActor
    private var nextScheduleText: String {
        let now = Date()
        let activeOrUpcoming = schedules.filter { $0.isEnabled && !$0.isExpiredOneTime(at: now) }
        guard !activeOrUpcoming.isEmpty else {
            return localizationManager.tr("Нет активных расписаний", "No active schedules")
        }
        
        if let active = activeOrUpcoming.first(where: { $0.isCurrentlyActive(at: now) }) {
            if active.isBedtime && managedSettingsService.isBedtimeSuspendedTonight {
                return localizationManager.tr(
                    "\(active.name): разрешено на эту ночь",
                    "\(active.name): allowed tonight"
                )
            }
            return localizationManager.tr(
                "Сейчас активно: \(active.name) (до \(active.formattedEndTime))",
                "Active now: \(active.name) (until \(active.formattedEndTime))"
            )
        }
        
        let upcomingCandidates = activeOrUpcoming.compactMap { schedule -> (schedule: BlockSchedule, startDate: Date)? in
            guard let startDate = schedule.nextStartDate(after: now) else { return nil }
            return (schedule, startDate)
        }
        
        if let next = upcomingCandidates.min(by: { $0.startDate < $1.startDate })?.schedule {
            return localizationManager.tr(
                "Далее: \(next.name) в \(next.formattedStartTime)",
                "Next: \(next.name) at \(next.formattedStartTime)"
            )
        }
        return localizationManager.tr("Нет активных расписаний", "No active schedules")
    }
    
    @MainActor
    private func reloadData() {
        managedSettingsService.refreshFromStorage()
        limits = AppGroupStorage.shared.loadLimits()
        schedules = AppGroupStorage.shared.loadSchedules()
        parentalSettingsService.refreshFromStorage()
        childProfileService.refreshFromStorage()
    }
    
    @MainActor
    private func formatMinutes(_ totalMinutes: Int) -> String {
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 && minutes > 0 {
            return localizationManager.tr("\(hours) ч \(minutes) мин", "\(hours)h \(minutes)m")
        } else if hours > 0 {
            return localizationManager.tr("\(hours) ч", "\(hours)h")
        } else {
            return localizationManager.tr("\(minutes) мин", "\(minutes)m")
        }
    }
}
