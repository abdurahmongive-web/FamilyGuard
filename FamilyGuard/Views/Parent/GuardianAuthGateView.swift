import SwiftUI
import LocalAuthentication

@MainActor
func guardianError(_ error: Error) -> String {
    let language = LocalizationManager.shared
    switch error {
    case PINFailure.incorrect(let count):
        return language.tr("Неверный код. Осталось попыток — \(count).", "Incorrect code. Attempts left — \(count).")
    case PINFailure.locked(let seconds):
        return language.tr("Повторите через \(seconds) сек.", "Try again in \(seconds) seconds.")
    case PINFailure.invalid:
        return language.tr("Проверьте длину кода и используйте только цифры.", "Check the length and enter digits only.")
    case PINFailure.changed, PINFailure.missing:
        return language.tr("Параметры доступа изменились. Повторите вход.", "Access settings changed. Sign in again.")
    default:
        return language.tr("Не удалось проверить данные в Keychain. Разблокируйте iPhone и повторите попытку.",
                           "Could not verify Keychain data. Unlock the iPhone and try again.")
    }
}

@MainActor
enum GuardianBiometrics {
    static func state(_ context: LAContext = LAContext()) -> Data? {
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil),
              let state = context.evaluatedPolicyDomainState, !state.isEmpty else { return nil }
        return state
    }
}

