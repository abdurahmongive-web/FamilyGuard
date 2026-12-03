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
    
    @State private var showQuickPasscodeSetup = false
    @State private var showParentPinSetup = false
    @State private var showEmergencySetup = false
    @State private var showPaywall = false
    @State private var showOfferCodeSheet = false
    @State private var showResetConfirmation = false
    @State private var showNoSelectionAlert = false
    @State private var hasQuickPasscode: Bool = SecurityService.shared.hasQuickPasscode
    @State private var hasParentPin: Bool = SecurityService.shared.hasParentPin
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
                        if enabled && !hasQuickPasscode {
                            showQuickPasscodeSetup = true
                        } else {
                            parentalSettingsService.setQuickPasscodeEnabled(enabled)
                        }
                    }
                ))
                
                Button(hasQuickPasscode
                       ? localizationManager.tr("Изменить 4-значный код", "Change 4-Digit Code")
                       : localizationManager.tr("Задать 4-значный код", "Set 4-Digit Code")) {
                    showQuickPasscodeSetup = true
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
                HStack {
                    Text(localizationManager.tr("PIN входа опекуна", "Guardian Entry PIN"))
                    Spacer()
                    Text(hasParentPin
                         ? localizationManager.tr("Установлен", "Set")
                         : localizationManager.tr("Face ID / пароль устройства", "Face ID / Device Passcode"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                Button(hasParentPin
                       ? localizationManager.tr("Изменить PIN опекуна", "Change Guardian PIN")
                       : localizationManager.tr("Задать PIN опекуна", "Set Guardian PIN")) {
                    showParentPinSetup = true
                }
                
                if hasParentPin {
                    Button(localizationManager.tr("Удалить PIN опекуна", "Remove Guardian PIN"), role: .destructive) {
                        SecurityService.shared.clearParentPin()
                        refreshSecurityFlags()
                    }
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
                    Text(subscriptionService.isPro
                         ? localizationManager.tr("FamilyGuard Pro", "FamilyGuard Pro")
                         : localizationManager.tr("Бесплатный (1 ребёнок)", "Free (1 Child)"))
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

                Button(localizationManager.tr("Восстановить покупки", "Restore Purchases")) {
                    Task {
                        await subscriptionService.restorePurchases()
                    }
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
                    showResetConfirmation = true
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
        .sheet(isPresented: $showQuickPasscodeSetup) {
            QuickPasscodeSetupSheet {
                parentalSettingsService.setQuickPasscodeEnabled(true)
                refreshSecurityFlags()
            }
        }
        .sheet(isPresented: $showParentPinSetup) {
            ParentPinSetupSheet {
                refreshSecurityFlags()
            }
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
        .alert(localizationManager.tr("Сбросить онбординг?", "Reset Onboarding?"), isPresented: $showResetConfirmation) {
            Button(localizationManager.tr("Сбросить", "Reset"), role: .destructive) {
                appState.reset()
            }
            Button(localizationManager.tr("Отмена", "Cancel"), role: .cancel) { }
        } message: {
            Text(localizationManager.tr(
                "Вы вернётесь к экрану приветствия и сможете заново выбрать роль устройства.",
                "You will return to the welcome screen and can choose the device role again."
            ))
        }
    }
    
    private func refreshSecurityFlags() {
        hasQuickPasscode = SecurityService.shared.hasQuickPasscode
        hasParentPin = SecurityService.shared.hasParentPin
        isRecoveryConfigured = EmergencyRecoveryService.shared.isRecoveryConfigured
    }
}

// MARK: - Настройка 4-значного быстрого кода

private struct QuickPasscodeSetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var localizationManager = LocalizationManager.shared
    let onConfigured: () -> Void
    
    @State private var code: String = ""
    @State private var confirmCode: String = ""
    @State private var errorText: String?
    
    var body: some View {
        NavigationStack {
            Form {
                Section(
                    header: Text(localizationManager.tr("Новый 4-значный код", "New 4-Digit Passcode")),
                    footer: Text(localizationManager.tr(
                        "Этот код позволит опекуну быстро выдать дополнительное время на телефоне ребёнка.",
                        "This code lets the guardian quickly grant extra time on the child's device."
                    ))
                ) {
                    SecureField(localizationManager.tr("4 цифры", "4 digits"), text: $code)
                        .keyboardType(.numberPad)
                        .onChange(of: code) { newValue in
                            let filtered = String(newValue.filter(\.isNumber).prefix(4))
                            if filtered != newValue { code = filtered }
                        }
                    
                    SecureField(localizationManager.tr("Повторите код", "Confirm code"), text: $confirmCode)
                        .keyboardType(.numberPad)
                        .onChange(of: confirmCode) { newValue in
                            let filtered = String(newValue.filter(\.isNumber).prefix(4))
                            if filtered != newValue { confirmCode = filtered }
                        }
                }
                
                if let error = errorText {
                    Section {
                        Text(error)
                            .foregroundColor(.red)
                            .font(.caption)
                    }
                }
            }
            .navigationTitle(localizationManager.tr("Быстрый код", "Quick Passcode"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localizationManager.tr("Отмена", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(localizationManager.tr("Сохранить", "Save")) {
                        guard code.count == 4, code.allSatisfy(\.isNumber) else {
                            errorText = localizationManager.tr("Код должен состоять ровно из 4 цифр.", "Code must be exactly 4 digits.")
                            return
                        }
                        guard code == confirmCode else {
                            errorText = localizationManager.tr("Коды не совпадают.", "Codes do not match.")
                            return
                        }
                        if SecurityService.shared.setQuickPasscode(code) {
                            onConfigured()
                            dismiss()
                        } else {
                            errorText = localizationManager.tr("Не удалось сохранить код в Keychain.", "Failed to save code to Keychain.")
                        }
                    }
                    .fontWeight(.bold)
                }
            }
        }
    }
}

// MARK: - Настройка PIN-кода опекуна

private struct ParentPinSetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var localizationManager = LocalizationManager.shared
    let onSaved: () -> Void
    
    @State private var pin: String = ""
    @State private var confirmPin: String = ""
    @State private var errorText: String?
    
    var body: some View {
        NavigationStack {
            Form {
                Section(
                    header: Text(localizationManager.tr("PIN опекуна (4–6 цифр)", "Guardian PIN (4–6 digits)")),
                    footer: Text(localizationManager.tr(
                        "Запрашивается при входе в Панель Опекуна, если биометрия недоступна или отменена.",
                        "Requested when entering Guardian Dashboard if biometrics are unavailable or canceled."
                    ))
                ) {
                    SecureField(localizationManager.tr("Введите 4–6 цифр", "Enter 4–6 digits"), text: $pin)
                        .keyboardType(.numberPad)
                        .onChange(of: pin) { newValue in
                            let filtered = String(newValue.filter(\.isNumber).prefix(6))
                            if filtered != newValue { pin = filtered }
                        }
                    
                    SecureField(localizationManager.tr("Повторите PIN", "Confirm PIN"), text: $confirmPin)
                        .keyboardType(.numberPad)
                        .onChange(of: confirmPin) { newValue in
                            let filtered = String(newValue.filter(\.isNumber).prefix(6))
                            if filtered != newValue { confirmPin = filtered }
                        }
                }
                
                if let error = errorText {
                    Section {
                        Text(error)
                            .foregroundColor(.red)
                            .font(.caption)
                    }
                }
            }
            .navigationTitle(localizationManager.tr("PIN опекуна", "Guardian PIN"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localizationManager.tr("Отмена", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(localizationManager.tr("Сохранить", "Save")) {
                        guard (4...6).contains(pin.count), pin.allSatisfy(\.isNumber) else {
                            errorText = localizationManager.tr("PIN должен содержать от 4 до 6 цифр.", "PIN must be 4 to 6 digits.")
                            return
                        }
                        guard pin == confirmPin else {
                            errorText = localizationManager.tr("PIN-коды не совпадают.", "PINs do not match.")
                            return
                        }
                        if SecurityService.shared.setParentPin(pin) {
                            onSaved()
                            dismiss()
                        } else {
                            errorText = localizationManager.tr("Не удалось сохранить PIN в Keychain.", "Failed to save PIN to Keychain.")
                        }
                    }
                    .fontWeight(.bold)
                }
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
