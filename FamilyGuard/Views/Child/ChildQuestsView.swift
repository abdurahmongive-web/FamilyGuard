// ChildQuestsView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Экран квестов для ребёнка. Ребёнок видит задания, написанные опекуном,
// нажимает "Я выполнил", а при одобрении видит праздничный экран победы!

import SwiftUI

public struct ChildQuestsView: View {
    @ObservedObject private var family = FamilyLink.shared
    @ObservedObject private var language = LocalizationManager.shared

    public init() {}

    public var body: some View {
        if family.blocked {
            Text(language.tr("Не удалось загрузить связь с опекуном.", "Could not load the guardian connection."))
        } else if let child = family.archive.entries.first, child.identity.role == .child {
            LinkedQuestsView(link: family.device(for: nil), pair: child.identity.pair, role: .child, name: nil)
        } else if family.archive.recovery != nil {
            Text(language.tr("Подключитесь к опекуну, чтобы получать задания.",
                             "Reconnect to your guardian to receive quests."))
        } else if family.archive.entries.isEmpty {
            LocalChildQuestsView()
        } else {
            Text(language.tr("Проверьте роль устройства.", "Check this device’s role."))
        }
    }
}

private struct LocalChildQuestsView: View {
    @ObservedObject private var profiles = ChildProfileService.shared
    @ObservedObject private var rewardService = ChoreRewardService.shared
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                
                FamilySummary(night: true) {
                    SummaryHeading(icon: "star.fill", title: localizationManager.tr("Мои задания", "My quests"),
                                   value: localizationManager.tr("Больше времени", "Earn extra time"))
                    Text(localizationManager.tr("Выполни задание и дождись подтверждения опекуна.",
                                                "Finish a quest and wait for your guardian’s approval."))
                        .font(.subheadline)
                }
                .padding(.horizontal, 16)

                let visible = rewardService.chores.filter { $0.belongs(to: profiles.activeProfile?.id) }
                if rewardService.storageError {
                    Text(localizationManager.tr("Не удалось прочитать задания. Откройте приложение снова.",
                                                "Could not load quests. Reopen the app."))
                } else if visible.isEmpty {
                    Text(localizationManager.tr("Новых заданий пока нет", "No quests yet"))
                        .foregroundStyle(.secondary)
                }
                // Список заданий для выполнения
                VStack(spacing: 14) {
                    ForEach(visible) { chore in
                        ChildChoreCard(chore: chore, localizationManager: localizationManager, onMarkDone: {
                            rewardService.markCompletedByChild(choreId: chore.id)
                        })
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(localizationManager.tr("Задания и награды", "Quests & rewards"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ChildChoreCard: View {
    let chore: ChoreTask
    @ObservedObject var localizationManager: LocalizationManager
    let onMarkDone: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize
    
    var body: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            ZStack {
                Circle()
                    .fill(Color.orange.opacity(0.12))
                    .frame(width: 44, height: 44)
                Image(systemName: "trophy.fill")
                    .foregroundColor(.orange)
            }
            
            VStack(alignment: .leading, spacing: 2) {
                Text(chore.title)
                    .font(.headline)
                Text(localizationManager.tr(
                    "+\(chore.rewardMinutes) минут в награду",
                    "+\(chore.rewardMinutes) minutes reward"
                ))
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(.green)
            }
            
            if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
            
            if chore.status == .pending {
                Button(action: onMarkDone) {
                    Text(localizationManager.tr("Я выполнил!", "I Did It!"))
                        .font(.caption)
                        .fontWeight(.bold)
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Color.indigo)
                        .cornerRadius(10)
                }
            } else if chore.status == .waitingApproval {
                Text(localizationManager.tr("На проверке ⏳", "Pending Review ⏳"))
                    .font(.caption)
                    .foregroundColor(.orange)
            } else if chore.status == .approved {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
                    .font(.title3)
                    .accessibilityLabel(localizationManager.tr("Одобрено", "Approved"))
            } else if chore.status == .rejected {
                Text(localizationManager.tr("Отклонено", "Rejected"))
                    .font(.caption)
                    .foregroundColor(.red)
            }
        }
        .familyCard()
    }
}
