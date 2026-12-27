// QuickPasscodeModalView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Быстрый ввод родительского 4-значного кода прямо на детском устройстве.
// GuardianAccess проверяет код и сохраняет число попыток в Keychain.

import SwiftUI
import Combine

public struct QuickPasscodeModalView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var managedSettingsService = ManagedSettingsService.shared
    @ObservedObject private var family = FamilyLink.shared
    @ObservedObject private var localizationManager = LocalizationManager.shared
    @State private var enteredCode: String = ""
    @State private var grant = QuickAccessGrant()
    @State private var operation: Task<Void, Never>?
    @State private var isCodeValid = false
    @State private var errorMessage: String?
    @State private var lockoutSecondsRemaining: Int = 0
    
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    
    public init() {}
    
    private var isLockedOut: Bool {
        lockoutSecondsRemaining > 0
    }
    
    private var isConfigured: Bool {
        !family.blocked && AppGroupStorage.shared.loadUserRole() == UserRole.child.rawValue &&
            ParentalSettingsService.shared.settings.isQuickPasscodeEnabled &&
            SecurityService.shared.hasQuickPasscode
    }

    private var canLiftLocalRestrictions: Bool {
        RoleAccess(saved: AppGroupStorage.shared.loadUserRole().flatMap(UserRole.init(rawValue:)),
                   linked: family.archive.entries.first?.identity.role,
                   linkAvailable: family.allowsRoleChange).canLiftLocalRestrictions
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
                        .disabled(operation != nil)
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
                        Text(localizationManager.tr("Бонус действует только на дневной лимит", "Extra time only pauses daily limits"))
                            .font(.headline)
                        
                        if canLiftLocalRestrictions && managedSettingsService.isBlockNowActive {
                            Button(localizationManager.tr("Снять мгновенную блокировку", "Remove Instant Block")) {
                                guard consumeAccess(liftingRestriction: true) else { return }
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
                            addTime(15)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.blue.opacity(0.12))
                        .foregroundColor(.blue)
                        .cornerRadius(12)
                        
                        Button(localizationManager.tr("+30 минут", "+30 minutes")) {
                            addTime(30)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.blue.opacity(0.12))
                        .foregroundColor(.blue)
                        .cornerRadius(12)
                        
                        Button(localizationManager.tr("+1 час", "+1 hour")) {
                            addTime(60)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.blue.opacity(0.12))
                        .foregroundColor(.blue)
                        .cornerRadius(12)
                        
                        if canLiftLocalRestrictions {
                            Button(localizationManager.tr("Снять дневной лимит", "Lift today’s daily limit")) {
                                guard consumeAccess(liftingRestriction: true) else { return }
                                managedSettingsService.removeDailyLimitForToday()
                                dismiss()
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Color.green)
                            .foregroundColor(.white)
                            .cornerRadius(12)
                        } else {
                            Text(localizationManager.tr("Снять блокировку или дневной лимит можно с iPhone опекуна.",
                                                        "Use the guardian’s iPhone to remove a block or daily limit."))
                                .font(.footnote)
                        }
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
                    lockoutSecondsRemaining -= 1
                    if lockoutSecondsRemaining == 0 { refreshLockoutState() }
                }
                if isCodeValid && !grant.isValid { invalidateAccess() }
            }
            .onChange(of: phase) {
                if $0 != .active { invalidateAccess() } else { refreshLockoutState() }
            }
            .onDisappear { invalidateAccess() }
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
    
    private func invalidateAccess() {
        operation?.cancel()
        operation = nil
        enteredCode = ""
        grant.invalidate()
        isCodeValid = false
    }

    private func addTime(_ minutes: Int) {
        guard consumeAccess() else { return }
        guard managedSettingsService.grantBonusTime(minutes: minutes) else {
            errorMessage = localizationManager.bonusFailureMessage
            return
        }
        dismiss()
    }

    private func consumeAccess(liftingRestriction: Bool = false) -> Bool {
        guard phase == .active, isConfigured, isCodeValid,
              !liftingRestriction || canLiftLocalRestrictions, grant.consume() else {
            invalidateAccess()
            return false
        }
        isCodeValid = false
        return true
    }

    private func refreshLockoutState() {
        guard operation == nil else { return }
        operation = Task { @MainActor in
            do {
                let status = try await GuardianAccess.shared.status(.quick)
                guard !Task.isCancelled else { return }
                lockoutSecondsRemaining = status?.seconds ?? 0
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = guardianError(error)
            }
            operation = nil
        }
    }

    private func verifyCode(_ code: String) {
        guard operation == nil, phase == .active, !isLockedOut, isConfigured else { return }
        enteredCode = ""
        errorMessage = nil
        operation = Task { @MainActor in
            do {
                try await GuardianAccess.shared.verify(.quick, code: code)
                guard !Task.isCancelled else { return }
                if phase == .active && isConfigured {
                    grant.authorize()
                    isCodeValid = true
                }
            } catch {
                guard !Task.isCancelled else { return }
                if case PINFailure.locked(let seconds) = error {
                    lockoutSecondsRemaining = seconds
                } else {
                    errorMessage = guardianError(error)
                }
            }
            operation = nil
        }
    }
}
