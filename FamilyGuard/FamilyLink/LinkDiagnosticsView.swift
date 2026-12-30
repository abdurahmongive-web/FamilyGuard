import SwiftUI
import FamilyControls
import DeviceActivity

extension LocalPolicyCheck {
    @MainActor
    static func inspect(_ state: LinkState?, now: Date) -> Self {
        #if targetEnvironment(simulator)
        return .notChecked
        #else
        guard !RecoveryBarrier.paused, FamilyLink.shared.archive.recovery == nil else { return .paused }
        guard let state, state.identity.role == .child, LinkDelivery(state) == .acknowledged,
              AuthorizationCenter.shared.authorizationStatus == .approved,
              let data = state.lastReceived?.rules else { return .notChecked }
        let storage = AppGroupStorage.shared
        guard !FamilyLink.shared.blocked, storage.isAppGroupAvailable,
              storage.loadUserRole() == UserRole.child.rawValue,
              let limits = storage.checkedLimits(required: true),
              let schedules = storage.checkedSchedules(required: true),
              let rules = try? JSONDecoder().decode(RemoteRules.self, from: data) else { return .storageUnavailable }

        let current = rules.schedules.filter { !$0.isExpiredOneTime(at: now) }
        let bonus = BonusWindow.activeDeadline(rules.bonusUntil, now: now)
        let matches = limits == rules.limits &&
            schedules.filter { !$0.isExpiredOneTime(at: now) } == current &&
            storage.isBlockNowActive() == (rules.block != nil) && storage.loadBlockSelection() == rules.block &&
            BonusWindow.activeDeadline(storage.getBonusTimeExpiration(), now: now) == bonus &&
            !storage.isDailyLimitSuspendedToday() && !storage.isBedtimeSuspendedTonight()
        var expected = Set(rules.limits.filter(\.isEnabled).map { "com.familyguard.limit.\($0.id.uuidString)" })
        expected.formUnion(current.filter(\.isEnabled).map { $0.activityName.rawValue })
        if bonus != nil { expected.insert(DeviceActivityName.bonusExpiration.rawValue) }
        let active = Set(DeviceActivityCenter().activities.map { $0.rawValue })
        return compare(settingsMatch: matches, expected: expected, active: active)
        #endif
    }
}

struct LinkDiagnosticsView: View {
    @ObservedObject var link: DeviceLink
    let role: UserRole
    @ObservedObject private var language = LocalizationManager.shared
    @ObservedObject private var controls = FamilyControlsService.shared
    @Environment(\.scenePhase) private var phase
    @State private var account: AccountCheck?
    @State private var local = LocalPolicyCheck.notChecked
    @State private var checkedAt: Date?
    @State private var refresh = UUID()

    private func tr(_ ru: String, _ en: String) -> String { language.tr(ru, en) }

