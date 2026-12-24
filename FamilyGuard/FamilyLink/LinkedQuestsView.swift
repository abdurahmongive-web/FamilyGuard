import SwiftUI

struct LinkedQuestsView: View {
    @ObservedObject var link: DeviceLink
    let pair: UUID
    let role: UserRole
    let name: String?
    @ObservedObject private var language = LocalizationManager.shared
    @State private var title = ""
    @State private var minutes = 30
    @State private var review: Review?
    @State private var saving = false
    @State private var failed = false

    private struct Review {
        let state: LinkState
        let task: FamilyQuest
        let decision: FamilyQuest.Decision
    }

    private func tr(_ ru: String, _ en: String) -> String { language.tr(ru, en) }

    var body: some View {
        List {
            if let state = link.state, state.identity.pair == pair, state.identity.role == role,
               state.questMessage?.disconnect != true {
                connection(state)
                let tasks = state.questMessage?.quests?.tasks ?? []
                if role == .parent && state.canChangeQuests { creator(state, count: tasks.filter { $0.decision == nil }.count) }
                taskList(tasks, state: state)
            } else {
                Text(tr("Связь завершена.", "Connection closed."))
            }
        }
        .navigationTitle(name ?? tr("Мои задания", "My quests"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await link.refresh() }
        .confirmationDialog(tr("Подтвердите решение", "Confirm decision"),
                            isPresented: Binding(get: { review != nil }, set: { if !$0 { review = nil } }),
                            titleVisibility: .visible, presenting: review) { item in
            Button(decisionTitle(item)) { perform(.decide(item.task.id, item.decision), state: item.state) }
            Button(tr("Назад", "Back"), role: .cancel) {}
        } message: { item in
            Text((name ?? "") + " · " + item.task.title)
        }
        .alert(tr("Изменение не сохранено", "Change not saved"), isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(link.failure == .rewardLimit
                 ? tr("Вместе с наградой пауза превысит 24 часа. Одобрите задание позже.",
                      "The combined pause would exceed 24 hours. Approve this quest later.")
                 : tr("Проверьте состояние связи и обновите список.", "Check the connection and refresh the list."))
        }
    }

    private func connection(_ state: LinkState) -> some View {
        Section {
            if let name { Label(name, systemImage: "person.crop.circle") }
            if link.working || saving { ProgressView() }
            if state.dirty || state.outbox.pending != nil {
                Label(tr("В очереди на отправку", "Queued for delivery"), systemImage: "clock")
            } else if !state.connected || state.questMessage == nil {
                Text(role == .parent
                     ? tr("Сначала отправьте первые правила для этого профиля.", "Send the first rules for this profile first.")
                     : tr("Дождись первых правил от опекуна.", "Wait for the first rules from your guardian."))
            } else if state.receipt.stamp != state.questMessage?.stamp {
                Text(tr("Ожидаем подтверждения с детского iPhone.", "Waiting for confirmation from the child’s iPhone."))
            } else if state.receipt.result != .installed {
                Text(tr("Правила пока не применены. Проверьте связь и доступ к Экранному времени.",
                        "Rules have not been applied yet. Check the connection and Screen Time permission."))
            } else if state.receipt.submittedQuests == nil {
                Text(tr("Обновите FamilyGuard на обоих iPhone и откройте приложение на детском устройстве.",
                        "Update FamilyGuard on both iPhones and open the app on the child’s device."))
            }
            if link.failure != nil {
                Text(tr("Проверьте связь с iCloud. Сохранённые изменения останутся в очереди.",
                        "Check iCloud connectivity. Saved changes stay queued.")).foregroundStyle(.orange)
            }
            Button(tr("Обновить", "Refresh")) { Task { await link.refresh() } }
                .disabled(link.working || saving)
        } footer: {
            Text(tr("Награда продлевает паузу дневных лимитов с момента одобрения, даже если iPhone без сети. Расписания и ручные блокировки остаются в силе.",
                    "Rewards extend the daily limit pause from approval time, even offline. Schedules and manual blocks still apply."))
        }
    }

    private func creator(_ state: LinkState, count: Int) -> some View {
        Section(tr("Новое задание", "New quest")) {
            if count >= QuestBoard.activeLimit {
                Text(tr("Сначала завершите одно из 50 открытых заданий.", "Finish one of the 50 open quests first."))
            } else {
                TextField(tr("Что нужно сделать?", "What should be done?"), text: $title, axis: .vertical)
                    .lineLimit(1...4)
                if title.utf8.count > 512 {
                    Text(tr("Сократите текст задания.", "Shorten the quest title.")).foregroundStyle(.orange)
                }
                Stepper("+\(minutes) " + tr("мин", "min"), value: $minutes, in: 5...480, step: 5)
                Button(tr("Отправить задание", "Send quest")) { perform(.create(title, minutes), state: state) }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.utf8.count > 512)
            }
        }
        .disabled(link.working || saving)
    }

    @ViewBuilder
    private func taskList(_ tasks: [FamilyQuest], state: LinkState) -> some View {
        let open = tasks.filter { $0.decision == nil }
        let history = tasks.filter { $0.decision != nil }
        Section(tr("Активные задания", "Active quests")) {
            if open.isEmpty { Text(tr("Пока нет заданий", "No open quests")).foregroundStyle(.secondary) }
            ForEach(open) { task in
                VStack(alignment: .leading, spacing: 8) {
                    heading(task)
                    if state.submitted.contains(task.id) {
                        Label(tr("На проверке", "Awaiting review"), systemImage: "clock")
                        if role == .parent {
                            Button(tr("Одобрить", "Approve")) { review = Review(state: state, task: task, decision: .approved) }
                            Button(tr("Отклонить", "Reject"), role: .destructive) {
                                review = Review(state: state, task: task, decision: .rejected)
                            }
                        }
                    } else if role == .child {
                        Button(tr("Я выполнил", "I did it")) { perform(.submit(task.id), state: state) }
                    } else {
                        Button(tr("Отменить задание", "Cancel quest"), role: .destructive) {
                            review = Review(state: state, task: task, decision: .cancelled)
                        }
                    }
                }
                .buttonStyle(.borderless)
                .disabled(!state.canChangeQuests || link.working || saving)
            }
        }
        if !history.isEmpty {
            Section(tr("История · последние 100 решений", "History · last 100 decisions")) {
                ForEach(history) { task in
                    VStack(alignment: .leading, spacing: 6) {
                        heading(task)
                        if let end = task.bonusUntil {
                            Text(tr("Одобрено. Пауза назначена до ", "Approved. Pause scheduled until ") + end.formatted())
                        } else {
                            Text(task.decision == .rejected ? tr("Отклонено", "Rejected") : tr("Отменено", "Cancelled"))
                        }
                        if let date = task.decidedAt { Text(date.formatted()).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }

    private func heading(_ task: FamilyQuest) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(task.title).font(.headline)
            Text("+\(task.minutes) " + tr("мин", "min") + " · " + task.createdAt.formatted())
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func decisionTitle(_ review: Review) -> String {
        switch review.decision {
        case .approved: return tr("Одобрить", "Approve") + " · +\(review.task.minutes) " + tr("мин", "min")
        case .rejected: return tr("Отклонить", "Reject")
        case .cancelled: return tr("Отменить задание", "Cancel quest")
        }
    }

    private func perform(_ action: QuestAction, state: LinkState) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            guard await link.changeQuest(action, from: state) else { failed = true; return }
            if case .create = action { title = "" }
        }
    }
}
