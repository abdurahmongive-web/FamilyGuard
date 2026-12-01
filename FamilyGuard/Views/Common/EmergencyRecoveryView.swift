// EmergencyRecoveryView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Экран экстренной разблокировки при утере телефона опекуна.
// Опекун вводит 6-значный Мастер-PIN или аварийный Recovery Key (FG-XXXX-XXXX-XXXX-XXXX).
// Включает персистентную защиту от подбора в Keychain: после 3 неверных попыток
// блокирует ввод на 120 секунд (не сбрасывается при закрытии окна).

import SwiftUI
import Combine

public struct EmergencyRecoveryView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
    private enum RecoveryMethod: String, CaseIterable {
        case masterPin
        case recoveryKey

        func title(for language: AppLanguage) -> String {
            switch self {
            case .masterPin: return language == .russian ? "Мастер-PIN" : "Master PIN"
            case .recoveryKey: return "Recovery Key"
            }
        }
    }
    
    @State private var method: RecoveryMethod = .masterPin
    @State private var pin: String = ""
    @State private var recoveryKeyInput: String = ""
    @State private var errorMessage: String?
    @State private var isSuccess = false
    @State private var lockoutSecondsRemaining: Int = 0
    
    private let lockoutScope = "emergencyRecovery"
    private let maxAttempts = 3
    private let lockoutDuration: TimeInterval = 120
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    
    public init() {}
    
    private var isLockedOut: Bool {
        lockoutSecondsRemaining > 0
    }
    
    private var isConfigured: Bool {
        EmergencyRecoveryService.shared.isRecoveryConfigured
    }
    
    public var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                
                ZStack {
                    Circle()
                        .fill(Color.red.opacity(0.12))
                        .frame(width: 80, height: 80)
                    Image(systemName: "exclamationmark.shield.fill")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 44, height: 44)
                        .foregroundColor(.red)
                }
                .padding(.top, 24)
                
                VStack(spacing: 8) {
                    Text(isLockedOut
                         ? localizationManager.tr("Ввод временно заблокирован", "Entry Temporarily Locked")
                         : localizationManager.tr("Экстренное восстановление", "Emergency Recovery"))
                        .font(.title2)
                        .fontWeight(.bold)
                    
                    Text(subtitleText)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                
                if !isConfigured {
                    VStack(spacing: 12) {
                        Text(localizationManager.tr(
                            "Экстренный Мастер-PIN и Recovery Key ещё не настроены опекуном.",
                            "Emergency Master PIN and Recovery Key have not been configured by the guardian yet."
                        ))
                            .font(.callout)
                            .foregroundColor(.orange)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        
                        Text(localizationManager.tr(
                            "Настроить их можно в Панели Опекуна → «Безопасность и опции».",
                            "Configure them in Guardian Dashboard → Security & Options."
                        ))
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                    Spacer()
                } else if isLockedOut {
                    VStack(spacing: 8) {
                        Text(localizationManager.tr("\(lockoutSecondsRemaining) сек.", "\(lockoutSecondsRemaining) sec"))
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .foregroundColor(.red)
                            .monospacedDigit()
                        Text(localizationManager.tr("Защита от несанкционированного доступа", "Unauthorized access protection"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding()
                    Spacer()
                } else {
                    Picker(localizationManager.tr("Способ восстановления", "Recovery Method"), selection: $method) {
                        ForEach(RecoveryMethod.allCases, id: \.self) { item in
                            Text(item.title(for: localizationManager.currentLanguage)).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 32)
                    
                    VStack(spacing: 12) {
                        if method == .masterPin {
                            SecureField(localizationManager.tr("Введите 6-значный PIN", "Enter 6-digit PIN"), text: $pin)
                                .keyboardType(.numberPad)
                                .font(.title2)
                                .multilineTextAlignment(.center)
                                .frame(height: 54)
                                .background(Color(uiColor: .secondarySystemBackground))
                                .cornerRadius(14)
                                .padding(.horizontal, 40)
                                .onChange(of: pin) { newValue in
                                    let digits = String(newValue.filter(\.isNumber).prefix(6))
                                    if digits != newValue {
                                        pin = digits
                                    }
                                }
                        } else {
                            TextField("FG-XXXX-XXXX-XXXX-XXXX", text: $recoveryKeyInput)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .font(.headline.monospaced())
                                .multilineTextAlignment(.center)
                                .frame(height: 54)
                                .background(Color(uiColor: .secondarySystemBackground))
                                .cornerRadius(14)
                                .padding(.horizontal, 28)
                        }
                        
                        if let error = errorMessage {
                            Text(error)
                                .font(.caption)
                                .foregroundColor(.red)
                        }
                    }
                    
                    Spacer()
                    
                    Button {
                        attemptUnlock()
                    } label: {
                        Text(localizationManager.tr("Разблокировать устройство", "Unlock Device"))
                            .font(.headline)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(canSubmit ? Color.red : Color.gray)
                            .cornerRadius(14)
                    }
                    .disabled(!canSubmit)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 20)
                }
            }
            .navigationTitle(localizationManager.tr("Аварийный доступ", "Emergency Access"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localizationManager.tr("Закрыть", "Close")) { dismiss() }
                }
            }
            .onAppear {
                refreshLockoutState()
            }
            .onReceive(timer) { _ in
                if lockoutSecondsRemaining > 0 {
                    refreshLockoutState()
                }
            }
            .alert(localizationManager.tr("Устройство разблокировано", "Device Unlocked"), isPresented: $isSuccess) {
                Button(localizationManager.tr("ОК", "OK")) { dismiss() }
            } message: {
                Text(localizationManager.tr(
                    "Все блокировки и расписания FamilyGuard успешно сняты.",
                    "All FamilyGuard restrictions and schedules have been cleared."
                ))
            }
        }
    }
    
    @MainActor
    private var subtitleText: String {
        if !isConfigured {
            return localizationManager.tr("Экстренный доступ не активирован.", "Emergency access is not enabled.")
        }
        if isLockedOut {
            return localizationManager.tr(
                "Слишком много неверных попыток ввода. Подождите окончания таймера.",
                "Too many failed attempts. Please wait for the timer."
            )
        }
        return localizationManager.tr(
            "Используется при потере телефона опекуна. Введите 6-значный Мастер-PIN или аварийный ключ для немедленного снятия ограничений.",
            "Use if the guardian's phone is lost. Enter the 6-digit Master PIN or Recovery Key to immediately clear all restrictions."
        )
    }
    
    private var canSubmit: Bool {
        switch method {
        case .masterPin:
            return pin.count == 6
        case .recoveryKey:
            return !recoveryKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
    
    private func refreshLockoutState() {
        lockoutSecondsRemaining = SecurityService.shared.remainingLockoutSeconds(for: lockoutScope)
    }
    
    @MainActor
    private func attemptUnlock() {
        guard !isLockedOut else { return }
        
        let isValid: Bool
        switch method {
        case .masterPin:
            isValid = EmergencyRecoveryService.shared.verifyPin(pin)
        case .recoveryKey:
            isValid = EmergencyRecoveryService.shared.verifyRecoveryKey(recoveryKeyInput)
        }
        
        if isValid {
            SecurityService.shared.resetLockout(for: lockoutScope)
            _ = EmergencyRecoveryService.shared.performEmergencyUnlock()
            pin = ""
            recoveryKeyInput = ""
            errorMessage = nil
            isSuccess = true
        } else {
            pin = ""
            let result = SecurityService.shared.recordFailedAttempt(
                for: lockoutScope,
                maxAttempts: maxAttempts,
                lockoutDuration: lockoutDuration
            )
            if result.isLockedOut {
                lockoutSecondsRemaining = result.lockoutSeconds
                errorMessage = nil
            } else {
                errorMessage = localizationManager.tr(
                    "Неверные данные (попытка \(result.failedAttempts) из \(maxAttempts))",
                    "Invalid credentials (attempt \(result.failedAttempts) of \(maxAttempts))"
                )
            }
        }
    }
}