    var body: some View {
        List {
            Section {
                if let account {
                    Label(accountText(account), systemImage: "icloud")
                        .accessibilityIdentifier("diagnosticAccount")
                } else {
                    ProgressView(tr("Проверяем iCloud", "Checking iCloud"))
                }
                Label(pairing, systemImage: "link")
                    .accessibilityIdentifier("diagnosticPair")
                if let checkedAt {
                    Text(tr("Проверено ", "Checked ") + checkedAt.formatted()).font(.caption)
                }
                Button(tr("Проверить снова", "Check again")) { refresh = UUID() }
                    .accessibilityIdentifier("repeatDiagnostics")
            } footer: {
                Text(tr("Проверка не отправляет команды и не меняет правила.",
                        "This check does not send commands or change rules."))
            }
            if let error = link.failure {
                Section(tr("Последняя ошибка", "Last error")) {
                    Label(error.guidance(tr), systemImage: "exclamationmark.triangle")
                }
            }
            if let state = link.state {
                delivery(state)
            }
            Section("Screen Time") {
                if role == .child {
                    Label(permission, systemImage: "hourglass")
                    Text(localText)
                    if local == .matches {
                        Text(tr("Проверены настройки и регистрация таймеров. Блокировку приложений проверьте вручную.",
                                "Settings and timer registration checked. Test app blocking manually."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text(tr("Разрешение и таймеры проверяются на iPhone ребёнка. Откройте там диагностику связи.",
                            "Check permission and timers in connection diagnostics on the child’s iPhone."))
                }
            }
            Section {
                DisclosureGroup(tr("Журнал сеанса", "Session log")) {
                    ForEach(Array(link.journal.entries.enumerated()), id: \.offset) { _, entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(eventText(entry.event))
                            Text(entry.time.formatted(date: .abbreviated, time: .standard))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityIdentifier("diagnosticHistory")
            } footer: {
                Text(tr("До 20 событий в памяти приложения. Журнал очищается при перезапуске.",
                        "Up to 20 events in memory. Restarting the app clears the log."))
            }
        }
        .navigationTitle(tr("Диагностика связи", "Connection diagnostics"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: refresh) {
            account = nil
            checkedAt = nil
            local = role == .child ? .inspect(link.state, now: Date()) : .notChecked
            guard let result = await link.checkAccount(), !Task.isCancelled else { return }
            account = result
            checkedAt = Date()
        }
        .onChange(of: phase) { if $0 == .active { refresh = UUID() } }
        .onChange(of: link.state) { _ in refresh = UUID() }
        .onChange(of: controls.authorizationStatus) { _ in refresh = UUID() }
    }

    private var pairing: String {
        guard let state = link.state else { return tr("Устройство не привязано", "Device not linked") }
        return state.connected ? tr("Привязка завершена", "Pairing complete") :
            tr("Завершите обмен кодами на обоих iPhone.", "Finish exchanging codes on both iPhones.")
    }

    private func delivery(_ state: LinkState) -> some View {
        Section(tr("Доставка и применение", "Delivery and installation")) {
            Text(deliveryText(LinkDelivery(state)))
            if role == .child && state.dirty {
                Text(tr("Ответ ещё не отправлен в iCloud.", "Reply still queued for iCloud."))
            }
            TimelineView(.periodic(from: .now, by: 60)) { context in
                if state.delayed(at: context.date, observedSince: link.observedSince) {
                    Label(tr("Задержка от 15 минут. Проверьте сеть, откройте приложение на обоих iPhone и нажмите «Обновить» в разделе связи.",
                             "Delayed for at least 15 minutes. Check the network, open both apps and tap Refresh in the connection screen."),
                          systemImage: "clock.badge.exclamationmark")
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("deliveryDelayed")
                }
            }
            if let last = link.lastCheck {
                Text(tr("Последняя синхронизация с iCloud в этом сеансе — ", "Last iCloud sync this session — ") + last.formatted())
            } else {
                Text(tr("В этом сеансе успешной синхронизации ещё не было.", "No successful sync this session."))
            }
            if role == .parent, let reply = state.reportedAt {
                Text(tr("Последний ответ ребёнка в iCloud — ", "Last child reply in iCloud — ") + reply.formatted())
            }
            if link.backgroundUnavailable {
                Text(tr("Фоновые уведомления не подтверждены. Откройте приложение на обоих iPhone.",
                        "Background notifications unconfirmed. Open the app on both iPhones."))
            }
        }
    }

    private var permission: String {
        #if targetEnvironment(simulator)
        return tr("Доступ можно проверить на iPhone.", "Check access on an iPhone.")
        #else
        switch controls.authorizationStatus {
        case .approved: return tr("Доступ разрешён", "Access allowed")
        case .denied: return tr("Доступ запрещён. Проверьте Экранное время в настройках iOS.", "Access denied. Review Screen Time in iOS Settings.")
        default: return tr("Доступ не подтверждён. Завершите настройку с опекуном.", "Access unconfirmed. Finish setup with your guardian.")
        }
        #endif
    }

    private var localText: String {
        switch local {
        case .notChecked: return tr("Сверка правил пока недоступна.", "Rule comparison unavailable.")
        case .paused: return tr("Управление приостановлено после восстановления.", "Management paused after recovery.")
        case .storageUnavailable: return tr("Не удалось прочитать правила. Разблокируйте iPhone и повторите проверку.",
                                            "Could not read rules. Unlock the iPhone and check again.")
        case .mismatch: return tr("Настройки отличаются. Попросите опекуна проверить и отправить правила снова.",
                                  "Settings differ. Ask your guardian to review and resend the rules.")
        case .missingTimers: return tr("Не все таймеры зарегистрированы. Откройте приложение заново и повторите проверку.",
                                       "Some timers are missing. Reopen the app and check again.")
        case .matches: return tr("Настройки совпадают с последними принятыми правилами.", "Settings match the last accepted rules.")
        }
    }

    private func accountText(_ value: AccountCheck) -> String {
        switch value {
        case .available: return tr("Учётная запись iCloud доступна", "iCloud account available")
        case .wrongAccount: return tr("Проверьте вход в исходную учётную запись iCloud.", "Check that you are signed in to the original iCloud account.")
        case .unavailable: return tr("Нет ответа iCloud. Проверьте сеть и настройки iCloud.", "No iCloud response. Check network and iCloud settings.")
        case .simulator: return tr("Проверка iCloud доступна на iPhone.", "Check iCloud on an iPhone.")
        }
    }

    private func deliveryText(_ stage: LinkDelivery) -> String {
        switch stage {
        case .pairing: return tr("Привязка не завершена", "Pairing incomplete")
        case .noRules: return tr("Правила ещё не получены", "No rules received yet")
        case .queued: return tr("Отправка в iCloud пока не подтверждена.", "Upload to iCloud not yet confirmed.")
        case .awaitingReply: return tr("Отправлено в iCloud. Ждём ответа детского iPhone.", "Sent to iCloud. Waiting for the child’s iPhone.")
        case .interrupted: return tr("Применение прервано. Обновите связь.", "Installation interrupted. Refresh the connection.")
        case .permission: return tr("Нужно проверить разрешение на детском iPhone и заново отправить правила.",
                                    "Check permission on the child’s iPhone and resend the rules.")
        case .failed: return tr("Не все правила применены. Проверьте выбор приложений и расписания.", "Some rules failed. Check selected apps and schedules.")
        case .acknowledged:
            return role == .parent
                ? tr("Детский iPhone подтвердил применение. Текущее состояние ограничений могло измениться.",
                     "The child’s iPhone confirmed installation. Current restrictions may have changed.")
                : tr("Последняя версия правил принята.", "Latest rules accepted.")
        case .released: return tr("Удалённые правила сняты.", "Remote rules removed.")
        case .paused: return tr("Правила приостановлены. Настройте новый резервный код.", "Rules paused. Set up a new recovery code.")
        case .inconsistent: return tr("Версии не совпадают. Обновите связь на обоих iPhone.", "Versions differ. Refresh the connection on both iPhones.")
        }
    }

    private func eventText(_ event: LinkJournal.Event) -> String {
        switch event {
        case .synchronized: return tr("Синхронизация с iCloud завершена", "iCloud sync completed")
        case .delivery(let stage): return deliveryText(stage)
        case .error(let failure): return failure.guidance(tr)
        case .account(let status): return accountText(status)
        }
    }
}