struct GuardianAuthGateView<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var language = LocalizationManager.shared

    @ObservedObject private var family = FamilyLink.shared
    private enum Step { case checking, unavailable, owner, setup, pin, unlocked }
    @State private var step: Step = .checking
    @State private var status: GuardianAccess.Status?
    @State private var pin = ""
    @State private var confirmation = ""
    @State private var optIn = false
    @State private var message: String?
    @State private var context: LAContext?
    @State private var operation: Task<Void, Never>?
    @State private var deadline: Date?
    @State private var enrollment: Data?

    var body: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
            if family.blocked {
                Label(language.tr("Не удалось проверить связь. Разблокируйте iPhone и снова откройте FamilyGuard.",
                                  "Cannot verify device links. Unlock the iPhone and reopen FamilyGuard."),
                      systemImage: "lock.shield").padding()
            } else if step == .unlocked {
                content()
                    .opacity(scenePhase == .active ? 1 : 0)
                    .allowsHitTesting(scenePhase == .active)
                    .accessibilityHidden(scenePhase != .active)
            } else {
                lockScreen
            }
        }
        .onAppear { if scenePhase == .active && step == .checking { reload() } }
        .onChange(of: scenePhase) { phase in
            if phase == .background { lock() }
            if phase == .active && (step == .checking || deadline != nil) { reload() }
        }
        .onChange(of: family.blocked) { if $0 { lock() } }
        .onChange(of: family.accountGeneration) { _ in
            lock()
            if scenePhase == .active && !family.blocked { reload() }
        }
        .onDisappear { lock() }
        .task(id: deadline) {
            guard let deadline else { return }
            while !Task.isCancelled && deadline > Date() {
                do { try await Task.sleep(nanoseconds: 500_000_000) } catch { return }
            }
            if !Task.isCancelled && scenePhase == .active { reload() }
        }
    }

    private var lockScreen: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 52)).foregroundStyle(.blue)
                Text(language.tr("Панель опекуна", "Guardian dashboard")).font(.title2.bold())

                if let deadline {
                    Text(language.tr("Превышен лимит попыток. Повторите через", "Too many attempts. Try again in"))
                    Text(deadline, style: .timer).monospacedDigit().font(.title).foregroundStyle(.red)
                } else if step == .owner {
                    Text(language.tr("Подтвердите доступ к этому iPhone, затем создайте отдельный PIN опекуна.",
                                     "Verify access to this iPhone, then create a separate guardian PIN."))
                    Button(language.tr("Подтвердить доступ", "Verify device access")) { authenticate(owner: true) }
                        .buttonStyle(.borderedProminent)
                } else if step == .unavailable {
                    Button(language.tr("Повторить проверку", "Retry")) { reload() }.buttonStyle(.borderedProminent)
                } else if step == .pin || step == .setup {
                    if step == .setup {
                        Text(language.tr("Создайте PIN опекуна. Не используйте код устройства, известный ребёнку.",
                                         "Create a guardian PIN. Avoid a device passcode the child knows."))
                    }
                    pinField(language.tr("PIN опекуна (4–6 цифр)", "Guardian PIN (4–6 digits)"), $pin)
                    if step == .setup {
                        pinField(language.tr("Повторите PIN", "Confirm PIN"), $confirmation)
                    }
                    if let enrollment, status?.permitsBiometrics(enrollment) != true {
                        Toggle(language.tr("Разрешить Face ID / Touch ID", "Enable Face ID / Touch ID"), isOn: $optIn)
                        Text(language.tr("После входа по PIN доступ получат все, чья биометрия зарегистрирована на этом iPhone.",
                                         "After PIN verification, anyone enrolled in biometrics on this iPhone will be able to sign in."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button(step == .setup ? language.tr("Сохранить PIN и войти", "Save PIN and sign in")
                                          : language.tr("Войти по PIN", "Sign in with PIN")) { submit() }
                        .buttonStyle(.borderedProminent)
                        .disabled(pin.count < 4 || (step == .setup && confirmation.count < 4))
                    if step == .pin && status?.permitsBiometrics(enrollment) == true {
                        Button(language.tr("Войти с Face ID / Touch ID", "Use Face ID / Touch ID")) {
                            authenticate(owner: false)
                        }
                    }
                }
                if let message { Text(message).font(.callout).foregroundStyle(.red) }
                if operation != nil { ProgressView() }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 32).padding(.top, 60)
            .frame(maxWidth: 500)
            .frame(maxWidth: .infinity)
            .disabled(operation != nil || scenePhase != .active)
        }
    }

    private func pinField(_ prompt: String, _ input: Binding<String>) -> some View {
        SecureField(prompt, text: input)
            .keyboardType(.numberPad).font(.title3).multilineTextAlignment(.center)
            .padding().background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            .onChange(of: input.wrappedValue) { value in
                input.wrappedValue = String(value.filter(\.isNumber).prefix(6))
            }
    }

    private func lock() {
        GuardianActions.lock()
        operation?.cancel()
        operation = nil
        context?.invalidate()
        context = nil
        pin = ""
        confirmation = ""
        optIn = false
        status = nil
        deadline = nil
        enrollment = nil
        message = nil
        step = .checking
    }

    private func reload() {
        guard operation == nil else { return }
        lock()
        operation = Task { @MainActor in
            do {
                let fresh = try await GuardianAccess.shared.status(.parent)
                guard !Task.isCancelled else { return }
                status = fresh
                enrollment = GuardianBiometrics.state()
                step = fresh == nil ? .owner : .pin
                if let seconds = fresh?.seconds, seconds > 0 {
                    deadline = Date().addingTimeInterval(TimeInterval(seconds))
                }
            } catch {
                guard !Task.isCancelled else { return }
                step = .unavailable
                message = guardianError(error)
            }
            operation = nil
        }
    }

    private func submit() {
        guard operation == nil, scenePhase == .active, step == .pin || step == .setup else { return }
        let creating = step == .setup
        guard !creating || pin == confirmation else {
            message = language.tr("PIN-коды не совпадают.", "PINs do not match.")
            return
        }
        let selected = optIn ? enrollment : nil
        if optIn && (selected == nil || selected != GuardianBiometrics.state()) {
            reload()
            return
        }
        let generation = family.accountGeneration
        let code = pin
        pin = ""
        confirmation = ""
        message = nil
        operation = Task { @MainActor in
            do {
                if creating {
                    try await GuardianAccess.shared.createParent(code, biometrics: selected)
                } else {
                    try await GuardianAccess.shared.verify(.parent, code: code, enableBiometrics: selected)
                }
                guard !Task.isCancelled else { return }
                operation = nil
                if scenePhase == .active && !family.blocked && generation == family.accountGeneration {
                    GuardianActions.unlock()
                    step = .unlocked
                } else { lock() }
            } catch {
                guard !Task.isCancelled else { return }
                operation = nil
                switch error {
                case PINFailure.locked(let seconds):
                    deadline = Date().addingTimeInterval(TimeInterval(seconds))
                case PINFailure.incorrect, PINFailure.invalid:
                    message = guardianError(error)
                default:
                    step = .unavailable
                    message = guardianError(error)
                }
            }
        }
    }

    // Only initial provisioning uses the device passcode. The owner check
    // never opens the dashboard. Later logins require PIN or opted-in biometrics.
    private func authenticate(owner: Bool) {
        guard operation == nil, scenePhase == .active, step == (owner ? .owner : .pin) else { return }
        let auth = LAContext()
        let policy: LAPolicy = owner ? .deviceOwnerAuthentication : .deviceOwnerAuthenticationWithBiometrics
        if !owner { auth.localizedFallbackTitle = "" }
        guard auth.canEvaluatePolicy(policy, error: nil) else {
            message = owner
                ? language.tr("Настройте код-пароль iPhone и повторите проверку.", "Set an iPhone passcode and try again.")
                : language.tr("Используйте PIN опекуна.", "Use the guardian PIN.")
            return
        }
        if !owner && status?.permitsBiometrics(auth.evaluatedPolicyDomainState) != true {
            reload()
            return
        }
        let generation = family.accountGeneration
        context = auth
        message = nil
        pin = ""
        let reason = language.tr("Подтвердите доступ опекуна к FamilyGuard", "Verify guardian access to FamilyGuard")
        operation = Task { @MainActor in
            do {
                let success = try await auth.evaluatePolicy(policy, localizedReason: reason)
                guard !Task.isCancelled, context === auth else { return }
                guard success else { throw PINFailure.changed }
                if owner {
                    guard try await GuardianAccess.shared.status(.parent) == nil else { throw PINFailure.changed }
                } else {
                    guard let status else { throw PINFailure.changed }
                    try await GuardianAccess.shared.confirmBiometrics(identity: status.identity,
                                                                     state: auth.evaluatedPolicyDomainState)
                }
                guard !Task.isCancelled, context === auth else { return }
                guard scenePhase != .background, !family.blocked, generation == family.accountGeneration
                else { lock(); return }
                if !owner { GuardianActions.unlock() }
                step = owner ? .setup : .unlocked
            } catch {
                guard !Task.isCancelled, context === auth else { return }
                message = owner ? language.tr("Подтвердите доступ к iPhone для настройки PIN.", "Verify device access to set up the PIN.")
                                : language.tr("Используйте PIN опекуна.", "Use the guardian PIN.")
            }
            context = nil
            operation = nil
        }
    }
}
