import SwiftUI
import FamilyControls

struct GuardianHome: View {
    @AppStorage("guardianRemoteMode") private var remote = false
    @State private var selection: Destination = .local
    @ObservedObject private var link = FamilyLink.shared
    @ObservedObject private var language = LocalizationManager.shared

    private enum Destination: Hashable {
        case local, child, tools
    }

    var body: some View {
        TabView(selection: $selection) {
            ParentDashboardView()
                .tabItem {
                    Label(language.tr("Этот iPhone", "This iPhone"), systemImage: "iphone")
                }
            .accessibilityIdentifier("parentLocalTab")
                .tag(Destination.local)

            NavigationStack {
                FamilyLinkView(role: .parent)
            }
            .tabItem {
                Label(language.tr("iPhone ребёнка", "Child’s iPhone"), systemImage: "link")
            }
            .accessibilityIdentifier("parentDevicesTab")
            .tag(Destination.child)

            NavigationStack {
                GuardianToolsView()
            }
            .tabItem {
                Label(language.tr("Разделы", "Sections"), systemImage: "square.grid.2x2")
            }
            .accessibilityIdentifier("parentToolsTab")
            .tag(Destination.tools)
        }
        .onAppear { selection = remote || !link.archive.entries.isEmpty ? .child : .local }
        .onChange(of: selection) { target in
            if target == .local { remote = false }
            if target == .child { remote = true }
        }
    }
}

private struct GuardianToolsView: View {
    @ObservedObject private var language = LocalizationManager.shared

