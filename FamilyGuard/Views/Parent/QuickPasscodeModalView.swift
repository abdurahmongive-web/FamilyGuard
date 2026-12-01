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
    @ObservedObject private var managedSettingsService = ManagedSettingsService.shared
    @ObservedObject private var localizationManager = LocalizationManager.shared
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
                    Text(isLockedOut
                         ? localizationManager.tr("Ввод временно заблокирован", "Entry Temporarily Locked")
                         : localizationManager.tr("Родительский доступ", "Guardian Access"))
                        .font(.title2)
                        .fontWeight(.bold)
                    
                    Text(headerSubtitle)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                
                if !isConfigured {
                    Text(localizationManager.tr(
                        "Опекун ещё не задал 4-значный код в разделе «Безопасность и опции».",
                        "Guardian has not set a 4-digit passcode in Security & Options yet."
                    ))
                        .font(.callout)
                        .foregroundColor(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                } else if isLockedOut {
                    VStack(spacing: 8) {
                        Text(localizationManager.tr("\(lockoutSecondsRemaining) сек.", "\(lockoutSecondsRemaining) sec"))
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .foregroundColor(.red)
                            .monospacedDigit()
                        Text(localizationManager.tr("Защита от подбора активна", "Brute-force protection active"))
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
                                return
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
                        Text(localizationManager.tr("Выберите действие:", "Choose an action:"))
                            .font(.headline)
                        
                        if managedSettingsService.isBlockNowActive {
                            Button(localizationManager.tr("Снять мгновенную блокировку", "Remove Instant Block")) {
                                managedSettingsService.unblock()
                                dismiss()
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Color.red)
                            .foregroundColor(.white)
                            .cornerRadius(12)
                        }
                        
                        Button(localizationManager.tr("+15 минут", "+15 minutes")) {
                            if managedSettingsService.isBlockNowActive {
                                managedSettingsService.unblock()
                            }
                            managedSettingsService.grantBonusTime(minutes: 15)
                            dismiss()
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.blue.opacity(0.12))
                        .foregroundColor(.blue)
                        .cornerRadius(12)
                        
                        Button(localizationManager.tr("+30 минут", "+30 minutes")) {
                            if managedSettingsService.isBlockNowActive {
                                managedSettingsService.unblock()
                            }
                            managedSettingsService.grantBonusTime(minutes: 30)
                            dismiss()
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.blue.opacity(0.12))
                        .foregroundColor(.blue)
                        .cornerRadius(12)
                        
                        Button(localizationManager.tr("+1 час", "+1 hour")) {
                            if managedSettingsService.isBlockNowActive {
                                managedSettingsService.unblock()
                            }
                            managedSettingsService.grantBonusTime(minutes: 60)
                            dismiss()
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.blue.opacity(0.12))
                        .foregroundColor(.blue)
                        .cornerRadius(12)
                        
                        Button(localizationManager.tr("Снять ограничения на сегодня", "Remove Restrictions Today")) {
                            if managedSettingsService.isBlockNowActive {
                                managedSettingsService.unblock()
                            }
                            managedSettingsService.removeDailyLimitForToday()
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
            .navigationTitle(localizationManager.tr("Код Опекуна", "Guardian Passcode"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localizationManager.tr("Отмена", "Cancel")) { dismiss() }
                }
            }
            .onAppear {
                refreshLockoutState()
                managedSettingsService.refreshFromStorage()
            }
            .onReceive(timer) { _ in
                if lockoutSecondsRemaining > 0 {
                    refreshLockoutState()
                }
            }
        }
    }
    
    @MainActor
    private var headerSubtitle: String {
        if !isConfigured {
            return localizationManager.tr("Быстрый родительский код не настроен", "Quick guardian passcode is not configured")
        }
        if isLockedOut {
            return localizationManager.tr(
                "Слишком много неверных попыток. Подождите окончания таймера.",
                "Too many failed attempts. Please wait for the timer."
            )
        }
        return localizationManager.tr(
            "Введите 4-значный код опекуна для быстрого управления на этом устройстве",
            "Enter the 4-digit guardian passcode for quick access on this device"
        )
    }
    
    private func refreshLockoutState() {
        lockoutSecondsRemaining = SecurityService.shared.remainingLockoutSeconds(for: lockoutScope)
    }
    
    @MainActor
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
                errorMessage = localizationManager.tr(
                    "Неверный код (попытка \(result.failedAttempts) из \(maxAttempts))",
                    "Incorrect passcode (attempt \(result.failedAttempts) of \(maxAttempts))"
                )
            }
        }
    }
}
