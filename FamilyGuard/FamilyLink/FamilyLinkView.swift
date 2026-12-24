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
                .tag(Destination.local)

            NavigationStack {
                FamilyLinkView(role: .parent)
            }
            .tabItem {
                Label(language.tr("iPhone ребёнка", "Child’s iPhone"), systemImage: "link")
            }
            .tag(Destination.child)

            NavigationStack {
                GuardianToolsView()
            }
            .tabItem {
                Label(language.tr("Разделы", "Sections"), systemImage: "square.grid.2x2")
            }
            .tag(Destination.tools)
        }
        .onAppear { selection = remote || link.state != nil ? .child : .local }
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
                Text(language.tr("Профили пока не привязаны к отдельным iPhone.",
                                 "Profiles are not yet linked to separate iPhones."))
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
                Text(language.tr("Эти разделы используют данные этого iPhone. Статистика и задания детского iPhone здесь пока не появляются.",
                                 "These sections use data on this iPhone. Child iPhone statistics and quests do not appear here yet."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(language.tr("Разделы опекуна", "Guardian sections"))
    }
}

struct FamilyLinkView: View {
    let role: UserRole
    @ObservedObject private var link = FamilyLink.shared
    @ObservedObject private var language = LocalizationManager.shared
    @State private var email = ""
    @State private var code = ""
    @State private var confirmRelease = false
    @State private var confirmJoin = false

    private func tr(_ ru: String, _ en: String) -> String { language.tr(ru, en) }

    var body: some View {
        Form {
            if let state = link.state, state.identity.role == role {
                status(state)
                if !state.connected {
                    invitation(state)
                } else if role == .parent {
                    if state.latest?.disconnect != true {
                        RemoteEditor(state: state)
                            .id(state.latest?.stamp.change)
                    }
                    Section {
                        if state.lastSent?.disconnect == true {
                            if state.receipt.result == .released && state.receipt.stamp == state.lastSent?.stamp {
                                Button(tr("Завершить отключение", "Finish disconnecting")) { Task { await link.finish() } }
                            } else {
                                Text(tr("Ожидаем снятия правил на iPhone ребёнка.", "Waiting for the child’s iPhone to remove rules."))
                            }
                        } else if state.outbox.pending == nil {
                            Button(tr("Отключить устройство", "Disconnect device"), role: .destructive) { confirmRelease = true }
                        }
                    }
                } else if state.receipt.result == .released {
                    Text(tr("После отключения у опекуна заверши отключение здесь.", "Finish here once the guardian has disconnected."))
                    Button(tr("Завершить отключение", "Finish disconnecting")) { Task { await link.finish() } }
                } else {
                    Button(tr("Попросить ещё 30 минут", "Ask for 30 more minutes")) { Task { await link.ask() } }
                        .disabled(state.receipt.request != nil)
                    if state.receipt.request != nil {
                        Text(state.dirty ? tr("В очереди", "Queued") : tr("Ожидаем ответа", "Waiting for a reply"))
                    }
                }
            } else if link.state == nil {
                setup
            } else {
                Text(tr("На этом iPhone выбрана другая роль.", "This iPhone is linked in another role."))
            }
            if let error = link.failure { Text(message(error)).foregroundStyle(.red) }
            if link.working { ProgressView() }
        }
        .disabled(link.working)
        .navigationTitle(role == .parent ? tr("iPhone ребёнка", "Child’s iPhone") : tr("Связь с опекуном", "Guardian connection"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await link.refresh() }
        .confirmationDialog(tr("Снять удалённые правила и отключить iPhone?", "Remove remote rules and disconnect?"),
                            isPresented: $confirmRelease, titleVisibility: .visible) {
            Button(tr("Снять правила", "Remove rules"), role: .destructive) {
                Task { await link.publish(RemoteRules(), disconnect: true) }
            }
        }
        .confirmationDialog(tr("Опекун сможет управлять лимитами и блокировками. Продолжить?", "This guardian will control limits and blocking. Continue?"),
                            isPresented: $confirmJoin, titleVisibility: .visible) {
            Button(tr("Подключить", "Connect")) { Task { await link.join(email: email, code: code) } }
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
                 : tr("Передайте ответный код опекуну. После отправки первого правила нажмите «Обновить».", "Give this return code to your guardian. Refresh after they send the first rule."))
            ShareLink(item: state.code) { Label(tr("Поделиться кодом", "Share code"), systemImage: "square.and.arrow.up") }
            Button(tr("Скопировать код", "Copy code")) {
                UIPasteboard.general.setItems([["public.utf8-plain-text": state.code]],
                    options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
            }
            if role == .parent {
                codeField
                Button(tr("Подтвердить ответный код", "Confirm return code")) { Task { await link.confirm(code: code) } }
                    .disabled(code.isEmpty)
                Button(tr("Отменить приглашение", "Cancel invitation"), role: .destructive) { Task { await link.finish() } }
            } else if link.failure == .invitation {
                Button(tr("Убрать отменённое приглашение", "Clear cancelled invitation")) { Task { await link.finish() } }
            }
        }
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
            if role == .child || state.connected {
                Button(tr("Обновить", "Refresh")) { Task { await link.refresh() } }
            }
        }
    }

    private func summary(_ state: LinkState) -> String {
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

    private func message(_ error: LinkFailure) -> String {
        switch error {
        case .account: return tr("Войдите в исходную учётную запись iCloud.", "Sign in to the original iCloud account.")
        case .invitation: return tr("Проверьте код, адрес iCloud и доступ к приглашению.", "Check the code, iCloud email and invitation access.")
        case .authorization: return tr("Проверьте роль и разрешение Screen Time.", "Check role and Screen Time access.")
        case .conflict: return tr("Конфликт настроек. Проверьте локальные правила и состояние связи на обоих iPhone.", "Conflict. Check local rules and connection on both phones.")
        case .invalidRules, .monitoring: return tr("Проверьте правила, выбор приложений и число расписаний (до 19 правил).", "Check selected apps and rules (up to 19 rules).")
        case .storage: return tr("Не удалось сохранить состояние связи.", "Could not save link state.")
        case .unavailable: return tr("iCloud недоступен. Проверьте сеть и настройку iCloud на iPhone.", "iCloud unavailable. Check your network and iCloud setup on iPhone.")
        }
    }
}
