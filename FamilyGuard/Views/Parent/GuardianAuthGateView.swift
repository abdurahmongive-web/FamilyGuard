// GuardianAuthGateView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Защитный экран перед входом в Панель Опекуна.
// Использует Face ID / Touch ID (LocalAuthentication) или PIN-код опекуна
// из Keychain с персистентной защитой от подбора.

import SwiftUI
import Combine
import LocalAuthentication

struct GuardianAuthGateView<Content: View>: View {
    @ViewBuilder let content: () -> Content
    
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
    @State private var isUnlocked: Bool = false
    @State private var enteredPin: String = ""
    @State private var newPin: String = ""
    @State private var confirmPin: String = ""
    @State private var authError: String?
    @State private var isAuthenticating: Bool = false
    @State private var needsInitialPinSetup: Bool = false
    
    @State private var lockoutSecondsRemaining: Int = 0
    @State private var hasTriggeredInitialBiometrics: Bool = false
    
    private let lockoutScope = "parentPin"
    private let maxAttempts = 5
    private let lockoutDuration: TimeInterval = 60
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    
    var body: some View {
        Group {
            if isUnlocked {
                content()
            } else {
                lockScreenView
                    .onAppear {
                        refreshLockoutState()
                        needsInitialPinSetup = false
                        if scenePhase == .active &&
                            lockoutSecondsRemaining == 0 &&
                            !hasTriggeredInitialBiometrics &&
                            (!SecurityService.shared.hasParentPin || canEvaluateBiometricOrSystemAuth) {
                            hasTriggeredInitialBiometrics = true
                            attemptBiometricOrSystemAuth(isAutomatic: true)
                        }
                    }
            }
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .background {
                isUnlocked = false
                enteredPin = ""
                newPin = ""
                confirmPin = ""
                authError = nil
                needsInitialPinSetup = false
                hasTriggeredInitialBiometrics = false
            } else if newPhase == .active && !isUnlocked {
                refreshLockoutState()
                if needsInitialPinSetup && !SecurityService.shared.hasParentPin && canEvaluateBiometricOrSystemAuth {
                    needsInitialPinSetup = false
                    hasTriggeredInitialBiometrics = false
                }
                if lockoutSecondsRemaining == 0 &&
                    !hasTriggeredInitialBiometrics &&
                    (!SecurityService.shared.hasParentPin || canEvaluateBiometricOrSystemAuth) {
                    hasTriggeredInitialBiometrics = true
                    attemptBiometricOrSystemAuth(isAutomatic: true)
                }
            }
        }
        .onReceive(timer) { _ in
            if !isUnlocked && lockoutSecondsRemaining > 0 {
                refreshLockoutState()
            }
        }
    }
    