    var body: some View {
        List {
            Section(language.tr("Семья и аккаунт", "Family and account")) {
                NavigationLink {
                    ChildProfilesView()
                } label: {
                    Label(language.tr("Профили детей", "Child profiles"), systemImage: "person.2")
                }
                .accessibilityIdentifier("openProfiles")
                Text(language.tr("Откройте вкладку «iPhone ребёнка», чтобы подключить устройство к профилю.",
                                 "Use the Child’s iPhone tab to link a device to a profile."))
                    .font(.caption).foregroundStyle(.secondary)
                NavigationLink {
                    OptionalFeaturesSettingsView()
                } label: {
                    Label(language.tr("Безопасность и опции", "Security and options"), systemImage: "lock.shield")
                }
                NavigationLink {
                    PaywallView()
                } label: {
                    Label(language.tr("Подписка Pro", "Pro subscription"), systemImage: "star")
                }
            }
            Section(language.tr("Данные этого iPhone", "Data on this iPhone")) {
                NavigationLink {
                    StatisticsView()
                } label: {
                    Label(language.tr("Статистика и правила", "Statistics and rules"), systemImage: "chart.bar")
                }
                NavigationLink {
                    ParentRewardsDashboardView()
                } label: {
                    Label(language.tr("Задания и награды", "Quests and rewards"), systemImage: "trophy")
                }
                Text(language.tr("Здесь показаны данные этого iPhone. Для удалённых заданий откройте «iPhone ребёнка» и выберите профиль.",
                                 "These sections use this iPhone’s data. For remote quests, open Child’s iPhone and select a profile."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(language.tr("Разделы опекуна", "Guardian sections"))
    }
}

struct FamilyLinkView: View {
    let role: UserRole
    @ObservedObject private var profiles = ChildProfileService.shared
    @ObservedObject private var family = FamilyLink.shared
    @ObservedObject private var language = LocalizationManager.shared

    var body: some View {
        if family.blocked {
            Text(language.tr("Не удалось прочитать или сохранить связи. Перезапустите приложение. Новые привязки заблокированы.",
                             "Could not read or save connections. Restart the app. New links are blocked."))
                .padding()
        } else if let existing = family.archive.entries.first, existing.identity.role != role {
            Text(language.tr("На этом iPhone выбрана другая роль.", "This iPhone is linked in another role."))
        } else if role == .parent {
            if profiles.storageError {
                Text(language.tr("Не удалось загрузить профили. Повторите после разблокировки iPhone.",
                                 "Could not load profiles. Unlock the iPhone and try again."))
            } else {
                ChildDevicesView()
            }
        } else {
            DeviceForm(role: role, link: family.device(for: nil), name: nil)
        }
    }
}

private struct ChildDevicesView: View {
    @ObservedObject private var family = FamilyLink.shared
    @ObservedObject private var profiles = ChildProfileService.shared
    @ObservedObject private var language = LocalizationManager.shared
    @State private var assignment: Assignment?
    @State private var assignmentFailed = false

    private struct Assignment {
        let pair: UUID
        let profile: ChildProfile
    }

    private func tr(_ ru: String, _ en: String) -> String { language.tr(ru, en) }

    private var unassigned: [LinkState] {
        let ids = Set(profiles.profiles.map(\.id))
        return family.archive.entries.filter { entry in
            entry.profileID.map { !ids.contains($0) } ?? true
        }
    }

    var body: some View {
        List {
            if unassigned.isEmpty {
                FamilySummary {
                    SummaryHeading(icon: "link", title: tr("Семья", "Family"),
                                   value: tr("iPhone ребёнка", "Child’s iPhone"))
                    Text(family.archive.entries.isEmpty
                         ? tr("Выберите профиль и создайте приглашение для детского iPhone.",
                              "Choose a profile to invite a child’s iPhone.")
                         : tr("Откройте профиль, чтобы проверить связь, правила и задания.",
                              "Choose a profile to review its connection, rules and quests."))
                        .font(.subheadline)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            ForEach(unassigned, id: \.identity.pair) { entry in
                Section(tr("Связь без профиля", "Unassigned connection")) {
                    Text("ID · " + String(entry.identity.pair.uuidString.prefix(8)))
                    Text(tr("Сверьте ID на детском iPhone в разделе «Связь с опекуном». Выберите профиль для этой связи. Правила и очередь сохранятся.",
                            "Match the ID under Guardian connection on the child’s iPhone. Assign this connection to keep its rules and queue."))
                        .font(.caption)
                    ForEach(profiles.profiles) { profile in
                        if family.archive.entry(for: profile.id) == nil {
                            Button(profile.name) { assignment = Assignment(pair: entry.identity.pair, profile: profile) }
                        }
                    }
                }
            }
            Section {
                ForEach(profiles.profiles) { profile in
                    let device = family.device(for: profile.id)
                    NavigationLink {
                        DeviceForm(role: .parent, link: device, name: profile.name)
                            .id(device.id)
                            .onAppear { profiles.selectActiveProfile(id: profile.id) }
                    } label: {
                        DeviceRow(profile: profile, link: device)
                    }
                    .disabled(!unassigned.isEmpty && device.state == nil)
                }
            } header: {
                Text(tr("Выберите ребёнка", "Select a child"))
            } footer: {
                Text(tr("Для каждого профиля нужен отдельный iPhone и отдельная учётная запись iCloud. Отправленные правила сохраняются при смене профиля.",
                        "Each profile needs its own iPhone and iCloud account. Sent rules are kept when you switch profiles."))
            }
            NavigationLink {
                ChildProfilesView()
            } label: {
                Label(tr("Управление профилями", "Manage profiles"), systemImage: "person.2")
            }
        }
        .navigationTitle(tr("Устройства детей", "Children’s devices"))
        .navigationBarTitleDisplayMode(.inline)
        .task { _ = await family.refresh() }
        .refreshable { _ = await family.refresh() }
        .confirmationDialog(tr("Назначить связь выбранному профилю?", "Assign connection to this profile?"),
                            isPresented: Binding(get: { assignment != nil }, set: { if !$0 { assignment = nil } }),
                            titleVisibility: .visible, presenting: assignment) { choice in
            Button(choice.profile.name + " · " + String(choice.pair.uuidString.prefix(8))) {
                do { try family.assign(pair: choice.pair, to: choice.profile.id) }
                catch { assignmentFailed = true }
            }
        }
        .alert(tr("Не удалось назначить профиль. Дождитесь обновления и повторите попытку.",
                  "Could not assign profile. Wait for refresh to finish and try again."), isPresented: $assignmentFailed) {
            Button("OK", role: .cancel) {}
        }
    }
}

private struct DeviceRow: View {
    let profile: ChildProfile
    @ObservedObject var link: DeviceLink
    @ObservedObject private var language = LocalizationManager.shared
    private func tr(_ ru: String, _ en: String) -> String { language.tr(ru, en) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(profile.name).font(.headline)
            } icon: {
                Image(systemName: profile.avatarSymbol)
                    .font(.title2)
                    .foregroundStyle(profile.color.swiftUIColor)
            }
            if let state = link.state {
                Text("ID · " + String(state.identity.pair.uuidString.prefix(8)) + " · " + status(state))
                    .foregroundStyle(.secondary)
                if !state.submitted.isEmpty {
                    Label(tr("Заданий на проверке — ", "Quests to review — ") + String(state.submitted.count), systemImage: "checklist")
                }
                if state.receipt.request != nil && state.receipt.request != state.latest?.handledRequest &&
                    state.latest?.disconnect != true {
                    Label(tr("Просит ещё 30 минут", "Requests 30 more minutes"), systemImage: "clock")
                }
            } else {
                Text(tr("Подключить iPhone", "Connect iPhone")).foregroundStyle(Color.accentColor)
            }
            if link.failure != nil {
                Text(tr("Проверьте связь", "Check connection")).foregroundStyle(.red)
            }
        }
        .font(.subheadline)
        .padding(.vertical, 6)
    }

    private func status(_ state: LinkState) -> String {
        if state.needsRecoverySetup { return tr("Нужен новый резервный код", "New recovery code required") }
        if !state.connected { return tr("Приглашение", "Invited") }
        if state.outbox.pending != nil { return tr("В очереди", "Queued") }
        if state.lastSent?.stamp != state.receipt.stamp { return tr("Ожидаем ответа", "Awaiting reply") }
        if state.receipt.result == .released { return tr("Правила сняты", "Rules removed") }
        if state.receipt.result == .permissionRequired { return tr("Нужно разрешение", "Permission required") }
        if state.receipt.result == .failed { return tr("Ошибка правил", "Rules failed") }
        return tr("Связь установлена", "Paired")
    }
}

private struct DeviceForm: View {
    let role: UserRole
    @ObservedObject var link: DeviceLink
    let name: String?
    @ObservedObject private var language = LocalizationManager.shared
    @State private var email = ""
    @State private var code = ""
    @State private var releaseTarget: LinkState?
    @State private var confirmJoin = false
    @State private var showRecovery = false

    private func tr(_ ru: String, _ en: String) -> String { language.tr(ru, en) }

    var body: some View {
        Form {
            if let state = link.state, state.identity.role == role {
                status(state)
                if !state.connected {
                    invitation(state)
                } else if role == .parent {
                    if state.latest?.disconnect != true {
                        recoverySection(state)
                    }
                    if state.latest?.disconnect != true && !state.needsRecoverySetup {
                        Section {
                            NavigationLink {
                                LinkedQuestsView(link: link, pair: state.identity.pair, role: .parent, name: name)
                            } label: {
                                Label(tr("Задания и награды", "Quests and rewards"), systemImage: "trophy")
                                    .badge(state.submitted.count)
                            }
                        }
                        RemoteEditor(state: state, link: link, name: name ?? "")
                            .id([state.identity.pair, state.latest?.stamp.change, state.receipt.request])
                    }
                    Section {
                        if state.lastSent?.disconnect == true {
                            if state.receipt.result == .released && state.receipt.stamp == state.lastSent?.stamp {
                                Button(tr("Завершить отключение", "Finish disconnecting")) { Task { await link.finish(pair: state.identity.pair) } }
                            } else {
                                Text(tr("Ожидаем снятия правил на iPhone ребёнка.", "Waiting for the child’s iPhone to remove rules."))
                            }
                        } else if state.outbox.pending == nil && !state.needsRecoverySetup {
                            Button(tr("Отключить устройство", "Disconnect device"), role: .destructive) { releaseTarget = state }
                        }
                    }
                } else if state.needsRecoverySetup {
                    Text(tr("Попросите опекуна создать новый резервный код. До этого правила приостановлены.",
                            "Ask your guardian to set a new recovery code. Rules are paused until then."))
                } else if state.receipt.result == .released {
                    Text(tr("После отключения у опекуна заверши отключение здесь.", "Finish here once the guardian has disconnected."))
                    Button(tr("Завершить отключение", "Finish disconnecting")) { Task { await link.finish(pair: state.identity.pair) } }
                } else {
                    Button(tr("Попросить ещё 30 минут", "Ask for 30 more minutes")) { Task { await link.ask(pair: state.identity.pair) } }
                        .disabled(state.receipt.request != nil || state.installing != nil)
                    if state.receipt.request != nil {
                        Text(state.dirty ? tr("В очереди", "Queued") : tr("Ожидаем ответа", "Waiting for a reply"))
                    }
                }
            } else if link.state == nil {
                setup
            } else {
                Text(tr("На этом iPhone выбрана другая роль.", "This iPhone is linked in another role."))
            }
            if let error = link.failure { Text(error.guidance(tr)).foregroundStyle(.red) }
            if link.state == nil {
                Section { diagnostics }
            }
            if link.working { ProgressView() }
        }
        .disabled(link.working)
        .navigationTitle(name ?? tr("Связь с опекуном", "Guardian connection"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await link.refresh() }
        .confirmationDialog(tr("Снять удалённые правила и отключить iPhone?", "Remove remote rules and disconnect?"),
                            isPresented: Binding(get: { releaseTarget != nil }, set: { if !$0 { releaseTarget = nil } }),
                            titleVisibility: .visible, presenting: releaseTarget) { target in
            Button(tr("Снять правила", "Remove rules") + " · " + (name ?? ""), role: .destructive) {
                Task { await link.publish(RemoteRules(), from: target, disconnect: true) }
            }
        }
        .confirmationDialog(tr("Опекун сможет управлять лимитами и блокировками. Продолжить?", "This guardian will control limits and blocking. Continue?"),
                            isPresented: $confirmJoin, titleVisibility: .visible) {
            Button(tr("Подключить", "Connect")) { Task { await link.join(email: email, code: code) } }
        }
    }

    private func recoverySection(_ state: LinkState) -> some View {
        Section(tr("Аварийное восстановление", "Emergency recovery")) {
            if let date = state.receipt.recoveredAt {
                Label(tr("Прежняя связь отключена — ", "Previous link disconnected — ") + date.formatted(),
                      systemImage: "exclamationmark.shield")
            }
            if state.needsRecoverySetup {
                Text(tr("Для возобновления управления создайте новый код и дождитесь подтверждения.",
                        "Create a new code and wait for confirmation to resume management."))
            }
            if state.recoveryConfirmed {
                Label(tr("Код подтверждён iPhone ребёнка", "Code confirmed by child’s iPhone"), systemImage: "checkmark.shield")
            } else if state.latest?.recovery != nil {
                Text(tr("Подтверждения ещё нет. Обновите FamilyGuard на обоих iPhone и проверьте связь.",
                        "Not confirmed yet. Update FamilyGuard on both phones and refresh the connection."))
            } else {
                Text(tr("Резервный код не настроен", "Recovery code not set up"))
            }
            Button(state.latest?.recovery == nil ? tr("Создать резервный код", "Create recovery code")
                                                  : tr("Заменить резервный код", "Replace recovery code")) {
                showRecovery = true
            }
            .disabled(state.outbox.pending != nil)
            .sheet(isPresented: $showRecovery) {
                RecoverySetupSheet(link: link, pair: state.identity.pair)
            }
        }
    }

    private var setup: some View {
        Section {
            Text(role == .parent
                 ? tr("Подключите один iPhone ребёнка из вашей семьи Apple. Введите адрес iCloud ребёнка.", "Connect one child’s iPhone in your Apple family. Enter the child’s iCloud email.")
                 : tr("Настраивайте вместе с опекуном. Введите его адрес iCloud и код с его iPhone.", "Set up together with your guardian. Enter their iCloud email and code from their iPhone."))
            TextField(tr("Адрес iCloud", "iCloud email"), text: $email)
                .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            if role == .child { codeField }
            Button(role == .parent ? tr("Создать приглашение", "Create invitation") : tr("Проверить приглашение", "Check invitation")) {
                if role == .parent { Task { await link.invite(email: email) } }
                else { confirmJoin = true }
            }
            .disabled(!email.contains("@") || (role == .child && code.isEmpty))
        }
    }

    private var codeField: some View {
        TextField(tr("Вставьте код", "Paste code"), text: $code)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
    }

    private func invitation(_ state: LinkState) -> some View {
        Section {
            Text(role == .parent
                 ? tr("Передайте код на iPhone ребёнка. В разделе «Связь с опекуном» введите его и получите ответный код.", "Send this code to the child’s iPhone. Enter it in Guardian connection to get the return code.")
                 : tr("Передайте ответный код опекуну. После настройки резервного кода или отправки правил нажмите «Обновить».", "Give your guardian the return code. Refresh after they set up recovery or send rules."))
            if role == .child && state.dirty {
                Text(tr("Нажмите «Обновить» перед передачей ответного кода.", "Refresh before sharing the return code."))
            } else {
                ShareLink(item: state.code) { Label(tr("Поделиться кодом", "Share code"), systemImage: "square.and.arrow.up") }
                Button(tr("Скопировать код", "Copy code")) {
                    UIPasteboard.general.setItems([["public.utf8-plain-text": state.code]],
                        options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                }
            }
            if role == .parent {
                codeField
                Button(tr("Подтвердить ответный код", "Confirm return code")) { Task { await link.confirm(code: code, pair: state.identity.pair) } }
                    .disabled(code.isEmpty)
                Button(tr("Отменить приглашение", "Cancel invitation"), role: .destructive) { Task { await link.finish(pair: state.identity.pair) } }
            } else if link.failure == .invitation {
                Button(tr("Убрать отменённое приглашение", "Clear cancelled invitation")) { Task { await link.finish(pair: state.identity.pair) } }
            }
        }
    }

    private var diagnostics: some View {
        NavigationLink {
            LinkDiagnosticsView(link: link, role: role)
        } label: {
            Label(tr("Диагностика связи", "Connection diagnostics"), systemImage: "waveform.path.ecg")
        }
        .accessibilityIdentifier("openLinkDiagnostics")
    }

    private func status(_ state: LinkState) -> some View {
        Section {
            Label(tr("Связь", "Link") + " · " + String(state.identity.pair.uuidString.prefix(8)), systemImage: "link")
            Text(summary(state)).font(.subheadline)
            if state.receipt.result == .permissionRequired {
                Text(role == .parent
                     ? tr("Проверьте доступ к Экранному времени на iPhone ребёнка. После отзыва доступа заново выберите приложения и отправьте правила.",
                          "Check Screen Time access on the child’s iPhone. After revocation, select the apps again and resend the rules.")
                     : tr("Попросите опекуна проверить доступ к Экранному времени и повторно отправить правила.",
                          "Ask your guardian to check Screen Time access and resend the rules."))
                    .foregroundStyle(.red)
            }
            if role == .parent, let reportedAt = state.reportedAt {
                Text(tr("Последний ответ iPhone ребёнка в iCloud — ", "Last child reply in iCloud — ") + reportedAt.formatted())
                    .font(.caption)
            }
            if let date = link.lastCheck {
                Text(tr("Последняя проверка iCloud — ", "Last iCloud check — ") + date.formatted()).font(.caption)
            }
            if link.backgroundUnavailable { Text(tr("Откройте приложение на обоих телефонах для обновления.", "Open the app on both phones to refresh.")) }
            diagnostics
            if role == .child || state.connected {
                Button(tr("Обновить", "Refresh")) { Task { await link.refresh() } }
            }
        }
    }

    private func summary(_ state: LinkState) -> String {
        if state.needsRecoverySetup && state.connected {
            return tr("После восстановления правила приостановлены.", "Rules paused after recovery.")
        }
        if let applying = state.installing, applying.stamp != state.receipt.stamp {
            return tr("Применение правил прервано. Обновите связь.", "Rule installation was interrupted. Refresh the connection.")
        }
        if state.outbox.pending != nil || state.dirty { return tr("В очереди. Повтор при обновлении.", "Queued. Will retry on refresh.") }
        if !state.connected { return tr("Привязка не завершена", "Pairing in progress") }
        if role == .parent {
            guard let last = state.lastSent else { return tr("Отправьте первое правило", "Send your first rule") }
            if last.stamp != state.receipt.stamp { return tr("Отправлено. Ждём ответ iPhone.", "Sent. Waiting for the iPhone.") }
        }
        switch state.receipt.result {
        case .ready: return tr("Ожидаем правила", "Waiting for rules")
        case .installed:
            if role == .parent {
                return tr("iPhone ребёнка подтвердил принятие правил. Текущее состояние защиты может измениться.",
                          "The child’s iPhone acknowledged the rules. Current protection may have changed.")
            }
            return tr("Настройки Screen Time приняты", "Screen Time settings accepted")
        case .failed: return tr("Не удалось применить все правила", "Some rules could not be applied")
        case .permissionRequired: return tr("Защита не подтверждена", "Protection unconfirmed")
        case .released: return tr("Удалённые правила сняты", "Remote rules removed")
        }
    }
}

extension LinkFailure {
    func guidance(_ tr: (String, String) -> String) -> String {
        switch self {
        case .account: return tr("Войдите в исходную учётную запись iCloud.", "Sign in to the original iCloud account.")
        case .rewardLimit: return tr("Суммарная пауза не может превышать 24 часа.", "The total pause cannot exceed 24 hours.")
        case .duplicatePeer: return tr("Эта учётная запись iCloud уже связана с другим профилем.", "This iCloud account is already linked to another profile.")
        case .invitation: return tr("Проверьте код, адрес iCloud и доступ к приглашению.", "Check the code, iCloud email and invitation access.")
        case .authorization: return tr("Проверьте роль и разрешение Screen Time.", "Check role and Screen Time access.")
        case .conflict: return tr("Конфликт настроек. Проверьте локальные правила и состояние связи на обоих iPhone.", "Conflict. Check local rules and connection on both phones.")
        case .invalidRules, .monitoring: return tr("Проверьте правила, выбор приложений и число расписаний (до 19 правил).", "Check selected apps and rules (up to 19 rules).")
        case .storage: return tr("Не удалось сохранить состояние связи.", "Could not save link state.")
        case .unavailable: return tr("iCloud недоступен. Проверьте сеть и настройку iCloud на iPhone.", "iCloud unavailable. Check your network and iCloud setup on iPhone.")
        }
    }
}
