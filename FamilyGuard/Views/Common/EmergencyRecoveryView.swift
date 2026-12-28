import SwiftUI

struct RecoverySetupSheet: View {
    @ObservedObject var link: DeviceLink
    let pair: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var language = LocalizationManager.shared
    @State private var pin = ""
    @State private var draft: RecoveryCode?
    @State private var session: UUID?
    @State private var saved = false
    @State private var errorText: String?
    @State private var operation: Task<Void, Never>?

    private func tr(_ ru: String, _ en: String) -> String { language.tr(ru, en) }

    var body: some View {
        NavigationStack {
            Form {
                if let draft, phase == .active {
                    Section {
                        Text(draft.text).font(.title3.monospaced().bold()).privacySensitive().accessibilityIdentifier("generatedRecoveryCode")
                        Text(tr("Запишите код и храните отдельно от обоих iPhone. Повторно посмотреть его нельзя.",
                                "Write down the code and keep it away from both phones. It will not be shown again."))
                        Toggle(tr("Я сохранил код", "I saved the code"), isOn: $saved).accessibilityIdentifier("recoverySaved")
                        Button(tr("Отправить данные для проверки", "Send verification data")) {
                            do {
                                guard let session else { throw PINFailure.changed }
                                try link.registerRecovery(draft, session: session)
                                clear()
                                dismiss()
                            } catch {
                                errorText = tr("Не удалось сохранить замену. Проверьте связь и повторите вход.",
                                               "Could not save the replacement. Check the link and sign in again.")
                            }
                        }.disabled(!saved || link.working).accessibilityIdentifier("registerRecovery")
                    } footer: {
                        Text(tr("Дождитесь подтверждения iPhone ребёнка. До замены сохраните и прежний код.",
                                "Wait for confirmation from the child’s iPhone. Keep the previous code until then."))
                    }
                } else {
                    Section {
                        SecureField(tr("Действующий PIN опекуна", "Current guardian PIN"), text: $pin)
                            .keyboardType(.numberPad).accessibilityIdentifier("recoveryPIN")
                        Button(tr("Создать одноразовый код", "Generate single-use code")) {
                            guard let token = GuardianActions.current else { return }
                            let input = pin
                            pin = ""
                            errorText = nil
                            operation = Task { @MainActor in
                                defer { operation = nil }
                                do {
                                    let result = try await link.prepareRecovery(pin: input, pair: pair)
                                    guard !Task.isCancelled, phase == .active, token == GuardianActions.current else { return }
                                    session = token
                                    draft = result
                                } catch { errorText = guardianError(error) }
                            }
                        }.disabled(!(4...6).contains(pin.count) || operation != nil).accessibilityIdentifier("generateRecovery")
                    } footer: {
                        Text(tr("Код действует только для этого iPhone ребёнка. Он позволит отключить связь и снять ограничения FamilyGuard без интернета.",
                                "The code works only for this child’s iPhone. It can disconnect the guardian and remove FamilyGuard restrictions offline."))
                    }
                }
                if let errorText { Text(errorText).foregroundStyle(.red) }
            }
            .navigationTitle(tr("Резервный код", "Recovery code"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Отмена", "Cancel")) { clear(); dismiss() }
                }
            }
            .disabled(phase != .active)
        }
        .onChange(of: phase) { if $0 != .active { clear(); dismiss() } }
        .onDisappear { clear() }
    }

    private func clear() {
        operation?.cancel()
        operation = nil
        draft = nil
        pin = ""
        session = nil
        saved = false
    }
}

public struct EmergencyRecoveryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var family: FamilyLink
    @ObservedObject private var language = LocalizationManager.shared
    @State private var code = ""
    @State private var errorText: String?
    @State private var confirm = false
    @State private var completed = false

    @MainActor public init() { family = .shared }

    #if DEBUG && targetEnvironment(simulator)
    @MainActor init(testFamily: FamilyLink) { family = testFamily }
    #endif

    private func tr(_ ru: String, _ en: String) -> String { language.tr(ru, en) }

    public var body: some View {
        NavigationStack {
            Form {
                if family.blocked {
                    Text(tr("Не удалось прочитать связь. Перезапустите FamilyGuard.", "Cannot read the link. Restart FamilyGuard."))
                } else if family.archive.recovery != nil {
                    if completed {
                        Label(tr("Код погашен. Старая связь отключена.", "Code used. Previous link disconnected."),
                              systemImage: "checkmark.shield").accessibilityIdentifier("recoveryComplete")
                    } else {
                        Button(tr("Завершить снятие ограничений", "Finish clearing restrictions")) {
                            do { try family.completeRecovery(); completed = true; errorText = nil }
                            catch { errorText = storageError }
                        }
                    }
                    Text(tr("Откройте «Связь с опекуном». Для подключения нужны новое приглашение с прежнего аккаунта iCloud опекуна и новый резервный код.",
                            "Open Guardian connection. Use a fresh invitation from the same guardian iCloud account and set up a new recovery code.")).accessibilityIdentifier("recoveryInstructions")
                } else if let child = family.archive.entry(for: nil), child.activeRecovery != nil {
                    Section {
                        Text(tr("При потере телефона опекуна введите сохранённый код. Он действует один раз, даже без интернета.",
                                "If the guardian’s phone is lost, enter the saved code. It works once, even offline."))
                        SecureField(tr("Резервный код", "Recovery code"), text: $code)
                            .keyboardType(.asciiCapable).autocorrectionDisabled().accessibilityIdentifier("recoveryInput")
                            .textInputAutocapitalization(.characters)
                        Button(tr("Отключить прежний iPhone", "Disconnect previous iPhone"), role: .destructive) {
                            confirm = true
                        }.disabled(code.isEmpty || phase != .active).accessibilityIdentifier("submitRecovery")
                    }
                    .confirmationDialog(tr("Снять ограничения FamilyGuard и отключить опекуна? Код будет погашен.",
                                           "Remove FamilyGuard restrictions and disconnect the guardian? This uses the code."),
                                        isPresented: $confirm, titleVisibility: .visible) {
                        Button(tr("Восстановить доступ", "Recover access"), role: .destructive) {
                            defer { code = "" }
                            do {
                                try family.recover(code: code, pair: child.identity.pair)
                                completed = true
                                errorText = nil
                            } catch let failure as PINFailure { errorText = guardianError(failure) }
                            catch { errorText = storageError }
                        }
                    }
                } else {
                    Text(tr("Резервный код не настроен. На телефоне опекуна откройте «iPhone ребёнка», выберите профиль и создайте код. Прежний мастер-PIN больше не действует.",
                            "No recovery code set up. On the guardian’s phone, open Child’s iPhone, select the profile and create a code. The old master PIN no longer works."))
                }
                if let errorText { Text(errorText).foregroundStyle(.red).accessibilityIdentifier("recoveryFailure") }
            }
            .navigationTitle(tr("Аварийный доступ", "Emergency access"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Закрыть", "Close")) { dismiss() }
                }
            }
        }
        .onChange(of: phase) { if $0 != .active { code = ""; confirm = false } }
    }

    private var storageError: String {
        tr("Не удалось завершить восстановление. Повторите попытку после разблокировки iPhone.",
           "Could not finish recovery. Unlock this iPhone and retry.")
    }
}
