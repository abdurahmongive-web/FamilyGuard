// QuickPasscodeModalView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Быстрый ввод родительского 4-значного кода прямо на детском устройстве.
// Код проверяется через Keychain + salted SHA-256 (SecurityService).
// Включает персистентную защиту от подбора (после 3 неверных попыток
// блокирует ввод на 60 секунд, не сбрасывается при закрытии окна).

import SwiftUI
import Combine

public struct QuickPasscodeModalView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var enteredCode: String = ""
    @State private var isCodeValid = false
    @State private var errorMessage: String?
    @State private var lockoutSecondsRemaining: Int = 0
    
    private let lockoutScope = "quickPasscode"
    private let maxAttempts = 3
    private let lockoutDuration: TimeInterval = 60
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    
    public init() {}
    
    private var isLockedOut: Bool {
        lockoutSecondsRemaining > 0
    }
    
    private var isConfigured: Bool {
        SecurityService.shared.hasQuickPasscode
    }
    
    public var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                
                ZStack {
                    Circle()
                        .fill((isLockedOut ? Color.red : Color.blue).opacity(0.12))
                        .frame(width: 72, height: 72)
                    Image(systemName: isLockedOut ? "lock.shield.fill" : "key.horizontal.fill")
                        .font(.title)
                        .foregroundColor(isLockedOut ? .red : .blue)
                }
                .padding(.top, 24)
                
                VStack(spacing: 6) {
                    Text(isLockedOut ? "Ввод временно заблокирован" : "Родительский доступ")
                        .font(.title2)
                        .fontWeight(.bold)
                    
                    Text(headerSubtitle)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                
                if !isConfigured {
                    Text("Опекун ещё не задал 4-значный код в разделе «Дополнительные опции».")
                        .font(.callout)
                        .foregroundColor(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                } else if isLockedOut {
                    VStack(spacing: 8) {
                        Text("\(lockoutSecondsRemaining) сек.")
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .foregroundColor(.red)
                            .monospacedDigit()
                        Text("Защита от подбора активна")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding()
                } else if !isCodeValid {
                    SecureField("••••", text: $enteredCode)
                        .keyboardType(.numberPad)
                        .font(.system(size: 32, weight: .bold))
                        .multilineTextAlignment(.center)
                        .frame(width: 160, height: 50)
                        .background(Color(uiColor: .secondarySystemBackground))
                        .cornerRadius(12)
                        .onChange(of: enteredCode) { newValue in
                            let digitsOnly = String(newValue.filter(\.isNumber).prefix(4))
                            if digitsOnly != newValue {
                                enteredCode = digitsOnly
                            }
                            if digitsOnly.count == 4 {
                                verifyCode(digitsOnly)
                            }
                        }
                    
                    if let err = errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                } else {
                    VStack(spacing: 12) {
                        Text("Выберите действие:")
                            .font(.headline)
                        
                        Button("+15 минут") {
                            ManagedSettingsService.shared.grantBonusTime(minutes: 15)
                            dismiss()
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.blue.opacity(0.12))
                        .foregroundColor(.blue)
                        .cornerRadius(12)
                        
                        Button("+30 минут") {
                            ManagedSettingsService.shared.grantBonusTime(minutes: 30)
                            dismiss()
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.blue.opacity(0.12))
                        .foregroundColor(.blue)
                        .cornerRadius(12)
                        
                        Button("+1 час") {
                            ManagedSettingsService.shared.grantBonusTime(minutes: 60)
                            dismiss()
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.blue.opacity(0.12))
                        .foregroundColor(.blue)
                        .cornerRadius(12)
                        
                        Button("Снять ограничения на сегодня") {
                            ManagedSettingsService.shared.removeDailyLimitForToday()
                            dismiss()
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.green)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                    }
                    .padding(.horizontal, 24)
                }
                
                Spacer()
            }
            .navigationTitle("Код Опекуна")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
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
        }
    }
    
    private var headerSubtitle: String {
        if !isConfigured {
            return "Быстрый родительский код не настроен"
        }
        if isLockedOut {
            return "Слишком много неверных попыток. Подождите окончания таймера."
        }
        return "Введите 4-значный код опекуна для быстрого управления на этом устройстве"
    }
    
    private func refreshLockoutState() {
        lockoutSecondsRemaining = SecurityService.shared.remainingLockoutSeconds(for: lockoutScope)
    }
    
    private func verifyCode(_ code: String) {
        guard !isLockedOut else { return }
        if SecurityService.shared.verifyQuickPasscode(code) {
            SecurityService.shared.resetLockout(for: lockoutScope)
            isCodeValid = true
            errorMessage = nil
        } else {
            enteredCode = ""
            let result = SecurityService.shared.recordFailedAttempt(
                for: lockoutScope,
                maxAttempts: maxAttempts,
                lockoutDuration: lockoutDuration
            )
            if result.isLockedOut {
                lockoutSecondsRemaining = result.lockoutSeconds
                errorMessage = nil
            } else {
                errorMessage = "Неверный код (попытка \(result.failedAttempts) из \(maxAttempts))"
            }
        }
    }
}
