// ParentDashboardView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Главная панель управления Опекуна.
// Включает:
// 1. Мгновенную блокировку (Block Now / All Access Blocked) с проверкой выбора
// 2. Кнопку продления времени (+15м, +30м, +1ч, +2-3ч, Снять лимит)
// 3. Тумблер пропуска ночного режима на сегодня
// 4. Управление приложениями, лимитами, расписаниями, статистикой и опциями безопасности

import SwiftUI
import FamilyControls

public struct ParentDashboardView: View {
    @EnvironmentObject private var familyControlsService: FamilyControlsService
    @EnvironmentObject private var managedSettingsService: ManagedSettingsService
    @EnvironmentObject private var childProfileService: ChildProfileService
    @EnvironmentObject private var subscriptionService: SubscriptionService
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
    @State private var showAppPicker = false
    @State private var showExtraTimeSheet = false
    @State private var showPaywall = false
    @State private var showEmptySelectionAlert = false
    @State private var showProtectionUnavailableAlert = false
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    
                    Button(localizationManager.tr("Управлять iPhone ребёнка", "Manage a child’s iPhone")) {
                        UserDefaults.standard.set(true, forKey: "guardianRemoteMode")
                    }
                    .buttonStyle(.borderedProminent)
                    Text(localizationManager.tr("Правила ниже действуют на этом iPhone", "The controls below apply to this iPhone"))
                        .font(.caption)

