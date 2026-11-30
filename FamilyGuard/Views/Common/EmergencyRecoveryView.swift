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
    
    private enum RecoveryMethod: String, CaseIterable {
        case masterPin = "Мастер-PIN"
        case recoveryKey = "Recovery Key"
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
                    Text(isLockedOut ? "Ввод временно заблокирован" : "Экстренное восстановление")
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
                        Text("Экстренный Мастер-PIN и Recovery Key ещё не настроены опекуном.")
                            .font(.callout)
                            .foregroundColor(.orange)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        
                        Text("Настроить их можно в Панели Опекуна → «Дополнительные опции».")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                    Spacer()
                } else if isLockedOut {
                    VStack(spacing: 8) {
                        Text("\(lockoutSecondsRemaining) сек.")
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .foregroundColor(.red)
                            .monospacedDigit()
                        Text("Защита от несанкционированного доступа")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding()
                    Spacer()
                } else {
                    Picker("Способ восстановления", selection: $method) {
                        ForEach(RecoveryMethod.allCases, id: \.self) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 32)
                    
                    VStack(spacing: 12) {
                        if method == .masterPin {
                            SecureField("Введите 6-значный PIN", text: $pin)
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
                        Text("Разблокировать устройство")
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
            .navigationTitle("Аварийный доступ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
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
            .alert("Устройство разблокировано", isPresented: $isSuccess) {
                Button("ОК") { dismiss() }
            } message: {
                Text("Все блокировки и расписания FamilyGuard успешно сняты.")
            }
        }
    }
    
    private var subtitleText: String {
        if !isConfigured {
            return "Экстренный доступ не активирован."
        }
        if isLockedOut {
            return "Слишком много неверных попыток ввода. Подождите окончания таймера."
        }
        return "Используется при потере телефона опекуна. Введите 6-значный Мастер-PIN или аварийный ключ для немедленного снятия ограничений."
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
                errorMessage = "Неверные данные (попытка \(result.failedAttempts) из \(maxAttempts))"
            }
        }
    }
}