    @MainActor
    private var lockScreenView: some View {
        VStack(spacing: 24) {
            Spacer()
            
            ZStack {
                Circle()
                    .fill((lockoutSecondsRemaining > 0 ? Color.red : Color.blue).opacity(0.12))
                    .frame(width: 84, height: 84)
                Image(systemName: lockoutSecondsRemaining > 0 ? "lock.slash.fill" : "lock.shield.fill")
                    .font(.system(size: 38))
                    .foregroundColor(lockoutSecondsRemaining > 0 ? .red : .blue)
            }
            
            VStack(spacing: 8) {
                Text(localizationManager.tr("Панель Опекуна", "Guardian Dashboard"))
                    .font(.title2.bold())
                
                Text(lockoutSecondsRemaining > 0
                     ? localizationManager.tr(
                        "Слишком много неверных попыток. Повторите через \(lockoutSecondsRemaining) сек.",
                        "Too many failed attempts. Try again in \(lockoutSecondsRemaining) sec."
                     )
                     : localizationManager.tr(
                        "Подтвердите личность опекуна для доступа к настройкам",
                        "Verify guardian identity to access settings"
                     ))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            
            if lockoutSecondsRemaining > 0 {
                Text(localizationManager.tr("\(lockoutSecondsRemaining) сек.", "\(lockoutSecondsRemaining) sec"))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundColor(.red)
                    .monospacedDigit()
            } else if needsInitialPinSetup {
                initialPinSetupSection
            } else if SecurityService.shared.hasParentPin {
                pinEntrySection
            }
            
            if let error = authError {
                Text(error)
                    .font(.caption)
                    .foregroundColor(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            
            if lockoutSecondsRemaining == 0 && !needsInitialPinSetup && canEvaluateBiometricOrSystemAuth {
                Button {
                    attemptBiometricOrSystemAuth()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "faceid")
                        Text(isAuthenticating
                             ? localizationManager.tr("Проверка...", "Verifying...")
                             : localizationManager.tr("Войти с Face ID / Touch ID", "Unlock with Face ID / Touch ID"))
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Color.blue)
                    .foregroundColor(.white)
                    .cornerRadius(14)
                }
                .disabled(isAuthenticating)
                .padding(.horizontal, 32)
            }
            
            Spacer()
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }
    
    @MainActor
    private var pinEntrySection: some View {
        VStack(spacing: 12) {
            SecureField(localizationManager.tr("PIN-код опекуна (4–6 цифр)", "Guardian PIN (4–6 digits)"), text: $enteredPin)
                .keyboardType(.numberPad)
                .font(.title3.bold())
                .multilineTextAlignment(.center)
                .frame(height: 50)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .cornerRadius(12)
                .padding(.horizontal, 48)
                .onChange(of: enteredPin) { newValue in
                    let filtered = String(newValue.filter(\.isNumber).prefix(6))
                    if filtered != newValue { enteredPin = filtered }
                }
            
            Button {
                verifyEnteredPin()
            } label: {
                Text(localizationManager.tr("Проверить PIN", "Verify PIN"))
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(Color.indigo)
                    .foregroundColor(.white)
                    .cornerRadius(12)
            }
            .disabled(enteredPin.count < 4)
            .padding(.horizontal, 48)
        }
    }
    
    @MainActor
    private var initialPinSetupSection: some View {
        VStack(spacing: 12) {
            Text(localizationManager.tr(
                "На этом устройстве не настроена биометрия или системный пароль. Задайте PIN-код опекуна (4–6 цифр):",
                "No biometrics or device passcode configured. Set a guardian PIN (4–6 digits):"
            ))
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            
            SecureField(localizationManager.tr("Новый PIN (4–6 цифр)", "New PIN (4–6 digits)"), text: $newPin)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .frame(height: 46)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .cornerRadius(12)
                .padding(.horizontal, 48)
                .onChange(of: newPin) { newValue in
                    let filtered = String(newValue.filter(\.isNumber).prefix(6))
                    if filtered != newValue { newPin = filtered }
                }
            
            SecureField(localizationManager.tr("Повторите PIN", "Confirm PIN"), text: $confirmPin)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .frame(height: 46)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .cornerRadius(12)
                .padding(.horizontal, 48)
                .onChange(of: confirmPin) { newValue in
                    let filtered = String(newValue.filter(\.isNumber).prefix(6))
                    if filtered != newValue { confirmPin = filtered }
                }
            
            Button {
                saveInitialPinAndUnlock()
            } label: {
                Text(localizationManager.tr("Сохранить PIN и войти", "Save PIN & Enter"))
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Color.blue)
                    .foregroundColor(.white)
                    .cornerRadius(12)
            }
            .padding(.horizontal, 48)
        }
    }
    
    // MARK: - Auth Logic
    
    @MainActor
    private func refreshLockoutState() {
        lockoutSecondsRemaining = SecurityService.shared.remainingLockoutSeconds(for: lockoutScope)
    }
    
    @MainActor
    private func verifyEnteredPin() {
        guard lockoutSecondsRemaining == 0 else { return }
        let trimmed = enteredPin.trimmingCharacters(in: .whitespacesAndNewlines)
        if SecurityService.shared.verifyParentPin(trimmed) {
            SecurityService.shared.resetLockout(for: lockoutScope)
            enteredPin = ""
            authError = nil
            isUnlocked = true
        } else {
            enteredPin = ""
            let result = SecurityService.shared.recordFailedAttempt(
                for: lockoutScope,
                maxAttempts: maxAttempts,
                lockoutDuration: lockoutDuration
            )
            if result.isLockedOut {
                lockoutSecondsRemaining = result.lockoutSeconds
                authError = nil
            } else {
                authError = localizationManager.tr(
                    "Неверный PIN (попытка \(result.failedAttempts) из \(maxAttempts))",
                    "Incorrect PIN (attempt \(result.failedAttempts) of \(maxAttempts))"
                )
            }
        }
    }
    
    @MainActor
    private func saveInitialPinAndUnlock() {
        let p1 = newPin.trimmingCharacters(in: .whitespacesAndNewlines)
        let p2 = confirmPin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (4...6).contains(p1.count), p1.allSatisfy({ $0.isNumber }) else {
            authError = localizationManager.tr("PIN должен содержать от 4 до 6 цифр.", "PIN must be 4 to 6 digits.")
            return
        }
        guard p1 == p2 else {
            authError = localizationManager.tr("PIN-коды не совпадают.", "PINs do not match.")
            return
        }
        if SecurityService.shared.setParentPin(p1) {
            newPin = ""
            confirmPin = ""
            authError = nil
            needsInitialPinSetup = false
            isUnlocked = true
        } else {
            authError = localizationManager.tr("Не удалось сохранить PIN в Keychain.", "Failed to save PIN to Keychain.")
        }
    }
    
    private var canEvaluateBiometricOrSystemAuth: Bool {
        let context = LAContext()
        var error: NSError?
        if SecurityService.shared.hasParentPin {
            return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        }
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }
    
    @MainActor
    private func attemptBiometricOrSystemAuth(isAutomatic: Bool = false) {
        guard lockoutSecondsRemaining == 0, !isAuthenticating else { return }
        let context = LAContext()
        var error: NSError?
        let hasParentPin = SecurityService.shared.hasParentPin
        let policy: LAPolicy = hasParentPin ? .deviceOwnerAuthenticationWithBiometrics : .deviceOwnerAuthentication
        
        guard context.canEvaluatePolicy(policy, error: &error) else {
            if !hasParentPin {
                needsInitialPinSetup = true
            } else if !isAutomatic {
                authError = localizationManager.tr("Используйте PIN-код опекуна для входа.", "Use your guardian PIN to unlock.")
            }
            return
        }
        
        evaluate(context: context, policy: policy)
    }
    
    @MainActor
    private func evaluate(context: LAContext, policy: LAPolicy) {
        isAuthenticating = true
        authError = nil
        let reason = localizationManager.tr(
            "Подтвердите доступ опекуна к настройкам FamilyGuard",
            "Confirm guardian access to FamilyGuard settings"
        )
        
        context.evaluatePolicy(policy, localizedReason: reason) { success, evalError in
            Task { @MainActor in
                isAuthenticating = false
                if success {
                    SecurityService.shared.resetLockout(for: lockoutScope)
                    authError = nil
                    isUnlocked = true
                } else if let evalError = evalError {
                    if !SecurityService.shared.hasParentPin {
                        authError = evalError.localizedDescription
                    }
                }
            }
        }
    }
}