                    // 0. Карточка активного профиля ребёнка
                    NavigationLink(destination: ChildProfilesView()) {
                        ActiveChildProfileCard(
                            profile: childProfileService.activeProfile,
                            profileCount: childProfileService.profiles.count,
                            isPro: childProfileService.isProUnlocked,
                            localizationManager: localizationManager
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
                    
                    // 1. Верхний интерактивный баннер блокировки
                    BlockControlCard(
                        isBlocked: managedSettingsService.isBlockNowActive,
                        isLimitSuspended: managedSettingsService.isDailyLimitSuspendedToday,
                        bonusMinutes: managedSettingsService.bonusTimeRemainingMinutes,
                        localizationManager: localizationManager,
                        onToggleBlock: {
                            if managedSettingsService.isBlockNowActive {
                                managedSettingsService.unblock()
                            } else if familyControlsService.hasSelection {
                                if !managedSettingsService.blockNow(selection: familyControlsService.activitySelection) {
                                    showProtectionUnavailableAlert = true
                                }
                            } else {
                                showEmptySelectionAlert = true
                            }
                        },
                        onGrantExtraTime: {
                            showExtraTimeSheet = true
                        }
                    )
                    
                    // 2. Блок разрешения играть ночью на сегодня
                    NightModeOverrideCard(
                        isSuspended: managedSettingsService.isBedtimeSuspendedTonight,
                        localizationManager: localizationManager,
                        onToggle: {
                            managedSettingsService.toggleBedtimeForTonight()
                        }
                    )
                    
                    // 3. Секция контролируемых приложений
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(localizationManager.tr("Выбранные приложения", "Selected Apps"))
                                .font(.headline)
                            Text(selectionSummaryText)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(localizationManager.tr("Настроить", "Configure")) {
                            showAppPicker = true
                        }
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundColor(.blue)
                    }
                    .padding(16)
                    .background(Color(uiColor: .secondarySystemGroupedBackground))
                    .cornerRadius(16)
                    
                    // 4. Меню настроек
                    VStack(spacing: 12) {
                        NavigationLink(destination: LimitListView()) {
                            ActionRow(
                                icon: "clock.badge.exclamationmark.fill",
                                color: .orange,
                                title: localizationManager.tr("Дневные лимиты", "Daily Limits"),
                                subtitle: localizationManager.tr("Порог времени на день", "Daily screen time thresholds")
                            )
                        }
                        
                        NavigationLink(destination: ScheduleListView()) {
                            ActionRow(
                                icon: "calendar.badge.clock",
                                color: .indigo,
                                title: localizationManager.tr("Расписания", "Schedules"),
                                subtitle: localizationManager.tr("Сон, школа, уроки", "Bedtime, school, homework")
                            )
                        }
                        
                        NavigationLink(destination: StatisticsView()) {
                            ActionRow(
                                icon: "chart.bar.xaxis",
                                color: .blue,
                                title: localizationManager.tr("Статистика и правила", "Statistics & Rules"),
                                subtitle: localizationManager.tr("Активные лимиты и отчёты", "Active limits and reports")
                            )
                        }
                        
                        NavigationLink(destination: ParentRewardsDashboardView()) {
                            ActionRow(
                                icon: "trophy.fill",
                                color: .yellow,
                                title: localizationManager.tr("Задания и награды", "Quests & Rewards"),
                                subtitle: localizationManager.tr("Назначить условие и минуты", "Set tasks and bonus minutes")
                            )
                        }
                        
                        NavigationLink(destination: OptionalFeaturesSettingsView()) {
                            ActionRow(
                                icon: "slider.horizontal.3",
                                color: .purple,
                                title: localizationManager.tr("Безопасность и опции", "Security & Options"),
                                subtitle: localizationManager.tr("PIN-коды, Мастер-PIN, фокус, серии", "PINs, Master PIN, focus, streaks")
                            )
                        }
                        
                        // Тумблер защиты от удаления
                        HStack {
                            ZStack {
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(Color.green.opacity(0.12))
                                    .frame(width: 36, height: 36)
                                Image(systemName: "lock.shield.fill")
                                    .foregroundColor(.green)
                            }
                            
                            VStack(alignment: .leading, spacing: 2) {
                                Text(localizationManager.tr("Защита от удаления", "Anti-Removal Protection"))
                                    .font(.subheadline)
                                    .fontWeight(.medium)
                                Text(localizationManager.tr(
                                    "Ребёнок не сможет удалить FamilyGuard",
                                    "Prevents child from removing FamilyGuard"
                                ))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            
                            Spacer()
                            
                            Toggle("", isOn: Binding(
                                get: { managedSettingsService.isChildProtectionActive },
                                set: { enabled in
                                    if enabled {
                                        managedSettingsService.enableChildProtection()
                                        if !managedSettingsService.isChildProtectionActive {
                                            showProtectionUnavailableAlert = true
                                        }
                                    } else {
                                        managedSettingsService.disableChildProtection()
                                    }
                                }
                            ))
                            .labelsHidden()
                        }
                        .padding(14)
                        .background(Color(uiColor: .secondarySystemGroupedBackground))
                        .cornerRadius(14)
                    }
                    
                    if !subscriptionService.isPro && !childProfileService.isProUnlocked {
                        BannerView {
                            showPaywall = true
                        }
                        .padding(.top, 6)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(localizationManager.tr("Панель Опекуна", "Guardian Dashboard"))
            .sheet(isPresented: $showAppPicker, onDismiss: {
                familyControlsService.updateSelection(familyControlsService.activitySelection)
            }) {
                NavigationStack {
                    AppPickerView(selection: $familyControlsService.activitySelection)
                        .navigationTitle(localizationManager.tr("Выбор приложений", "Select Apps"))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button(localizationManager.tr("Готово", "Done")) {
                                    showAppPicker = false
                                }
                                .fontWeight(.semibold)
                            }
                        }
                }
            }
            .sheet(isPresented: $showExtraTimeSheet) {
                GrantExtraTimeSheet()
            }
            .sheet(isPresented: $showPaywall) {
                PaywallView()
            }
            .alert(localizationManager.tr("Выберите приложения", "Select Apps"), isPresented: $showEmptySelectionAlert) {
                Button(localizationManager.tr("Выбрать", "Select")) {
                    showAppPicker = true
                }
                Button(localizationManager.tr("Отмена", "Cancel"), role: .cancel) { }
            } message: {
                Text(localizationManager.tr(
                    "Чтобы активировать мгновенную блокировку, сначала выберите хотя бы одно приложение, категорию или сайт.",
                    "To enable instant block, select at least one app, category, or website first."
                ))
            }
            .alert(localizationManager.tr("Защита недоступна", "Protection unavailable"), isPresented: $showProtectionUnavailableAlert) {
                Button(localizationManager.tr("ОК", "OK"), role: .cancel) { }
            } message: {
                Text(localizationManager.tr(
                    "Проверьте разрешение Screen Time, подпись приложения и доступ к App Groups.",
                    "Check Screen Time authorization, app signing, and App Groups access."
                ))
            }
        }
    }
    
    @MainActor
    private var selectionSummaryText: String {
        let apps = familyControlsService.activitySelection.applicationTokens.count
        let cats = familyControlsService.activitySelection.categoryTokens.count
        let webs = familyControlsService.activitySelection.webDomainTokens.count
        return localizationManager.tr(
            "\(apps) приложений, \(cats) категорий, \(webs) сайтов",
            "\(apps) apps, \(cats) categories, \(webs) websites"
        )
    }
}

private struct BlockControlCard: View {
    let isBlocked: Bool
    let isLimitSuspended: Bool
    let bonusMinutes: Int
    @ObservedObject var localizationManager: LocalizationManager
    let onToggleBlock: () -> Void
    let onGrantExtraTime: () -> Void
    
    @MainActor
    private var statusTitle: String {
        if isBlocked { return localizationManager.tr("ДОСТУП ЗАБЛОКИРОВАН", "ALL ACCESS BLOCKED") }
        if isLimitSuspended { return localizationManager.tr("ЛИМИТ СНЯТ НА СЕГОДНЯ", "LIMIT LIFTED TODAY") }
        if bonusMinutes > 0 { return localizationManager.tr("БОНУСНОЕ ВРЕМЯ: +\(bonusMinutes) МИН", "BONUS TIME: +\(bonusMinutes) MIN") }
        return localizationManager.tr("ДОСТУП РАЗРЕШЁН", "ACCESS GRANTED")
    }
    
