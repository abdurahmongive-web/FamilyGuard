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

public struct OptionalFeaturesSettingsView: View {
    @EnvironmentObject private var parentalSettingsService: ParentalSettingsService
    @EnvironmentObject private var familyControlsService: FamilyControlsService
    @EnvironmentObject private var appState: AppState
    
    @ObservedObject private var streakService = HabitStreakService.shared
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
    @State private var showQuickPasscodeSetup = false
    @State private var showParentPinSetup = false
    @State private var showEmergencySetup = false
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
                header: Text("Опция 1: Учёба и фокус"),
                footer: Text("Ограничивает выбранные развлекательные приложения и сайты на время учёбы.")
            ) {
                Toggle("Режим фокуса на учёбе", isOn: Binding(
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
                header: Text("Опция 2: Быстрый код на детском устройстве"),
                footer: Text("Позволяет опекуну ввести заданный 4-значный код прямо на телефоне ребёнка для быстрой выдачи времени.")
            ) {
                Toggle("Включить быстрый код", isOn: Binding(
                    get: { parentalSettingsService.settings.isQuickPasscodeEnabled },
                    set: { enabled in
                        if enabled && !hasQuickPasscode {
                            showQuickPasscodeSetup = true
                        } else {
                            parentalSettingsService.setQuickPasscodeEnabled(enabled)
                        }
                    }
                ))
                
                Button(hasQuickPasscode ? "Изменить 4-значный код" : "Задать 4-значный код") {
                    showQuickPasscodeSetup = true
                }
            }
            
            // Опция 3: Серия привычек (Streak)
            Section(
                header: Text("Опция 3: Серия привычек (Streak)"),
                footer: Text("Считает дни без нарушений, мотивирует ребёнка и открывает бейджи за дисциплину.")
            ) {
                Toggle("Счётчик хороших привычек", isOn: Binding(
                    get: { parentalSettingsService.settings.isHabitStreakEnabled },
                    set: { parentalSettingsService.setHabitStreakEnabled($0) }
                ))
                
                if parentalSettingsService.settings.isHabitStreakEnabled {
                    HStack {
                        Text("Текущая серия")
                        Spacer()
                        Text("\(streakService.streak.currentStreakDays) дн. (рекорд: \(streakService.streak.bestStreakDays))")
                            .foregroundColor(.secondary)
                    }
                    
                    Button("Засчитать сегодняшний день (+1)") {
                        streakService.recordCleanDay()
                    }
                    
                    Button("Сбросить серию", role: .destructive) {
                        streakService.resetStreak()
                    }
                }
            }
            
            // Безопасность опекуна: PIN и экстренное восстановление
            Section(
                header: Text("Безопасность и восстановление"),
                footer: Text("Все PIN-коды и ключи восстановления хэшируются с солью и хранятся в системном Keychain.")
            ) {
                HStack {
                    Text("PIN входа опекуна")
                    Spacer()
                    Text(hasParentPin ? "Установлен" : "Face ID / пароль устройства")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                Button(hasParentPin ? "Изменить PIN опекуна" : "Задать PIN опекуна") {
                    showParentPinSetup = true
                }
                
                if hasParentPin {
                    Button("Удалить PIN опекуна", role: .destructive) {
                        SecurityService.shared.clearParentPin()
                        refreshSecurityFlags()
                    }
                }
                
                HStack {
                    Text("Экстренный Мастер-PIN")
                    Spacer()
                    Text(isRecoveryConfigured ? "Настроен" : "Не настроен")
                        .font(.caption)
                        .foregroundColor(isRecoveryConfigured ? .green : .orange)
                }
                
                Button(isRecoveryConfigured ? "Обновить Мастер-PIN и ключ" : "Настроить экстренное восстановление") {
                    showEmergencySetup = true
                }
            }
            
            // Язык и управление ролью
            Section(header: Text("Приложение")) {
                Picker("Язык интерфейса", selection: Binding(
                    get: { localizationManager.currentLanguage },
                    set: { localizationManager.setLanguage($0) }
                )) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                
                Button("Сбросить онбординг и сменить роль", role: .destructive) {
                    showResetConfirmation = true
                }
            }
            
            // Белый список первой необходимости
            Section(header: Text("Безопасность (Всегда активно)")) {
                HStack {
                    Image(systemName: "checkmark.shield.fill")
                        .foregroundColor(.green)
                    VStack(alignment: .leading) {
                        Text("Белый список первой необходимости")
                            .font(.subheadline)
                            .fontWeight(.medium)
                        Text("Звонки родителям, SOS и карты никогда не блокируются")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Безопасность и опции")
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
        .alert("Сначала выберите приложения", isPresented: $showNoSelectionAlert) {
            Button("ОК", role: .cancel) { }
        } message: {
            Text("Для режима фокуса выберите приложения или категории на Панели Опекуна.")
        }
        .alert("Сбросить онбординг?", isPresented: $showResetConfirmation) {
            Button("Сбросить", role: .destructive) {
                appState.reset()
            }
            Button("Отмена", role: .cancel) { }
        } message: {
            Text("Вы вернётесь к экрану приветствия и сможете заново выбрать роль устройства.")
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
    let onConfigured: () -> Void
    
    @State private var code: String = ""
    @State private var confirmCode: String = ""
    @State private var errorText: String?
    
    var body: some View {
        NavigationStack {
            Form {
                Section(
                    header: Text("Новый 4-значный код"),
                    footer: Text("Этот код позволит опекуну быстро выдать дополнительное время на телефоне ребёнка.")
                ) {
                    SecureField("4 цифры", text: $code)
                        .keyboardType(.numberPad)
                        .onChange(of: code) { newValue in
                            let filtered = String(newValue.filter(\.isNumber).prefix(4))
                            if filtered != newValue { code = filtered }
                        }
                    
                    SecureField("Повторите код", text: $confirmCode)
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
            .navigationTitle("Быстрый код")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        guard code.count == 4, code.allSatisfy(\.isNumber) else {
                            errorText = "Код должен состоять ровно из 4 цифр."
                            return
                        }
                        guard code == confirmCode else {
                            errorText = "Коды не совпадают."
                            return
                        }
                        if SecurityService.shared.setQuickPasscode(code) {
                            onConfigured()
                            dismiss()
                        } else {
                            errorText = "Не удалось сохранить код в Keychain."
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
    let onSaved: () -> Void
    
    @State private var pin: String = ""
    @State private var confirmPin: String = ""
    @State private var errorText: String?
    
    var body: some View {
        NavigationStack {
            Form {
                Section(
                    header: Text("PIN опекуна (4–6 цифр)"),
                    footer: Text("Запрашивается при входе в Панель Опекуна, если биометрия недоступна или отменена.")
                ) {
                    SecureField("Введите 4–6 цифр", text: $pin)
                        .keyboardType(.numberPad)
                        .onChange(of: pin) { newValue in
                            let filtered = String(newValue.filter(\.isNumber).prefix(6))
                            if filtered != newValue { pin = filtered }
                        }
                    
                    SecureField("Повторите PIN", text: $confirmPin)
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
            .navigationTitle("PIN опекуна")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        guard (4...6).contains(pin.count), pin.allSatisfy(\.isNumber) else {
                            errorText = "PIN должен содержать от 4 до 6 цифр."
                            return
                        }
                        guard pin == confirmPin else {
                            errorText = "PIN-коды не совпадают."
                            return
                        }
                        if SecurityService.shared.setParentPin(pin) {
                            onSaved()
                            dismiss()
                        } else {
                            errorText = "Не удалось сохранить PIN в Keychain."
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
                        header: Text("Аварийный Recovery Key"),
                        footer: Text("Запишите или сохраните этот ключ в надёжном месте. Повторно посмотреть его нельзя — в устройстве хранится только криптографический хэш.")
                    ) {
                        Text(key)
                            .font(.headline.monospaced())
                            .foregroundColor(.blue)
                            .padding(.vertical, 4)
                        
                        Button(copiedKey ? "Скопировано ✅" : "Скопировать ключ") {
                            UIPasteboard.general.setItems(
                                [[UIPasteboard.typeAutomatic: key]],
                                options: [.expirationDate: Date().addingTimeInterval(120)]
                            )
                            copiedKey = true
                        }
                    }
                } else {
                    Section(
                        header: Text("Мастер-PIN (6 цифр)"),
                        footer: Text("Используется на экране «Экстренное восстановление» для мгновенного снятия всех ограничений при утере телефона опекуна.")
                    ) {
                        SecureField("6 цифр", text: $masterPin)
                            .keyboardType(.numberPad)
                            .onChange(of: masterPin) { newValue in
                                let filtered = String(newValue.filter(\.isNumber).prefix(6))
                                if filtered != newValue { masterPin = filtered }
                            }
                        
                        SecureField("Повторите 6 цифр", text: $confirmPin)
                            .keyboardType(.numberPad)
                            .onChange(of: confirmPin) { newValue in
                                let filtered = String(newValue.filter(\.isNumber).prefix(6))
                                if filtered != newValue { confirmPin = filtered }
                            }
                    }
                    
                    Section(header: Text("Резервный контакт (опционально)")) {
                        TextField("Email опекуна", text: $backupEmail)
                            .keyboardType(.emailAddress)
                            .autocapitalization(.none)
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
            .navigationTitle("Экстренный доступ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(generatedKey == nil ? "Отмена" : "Готово") {
                        dismiss()
                    }
                }
                
                if generatedKey == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Создать") {
                            guard masterPin.count == 6, masterPin.allSatisfy(\.isNumber) else {
                                errorText = "Мастер-PIN должен состоять ровно из 6 цифр."
                                return
                            }
                            guard masterPin == confirmPin else {
                                errorText = "PIN-коды не совпадают."
                                return
                            }
                            if let key = EmergencyRecoveryService.shared.setupRecovery(pin: masterPin, email: backupEmail) {
                                errorText = nil
                                generatedKey = key
                                onSaved()
                            } else {
                                errorText = "Не удалось сохранить конфигурацию в Keychain."
                            }
                        }
                        .fontWeight(.bold)
                    }
                }
            }
        }
    }
}
