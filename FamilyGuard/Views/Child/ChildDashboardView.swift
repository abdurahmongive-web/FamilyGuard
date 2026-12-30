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
    
    @ObservedObject private var family = FamilyLink.shared
    @State private var limits: [AppLimit] = []
    @State private var schedules: [BlockSchedule] = []
    @State private var showEmergencyRecovery: Bool = false
    @State private var showQuickPasscode: Bool = false
    
    public init() {}
    
    @MainActor
    private var canShowQuickPasscodeButton: Bool {
        family.allowsLocalQuickAccess && parentalSettingsService.settings.isQuickPasscodeEnabled && SecurityService.shared.hasQuickPasscode
    }

    @MainActor
    private var localProfile: ChildProfile? {
        family.allowsRoleChange ? childProfileService.activeProfile : nil
    }

    @MainActor
    private var greetingTitle: String {
        if let name = localProfile?.name, !name.isEmpty {
            return localizationManager.tr("Привет, \(name)!", "Hi, \(name)!")
        }
        return localizationManager.tr("Отличного дня!", "Have a Great Day!")
    }
    
    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        Image(systemName: localProfile?.avatarSymbol ?? "face.smiling.fill")
                            .font(.largeTitle)
                            .foregroundColor(localProfile?.color.swiftUIColor ?? .blue)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(greetingTitle)
                                .font(.system(.title2, design: .rounded, weight: .bold))
                            if parentalSettingsService.settings.isHabitStreakEnabled {
                                Label(localizationManager.tr(
                                    "Дней без нарушений — \(streakService.streak.currentStreakDays)",
                                    "Clean streak · \(streakService.streak.currentStreakDays) d"
                                ), systemImage: "flame.fill")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 6)

                    FamilySummary(night: true) {
                        SummaryHeading(icon: "hourglass", title: timeCardHeader, value: timeHeadlineText)
                        if managedSettingsService.isStudyFocusActive {
                            Text(localizationManager.tr("Режим учёбы", "Study focus"))
                                .font(.subheadline.bold())
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(.white.opacity(0.16), in: Capsule())
                        }
                        Divider().overlay(.white.opacity(0.25))
                        Label(nextScheduleText, systemImage: "moon.stars.fill")
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    NavigationLink {
                        ChildQuestsView()
                    } label: {
                        destinationRow(icon: "star.fill", tint: .orange,
                                       title: localizationManager.tr("Мои задания", "My quests"),
                                       detail: localizationManager.tr("Выполняй задания и получай больше времени",
                                                                      "Complete quests to earn extra time"))
                    }
                    .accessibilityIdentifier("openChildQuests")
                    .buttonStyle(.plain)

                    NavigationLink {
                        FamilyLinkView(role: .child)
                    } label: {
                        destinationRow(icon: "link", tint: .blue,
                                       title: localizationManager.tr("Связь с опекуном", "Guardian connection"),
                                       detail: connectionText)
                    }
                    .accessibilityIdentifier("openChildConnection")
                    .buttonStyle(.plain)

                    if family.archive.recovery != nil {
                        Label(localizationManager.tr("Старая связь отключена. Подключите опекуна заново и создайте новый резервный код.",
                                                     "Previous link disconnected. Reconnect your guardian and create a new recovery code."),
                              systemImage: "shield")
                            .font(.subheadline)
                    }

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
                    
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .padding(.horizontal, 16)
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
    
    private var connectionText: String {
        if family.blocked { return localizationManager.tr("Проверьте связь", "Check connection") }
        guard let entry = family.archive.entries.first, entry.identity.role == .child else {
            return localizationManager.tr("Подключить этот iPhone", "Link this iPhone")
        }
        return entry.connected
            ? localizationManager.tr("iPhone привязан · Подробнее", "iPhone paired · View details")
            : localizationManager.tr("Завершить подключение", "Finish pairing")
    }

    private func destinationRow(icon: String, tint: Color, title: String, detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3.bold()).foregroundStyle(tint)
                .frame(width: 46, height: 46)
                .background(tint.opacity(0.13), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
        }
        .familyCard()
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
            return localizationManager.tr("Дневной лимит снят", "Daily limit lifted")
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
    private var nextScheduleText: String {
        let now = Date()
        let activeOrUpcoming = schedules.filter { $0.isEnabled && !$0.isExpiredOneTime(at: now) }
        guard !activeOrUpcoming.isEmpty else {
            return localizationManager.tr("Нет активных расписаний", "No active schedules")
        }
        
        let policy = AppGroupStorage.shared.restrictionPolicy
        let enforced = policy.activeSchedules(activeOrUpcoming)
        if enforced.count > 1 {
            let names = enforced.map(\.name).joined(separator: ", ")
            return localizationManager.tr("Действуют расписания: \(names)", "Active schedules: \(names)")
        }
        if let active = enforced.first {
            return localizationManager.tr(
                "Сейчас активно: \(active.name) (до \(active.formattedEndTime))",
                "Active now: \(active.name) (until \(active.formattedEndTime))"
            )
        }
        if policy.bedtimeSuspended && activeOrUpcoming.contains(where: { $0.isBedtime && $0.isCurrentlyActive(at: now) }) {
            return localizationManager.tr("Ночной режим пропущен", "Bedtime skipped tonight")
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
