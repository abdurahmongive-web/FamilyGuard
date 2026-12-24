// OptionalFeaturesSettingsView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Экран настроек безопасности и дополнительных опций опекуна:
// 1. Режим фокуса на учёбе (управляет studyFocusStore)
// 2. Быстрый 4-значный код на телефоне ребёнка (хранится в Keychain)
// 3. Серия хороших привычек (Streak)
// 4. PIN-код входа в Панель Опекуна (Keychain)
// 5. Экстренное восстановление: Мастер-PIN + Recovery Key (Keychain)
// 6. Язык и сброс роли

import SwiftUI
import UIKit
import StoreKit

public struct OptionalFeaturesSettingsView: View {
    @EnvironmentObject private var parentalSettingsService: ParentalSettingsService
    @EnvironmentObject private var familyControlsService: FamilyControlsService
    @EnvironmentObject private var subscriptionService: SubscriptionService
    @EnvironmentObject private var appState: AppState
    
    @ObservedObject private var streakService = HabitStreakService.shared
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
    @State private var action: GuardianSetting?
    @State private var showEmergencySetup = false
    @State private var showPaywall = false
    @State private var showOfferCodeSheet = false
    @State private var showNoSelectionAlert = false
    @State private var hasQuickPasscode: Bool = SecurityService.shared.hasQuickPasscode
    @State private var isRecoveryConfigured: Bool = EmergencyRecoveryService.shared.isRecoveryConfigured
    
    public init() {}
    
