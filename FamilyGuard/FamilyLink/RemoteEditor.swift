import SwiftUI
import FamilyControls

struct RemoteEditor: View {
    let state: LinkState
    @State private var rules: RemoteRules
    @State private var selection: FamilyActivitySelection
    @State private var picker = false
    @State private var answer = false
    @ObservedObject private var link: DeviceLink
    let name: String
    @ObservedObject private var language = LocalizationManager.shared
    private let readable: Bool

    init(state: LinkState, link: DeviceLink, name: String) {
        self.link = link
        self.name = name
        self.state = state
        let decoded = state.latest.flatMap { try? JSONDecoder().decode(RemoteRules.self, from: $0.rules) }
        readable = state.latest == nil || decoded != nil
        _rules = State(initialValue: decoded ?? RemoteRules())
        _selection = State(initialValue: decoded?.block ?? FamilyActivitySelection())
    }

    private func tr(_ ru: String, _ en: String) -> String { language.tr(ru, en) }

    var body: some View {
        Group {
            if !readable {
                Text(tr("Не удалось прочитать правила.", "Could not read rules."))
            } else {
                controls
                limits
                schedules
                Section {
                    Button(tr("Отправить правила", "Send rules") + " · " + name) {
                        Task { await link.publish(rules, from: state, answer: answer) }
                    }
                    .buttonStyle(.borderedProminent)
                    Text(tr("Изменения действуют после отправки и получения на iPhone ребёнка. При задержке откройте FamilyGuard на нём.",
                            "Changes take effect after the child’s iPhone receives them. If delayed, open FamilyGuard there."))
                        .font(.caption)
                }
            }
        }
        .disabled(state.outbox.pending != nil)
    }

    private var controls: some View {
        Section(tr("Изменения для ребёнка", "Changes for child")) {
            Text(tr("Правила отправляются на привязанный iPhone ребёнка после нажатия «Отправить правила».",
                    "Rules go to the linked child’s iPhone after you tap Send rules."))
                .font(.caption).foregroundStyle(.secondary)
            Button(tr("Выбрать и заблокировать приложения", "Select apps to block")) { picker = true }
                .familyActivityPicker(isPresented: $picker, selection: $selection)
                .onChange(of: picker) { visible in
                    if !visible && (!selection.applicationTokens.isEmpty || !selection.categoryTokens.isEmpty ||
                                     !selection.webDomainTokens.isEmpty) { rules.block = selection }
                }
            if let block = rules.block {
                let count = block.applicationTokens.count + block.categoryTokens.count + block.webDomainTokens.count
                Text(tr("К блокировке выбрано \(count)", "\(count) selected for blocking"))
                Button(tr("Снять ручную блокировку", "Clear manual block")) {
                    rules.block = nil
                    selection = FamilyActivitySelection()
                }
            }
            if state.receipt.request != nil && state.receipt.request != state.latest?.handledRequest {
                Text(tr("Ребёнок просит 30 минут", "Child requests 30 minutes"))
                Button(tr("Отклонить просьбу", "Decline request")) { answer = true }
                if answer { Text(tr("Ответ будет отправлен с правилами", "Reply will be sent with rules")) }
            }
            Button(tr("Снять дневной лимит на 30 минут", "Pause daily limits for 30 minutes")) {
                rules.bonusUntil = Date().addingTimeInterval(1800)
                answer = state.receipt.request != nil
            }
            if let end = rules.bonusUntil, end > Date() {
                Text(tr("Дневная пауза до ", "Daily limits paused until ") + end.formatted())
                Button(tr("Отменить паузу", "Cancel pause")) { rules.bonusUntil = nil }
            }
        }
    }

    private var limits: some View {
        Section(tr("Дневные лимиты", "Daily limits")) {
            ForEach(rules.limits) { limit in
                NavigationLink(limit.name + " · " + limit.formattedLimit) {
                    LimitEditorView(existingLimit: limit, remote: true) { updated in
                        if let index = rules.limits.firstIndex(where: { $0.id == updated.id }) {
                            rules.limits[index] = updated
                        }
                    }
                }
            }.onDelete { rules.limits.remove(atOffsets: $0) }
            NavigationLink(tr("Добавить лимит", "Add limit")) {
                LimitEditorView(remote: true) { rules.limits.append($0) }
            }
        }
    }

    private var schedules: some View {
        Section(tr("Расписания", "Schedules")) {
            ForEach(rules.schedules) { schedule in
                NavigationLink(schedule.name + " · " + schedule.formattedTimeRange) {
                    ScheduleEditorView(existingSchedule: schedule, remote: true) { updated in
                        if let index = rules.schedules.firstIndex(where: { $0.id == updated.id }) {
                            rules.schedules[index] = updated
                        }
                    }
                }
            }.onDelete { rules.schedules.remove(atOffsets: $0) }
            NavigationLink(tr("Добавить расписание", "Add schedule")) {
                ScheduleEditorView(remote: true) { rules.schedules.append($0) }
            }
        }
    }
}