    private var statusColor: Color {
        if isBlocked { return .red }
        if isLimitSuspended || bonusMinutes > 0 { return .green }
        return .blue
    }
    
    var body: some View {
        VStack(spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(statusTitle)
                        .font(.caption)
                        .fontWeight(.bold)
                        .foregroundColor(statusColor)
                    
                    Text(isBlocked
                         ? localizationManager.tr("Устройство заблокировано", "Device is blocked")
                         : localizationManager.tr("Приложения активны", "Apps are active"))
                        .font(.title3)
                        .fontWeight(.bold)
                }
                
                Spacer()
                
                Image(systemName: isBlocked ? "lock.fill" : "lock.open.fill")
                    .font(.title)
                    .foregroundColor(isBlocked ? .red : .blue)
            }
            
            HStack(spacing: 12) {
                Button(action: onToggleBlock) {
                    Text(isBlocked
                         ? localizationManager.tr("Разблокировать", "Unblock")
                         : localizationManager.tr("Заблокировать сейчас", "Block Now"))
                        .font(.subheadline)
                        .fontWeight(.bold)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(isBlocked ? Color.red : Color.blue)
                        .cornerRadius(12)
                }
                
                Button(action: onGrantExtraTime) {
                    HStack(spacing: 4) {
                        Image(systemName: "plus.circle.fill")
                        Text(localizationManager.tr("Продлить", "Grant Time"))
                    }
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundColor(.orange)
                    .frame(width: 120, height: 44)
                    .background(Color.orange.opacity(0.12))
                    .cornerRadius(12)
                }
            }
        }
        .padding(18)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(18)
        .shadow(color: Color.black.opacity(0.04), radius: 8, x: 0, y: 4)
    }
}

private struct NightModeOverrideCard: View {
    let isSuspended: Bool
    @ObservedObject var localizationManager: LocalizationManager
    let onToggle: () -> Void
    
    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill((isSuspended ? Color.green : Color.indigo).opacity(0.12))
                    .frame(width: 44, height: 44)
                Image(systemName: isSuspended ? "moon.fill" : "moon.zzz.fill")
                    .foregroundColor(isSuspended ? .green : .indigo)
                    .font(.title3)
            }
            
            VStack(alignment: .leading, spacing: 2) {
                Text(isSuspended
                     ? localizationManager.tr("Разрешено играть ночью", "Allowed to Play Tonight")
                     : localizationManager.tr("Ночной режим сегодня", "Night Mode Tonight"))
                    .font(.subheadline)
                    .fontWeight(.semibold)
                
                Text(isSuspended
                     ? localizationManager.tr("Сон отключён только на эту ночь", "Bedtime disabled for tonight only")
                     : localizationManager.tr("Блокировка включится по расписанию", "Schedule will block on time"))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            
            Spacer()
            
            Button(action: onToggle) {
                Text(isSuspended
                     ? localizationManager.tr("Включить сон", "Enable Bedtime")
                     : localizationManager.tr("Разрешить", "Allow"))
                    .font(.caption)
                    .fontWeight(.bold)
                    .foregroundColor(isSuspended ? .red : .indigo)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background((isSuspended ? Color.red : Color.indigo).opacity(0.12))
                    .cornerRadius(10)
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(16)
    }
}

private struct ActionRow: View {
    let icon: String
    let color: Color
    let title: String
    let subtitle: String
    
    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(color.opacity(0.12))
                    .frame(width: 36, height: 36)
                Image(systemName: icon)
                    .foregroundColor(color)
            }
            
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .foregroundColor(.primary)
                Text(subtitle)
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
        .cornerRadius(14)
    }
}

private struct ActiveChildProfileCard: View {
    let profile: ChildProfile?
    let profileCount: Int
    let isPro: Bool
    @ObservedObject var localizationManager: LocalizationManager

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill((profile?.color.swiftUIColor ?? .blue).opacity(0.15))
                    .frame(width: 46, height: 46)
                Image(systemName: profile?.avatarSymbol ?? "face.smiling.fill")
                    .font(.title3)
                    .foregroundColor(profile?.color.swiftUIColor ?? .blue)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(profile?.name ?? localizationManager.tr("Ребёнок 1", "Child 1"))
                        .font(.headline)
                        .foregroundColor(.primary)

                    if let age = profile?.age {
                        Text("• \(age)")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                }

                Text(isPro
                     ? localizationManager.tr("Профили детей: \(profileCount) (Pro)", "Child profiles: \(profileCount) (Pro)")
                     : localizationManager.tr("Профили: \(profileCount) из \(ChildProfileService.freeChildLimit) • Нажмите для настройки", "Profiles: \(profileCount) of \(ChildProfileService.freeChildLimit) • Tap to manage"))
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
}