    public var body: some View {
        Form {
                    // Опция 1: Режим учёбы
            Section(
                header: Text(localizationManager.tr("Опция 1: Учёба и фокус", "Option 1: Study & Focus")),
                footer: Text(localizationManager.tr(
                    "Ограничивает выбранные развлекательные приложения и сайты на время учёбы.",
                    "Restricts selected entertainment apps and websites during study time."
                ))
            ) {
                Toggle(localizationManager.tr("Режим фокуса на учёбе", "Study Focus Mode"), isOn: Binding(
                    get: { parentalSettingsService.settings.isStudyFocusEnabled },
                    set: { enabled in
                        if enabled && !familyControlsService.hasSelection {
                            showNoSelectionAlert = true
                        } else {
                            parentalSettingsService.setStudyFocusEnabled(enabled)
                        }
                    }
                ))
            }
            
            // Опция 2: Быстрый 4-значный код на телефоне ребёнка
            Section(
                header: Text(localizationManager.tr("Опция 2: Быстрый код на детском устройстве", "Option 2: Quick Passcode on Child Device")),
                footer: Text(localizationManager.tr(
                    "Позволяет опекуну ввести заданный 4-значный код прямо на телефоне ребёнка для быстрой выдачи времени.",
                    "Allows the guardian to enter a 4-digit passcode on the child's phone to quickly grant extra time."
                ))
            ) {
                Toggle(localizationManager.tr("Включить быстрый код", "Enable Quick Passcode"), isOn: Binding(
                    get: { parentalSettingsService.settings.isQuickPasscodeEnabled },
                    set: { enabled in
                        action = enabled && !hasQuickPasscode ? .quick : (enabled ? .enableQuick : .disableQuick)
                    }
                ))
                
                Button(hasQuickPasscode
                       ? localizationManager.tr("Изменить 4-значный код", "Change 4-Digit Code")
                       : localizationManager.tr("Задать 4-значный код", "Set 4-Digit Code")) {
                    action = .quick
                }
            }
            
            // Опция 3: Серия привычек (Streak)
            Section(
                header: Text(localizationManager.tr("Опция 3: Серия привычек (Streak)", "Option 3: Habit Streak")),
                footer: Text(localizationManager.tr(
                    "Считает дни без нарушений, мотивирует ребёнка и открывает бейджи за дисциплину.",
                    "Tracks clean days without rule violations and motivates the child with badges."
                ))
            ) {
                Toggle(localizationManager.tr("Счётчик хороших привычек", "Habit Streak Counter"), isOn: Binding(
                    get: { parentalSettingsService.settings.isHabitStreakEnabled },
                    set: { parentalSettingsService.setHabitStreakEnabled($0) }
                ))
                
                if parentalSettingsService.settings.isHabitStreakEnabled {
                    HStack {
                        Text(localizationManager.tr("Текущая серия", "Current Streak"))
                        Spacer()
                        Text(localizationManager.tr(
                            "\(streakService.streak.currentStreakDays) дн. (рекорд: \(streakService.streak.bestStreakDays))",
                            "\(streakService.streak.currentStreakDays) d (best: \(streakService.streak.bestStreakDays))"
                        ))
                            .foregroundColor(.secondary)
                    }
                    
                    Button(localizationManager.tr("Засчитать сегодняшний день (+1)", "Record Clean Day (+1)")) {
                        streakService.recordCleanDay()
                    }
                    
                    Button(localizationManager.tr("Сбросить серию", "Reset Streak"), role: .destructive) {
                        streakService.resetStreak()
                    }
                }
            }
            
            // Безопасность опекуна: PIN и экстренное восстановление
            Section(
                header: Text(localizationManager.tr("Безопасность и восстановление", "Security & Recovery")),
                footer: Text(localizationManager.tr(
                    "Все PIN-коды и ключи восстановления хэшируются с солью и хранятся в системном Keychain.",
                    "All PIN codes and recovery keys are salted, hashed, and stored in the system Keychain."
                ))
            ) {
                Button(localizationManager.tr("Изменить PIN опекуна", "Change guardian PIN")) {
                    action = .parent
                }
                Button(localizationManager.tr("Отключить вход по биометрии", "Disable biometric login")) {
                    action = .disableBiometrics
                }

                HStack {
                    Text(localizationManager.tr("Экстренный Мастер-PIN", "Emergency Master PIN"))
                    Spacer()
                    Text(isRecoveryConfigured
                         ? localizationManager.tr("Настроен", "Configured")
                         : localizationManager.tr("Не настроен", "Not Configured"))
                        .font(.caption)
                        .foregroundColor(isRecoveryConfigured ? .green : .orange)
                }
                
                Button(isRecoveryConfigured
                       ? localizationManager.tr("Обновить Мастер-PIN и ключ", "Update Master PIN & Key")
                       : localizationManager.tr("Настроить экстренное восстановление", "Set Up Emergency Recovery")) {
                    showEmergencySetup = true
                }
            }
            
            // Подписка и промокоды
            Section(
                header: Text(localizationManager.tr("Подписка и промокоды", "Subscription & Offer Codes")),
                footer: Text(localizationManager.tr(
                    "FamilyGuard Pro ($4.99/мес) открывает 2+ детей и отключает рекламу. Промокоды (Offer Codes) активируются через Apple.",
                    "FamilyGuard Pro ($4.99/mo) unlocks 2+ children and removes ads. Offer codes redeem through Apple."
                ))
            ) {
                HStack {
                    Text(localizationManager.tr("Текущий тариф", "Current Plan"))
                    Spacer()
                    Text(subscriptionService.planLabel)
                        .font(.caption.bold())
                        .foregroundColor(subscriptionService.isPro ? .green : .secondary)
                }

                Button(subscriptionService.isPro
                       ? localizationManager.tr("Управление подпиской Pro", "Manage Pro Plan")
                       : localizationManager.tr("Оформить FamilyGuard Pro", "Upgrade to FamilyGuard Pro")) {
                    showPaywall = true
                }

                Button(localizationManager.tr("Ввести промокод", "Redeem Offer Code")) {
                    showOfferCodeSheet = true
                }
                .foregroundColor(.orange)
                .disabled(subscriptionService.isPurchasing)

                Button(localizationManager.tr("Восстановить покупки", "Restore Purchases")) {
                    Task {
                        await subscriptionService.restorePurchases()
                    }
                }
                .disabled(subscriptionService.isPurchasing)
                if subscriptionService.isPurchasing { ProgressView() }
                if let message = subscriptionService.statusMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundColor(subscriptionService.isErrorMessage ? .red : .secondary)
                }
            }

            // Язык и управление ролью
            Section(header: Text(localizationManager.tr("Приложение", "App"))) {
                Picker(localizationManager.tr("Язык интерфейса", "Interface Language"), selection: Binding(
                    get: { localizationManager.currentLanguage },
                    set: { localizationManager.setLanguage($0) }
                )) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                
                Button(localizationManager.tr("Сбросить онбординг и сменить роль", "Reset Onboarding & Switch Role"), role: .destructive) {
                    action = .reset
                }
            }
            
            // Белый список первой необходимости
            Section(header: Text(localizationManager.tr("Безопасность (Всегда активно)", "Safety (Always Active)"))) {
                HStack {
                    Image(systemName: "checkmark.shield.fill")
                        .foregroundColor(.green)
                    VStack(alignment: .leading) {
                        Text(localizationManager.tr("Белый список первой необходимости", "Essential Safety Allowlist"))
                            .font(.subheadline)
                            .fontWeight(.medium)
                        Text(localizationManager.tr(
                            "Звонки родителям, SOS и карты никогда не блокируются",
                            "Calls to parents, SOS, and maps are never blocked"
                        ))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .navigationTitle(localizationManager.tr("Безопасность и опции", "Security & Options"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            refreshSecurityFlags()
        }
        .sheet(item: $action) { setting in
            GuardianSettingSheet(setting: setting, onSaved: refreshSecurityFlags)
        }
        .sheet(isPresented: $showEmergencySetup) {
            EmergencyRecoverySetupSheet {
                refreshSecurityFlags()
            }
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView()
        }
        .offerCodeRedemption(isPresented: $showOfferCodeSheet) { result in
            Task {
                await subscriptionService.handleOfferCodeResult(result)
            }
        }
        .alert(localizationManager.tr("Сначала выберите приложения", "Select Apps First"), isPresented: $showNoSelectionAlert) {
            Button(localizationManager.tr("ОК", "OK"), role: .cancel) { }
        } message: {
            Text(localizationManager.tr(
                "Для режима фокуса выберите приложения или категории на Панели Опекуна.",
                "Choose apps or categories on the Guardian Dashboard to use Study Focus Mode."
            ))
        }
    }

    private func refreshSecurityFlags() {
        hasQuickPasscode = SecurityService.shared.hasQuickPasscode
        isRecoveryConfigured = EmergencyRecoveryService.shared.isRecoveryConfigured
    }
}

private enum GuardianSetting: String, Identifiable {
    case parent, quick, enableQuick, disableQuick, disableBiometrics, reset
    var id: String { rawValue }
}

private struct GuardianSettingSheet: View {
    let setting: GuardianSetting
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var preferences: ParentalSettingsService
    @ObservedObject private var language = LocalizationManager.shared
    @State private var current = ""
    @State private var code = ""
    @State private var confirmation = ""
    @State private var errorText: String?
    @State private var operation: Task<Void, Never>?

    private var title: String {
        switch setting {
        case .parent: return language.tr("Изменить PIN опекуна", "Change guardian PIN")
        case .quick: return language.tr("Задать быстрый код", "Set quick passcode")
        case .enableQuick: return language.tr("Включить быстрый код", "Enable quick passcode")
        case .disableQuick: return language.tr("Отключить быстрый код", "Disable quick passcode")
        case .disableBiometrics: return language.tr("Отключить биометрию", "Disable biometrics")
        case .reset: return language.tr("Сменить роль", "Switch role")
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field(language.tr("Действующий PIN опекуна", "Current guardian PIN"), $current, 6)
                } footer: {
                    if setting == .reset {
                        Text(language.tr("Снова откроется выбор роли. Смена роли доступна только после отключения связанного устройства. PIN и правила сохранятся.",
                                         "Setup will reopen. Disconnect the linked device first. Your PIN and rules will be preserved."))
                    } else if setting == .parent {
                        Text(language.tr("После смены PIN биометрию можно снова включить при следующем входе.",
                                         "After changing the PIN, you can enable biometrics again at the next sign-in."))
                    }
                }
                if setting == .parent || setting == .quick {
                    let length = setting == .parent ? 6 : 4
                    Section {
                        field(setting == .parent ? language.tr("Новый PIN (4–6 цифр)", "New PIN (4–6 digits)")
                                                 : language.tr("Новый быстрый код (4 цифры)", "New quick code (4 digits)"), $code, length)
                        field(language.tr("Повторите код", "Confirm code"), $confirmation, length)
                    }
                }
                if let errorText { Text(errorText).foregroundStyle(.red) }
                if operation != nil { ProgressView() }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.tr("Отмена", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(setting == .reset ? language.tr("Сменить роль", "Switch role") : language.tr("Сохранить", "Save")) {
                        confirm()
                    }.disabled(current.count < 4)
                }
            }
            .disabled(operation != nil || phase != .active)
            .interactiveDismissDisabled(operation != nil)
        }
        .onChange(of: phase) { if $0 != .active { cancel() } }
        .onDisappear { cancel() }
    }

    private func field(_ title: String, _ input: Binding<String>, _ length: Int) -> some View {
        SecureField(title, text: input)
            .keyboardType(.numberPad)
            .onChange(of: input.wrappedValue) { value in
                input.wrappedValue = String(value.filter(\.isNumber).prefix(length))
            }
    }

    private func cancel() {
        operation?.cancel()
        operation = nil
        current = ""
        code = ""
        confirmation = ""
    }

    private func confirm() {
        guard operation == nil, phase == .active else { return }
        guard code == confirmation else {
            errorText = language.tr("Коды не совпадают.", "Codes do not match.")
            return
        }
        let pin = current
        let replacement = code
        current = ""
        errorText = nil
        operation = Task { @MainActor in
            do {
                let access = GuardianAccess.shared
                switch setting {
                case .parent, .quick:
                    try await access.replace(setting == .parent ? .parent : .quick, code: replacement, currentParentPIN: pin)
                case .disableBiometrics:
                    try await access.disableBiometrics(parentPIN: pin)
                case .enableQuick, .disableQuick:
                    try await access.verify(.parent, code: pin)
                    if setting == .enableQuick {
                        guard try await access.status(.quick) != nil else { throw PINFailure.missing }
                    }
                case .reset:
                    try await appState.reset(parentPIN: pin)
                }
                guard !Task.isCancelled else { return }
                if setting == .quick || setting == .enableQuick || setting == .disableQuick {
                    preferences.setQuickPasscodeEnabled(setting != .disableQuick)
                }
                operation = nil
                onSaved()
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                operation = nil
                errorText = guardianError(error)
            }
        }
    }
}

// MARK: - Настройка экстренного восстановления (Мастер-PIN + Recovery Key)

private struct EmergencyRecoverySetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var localizationManager = LocalizationManager.shared
    let onSaved: () -> Void
    
    @State private var masterPin: String = ""
    @State private var confirmPin: String = ""
    @State private var backupEmail: String = EmergencyRecoveryService.shared.backupContactEmail ?? ""
    @State private var generatedKey: String?
    @State private var copiedKey: Bool = false
    @State private var errorText: String?
    
    var body: some View {
        NavigationStack {
            Form {
                if let key = generatedKey {
                    Section(
                        header: Text(localizationManager.tr("Аварийный Recovery Key", "Emergency Recovery Key")),
                        footer: Text(localizationManager.tr(
                            "Запишите или сохраните этот ключ в надёжном месте. Повторно посмотреть его нельзя — в устройстве хранится только криптографический хэш.",
                            "Write down or save this key safely. It cannot be viewed again — only its cryptographic hash is stored on the device."
                        ))
                    ) {
                        Text(key)
                            .font(.headline.monospaced())
                            .foregroundColor(.blue)
                            .padding(.vertical, 4)
                        
                        Button(copiedKey
                               ? localizationManager.tr("Скопировано ✅", "Copied ✅")
                               : localizationManager.tr("Скопировать ключ", "Copy Key")) {
                            UIPasteboard.general.setItems(
                                [[UIPasteboard.typeAutomatic: key]],
                                options: [.expirationDate: Date().addingTimeInterval(120)]
                            )
                            copiedKey = true
                        }
                    }
                } else {
                    Section(
                        header: Text(localizationManager.tr("Мастер-PIN (6 цифр)", "Master PIN (6 digits)")),
                        footer: Text(localizationManager.tr(
                            "Используется на экране «Экстренное восстановление» для мгновенного снятия всех ограничений при утере телефона опекуна.",
                            "Used in Emergency Recovery to immediately clear all restrictions if the guardian's phone is lost."
                        ))
                    ) {
                        SecureField(localizationManager.tr("6 цифр", "6 digits"), text: $masterPin)
                            .keyboardType(.numberPad)
                            .onChange(of: masterPin) { newValue in
                                let filtered = String(newValue.filter(\.isNumber).prefix(6))
                                if filtered != newValue { masterPin = filtered }
                            }
                        
                        SecureField(localizationManager.tr("Повторите 6 цифр", "Confirm 6 digits"), text: $confirmPin)
                            .keyboardType(.numberPad)
                            .onChange(of: confirmPin) { newValue in
                                let filtered = String(newValue.filter(\.isNumber).prefix(6))
                                if filtered != newValue { confirmPin = filtered }
                            }
                    }
                    
                    Section(header: Text(localizationManager.tr("Резервный контакт (опционально)", "Backup Contact (Optional)"))) {
                        TextField(localizationManager.tr("Email опекуна", "Guardian Email"), text: $backupEmail)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    
                    if let error = errorText {
                        Section {
                            Text(error)
                                .foregroundColor(.red)
                                .font(.caption)
                        }
                    }
                }
            }
            .navigationTitle(localizationManager.tr("Экстренный доступ", "Emergency Access"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(generatedKey == nil
                           ? localizationManager.tr("Отмена", "Cancel")
                           : localizationManager.tr("Готово", "Done")) {
                        dismiss()
                    }
                }
                
                if generatedKey == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(localizationManager.tr("Создать", "Create")) {
                            guard masterPin.count == 6, masterPin.allSatisfy(\.isNumber) else {
                                errorText = localizationManager.tr(
                                    "Мастер-PIN должен состоять ровно из 6 цифр.",
                                    "Master PIN must be exactly 6 digits."
                                )
                                return
                            }
                            guard masterPin == confirmPin else {
                                errorText = localizationManager.tr("PIN-коды не совпадают.", "PINs do not match.")
                                return
                            }
                            if let key = EmergencyRecoveryService.shared.setupRecovery(pin: masterPin, email: backupEmail) {
                                errorText = nil
                                generatedKey = key
                                onSaved()
                            } else {
                                errorText = localizationManager.tr(
                                    "Не удалось сохранить конфигурацию в Keychain.",
                                    "Failed to save configuration to Keychain."
                                )
                            }
                        }
                        .fontWeight(.bold)
                    }
                }
            }
        }
    }
}
