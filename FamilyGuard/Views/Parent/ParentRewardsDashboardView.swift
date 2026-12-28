// ParentRewardsDashboardView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Экран опекуна для управления заданиями и подтверждения наград ребёнку.

import SwiftUI

public struct ParentRewardsDashboardView: View {
    @ObservedObject private var rewardService = ChoreRewardService.shared
    @ObservedObject private var localizationManager = LocalizationManager.shared
    @State private var showCreateSheet = false
    
    @State private var bonusFailed = false

    public init() {}
    
    public var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                
                FamilySummary {
                    SummaryHeading(icon: "iphone", title: localizationManager.tr("Этот iPhone", "This iPhone"),
                                   value: localizationManager.tr("Задания и награды", "Quests & rewards"))
                    Text(localizationManager.tr(
                        "Чтобы отправить задание на другой телефон, откройте «iPhone ребёнка» → профиль → «Задания и награды».",
                        "To send a quest to another phone, open Child’s iPhone → profile → Quests and rewards."
                    ))
                    .font(.subheadline)
                }
                .padding(.horizontal, 16)

                // Кнопка создания нового кастомного задания
                Button(action: { showCreateSheet = true }) {
                    HStack {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                        Text(localizationManager.tr("Создать своё задание", "Create Custom Quest"))
                            .font(.headline)
                        Spacer()
                    }
                    .padding(16)
                    .background(Color.blue.opacity(0.12))
                    .foregroundColor(.blue)
                    .cornerRadius(16)
                }
                .accessibilityIdentifier("openQuestCreator")
                .buttonStyle(PlainButtonStyle())
                .padding(.horizontal, 16)

                
                // Список заданий
                VStack(alignment: .leading, spacing: 14) {
                    Text(localizationManager.tr("Активные задания и награды", "Active Quests & Rewards"))
                        .font(.headline)
                        .padding(.horizontal, 16)
                    
                    if rewardService.storageError {
                        Text(localizationManager.tr("Не удалось сохранить или прочитать задания. Снова откройте приложение.",
                                                    "Could not save or read quests. Reopen the app."))
                    } else if rewardService.chores.isEmpty {
                        Text(localizationManager.tr("Создайте первое задание для этого iPhone.", "Create your first quest for this iPhone."))
                            .foregroundStyle(.secondary).padding(.horizontal, 16)
                    }
                    ForEach(rewardService.chores) { chore in
                        ChoreRowView(chore: chore, localizationManager: localizationManager, onApprove: {
                            bonusFailed = !rewardService.approveChore(choreId: chore.id)
                        }, onReject: {
                            rewardService.rejectChore(choreId: chore.id)
                        }, onDelete: {
                            rewardService.deleteChore(choreId: chore.id)
                        })
                    }
                }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(localizationManager.tr("Задания", "Quests"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(localizationManager.bonusFailureMessage, isPresented: $bonusFailed) {
            Button("OK", role: .cancel) {}
        }
        .sheet(isPresented: $showCreateSheet) {
            ParentChoreCreatorSheet()
        }
    }
}

private struct ChoreRowView: View {
    @ObservedObject private var profiles = ChildProfileService.shared
    let chore: ChoreTask
    @ObservedObject var localizationManager: LocalizationManager
    let onApprove: () -> Void
    let onReject: () -> Void
    let onDelete: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(chore.title)
                        .font(.headline)
                        .foregroundColor(.primary)

                    let recipient = profiles.profiles.first { $0.id == chore.assignedChildID }
                    let name = recipient?.name ?? chore.assignedChildName
                    Text(localizationManager.tr("Для: \(name)", "For: \(name)"))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    if recipient == nil {
                        Text(localizationManager.tr("Профиль не определён. Создайте задание заново для нужного ребёнка.",
                                                     "Profile unavailable. Recreate this quest for the intended child."))
                            .font(.caption).foregroundStyle(.orange)
                    } else if chore.status == .waitingApproval && !chore.belongs(to: profiles.activeProfile?.id) {
                        Text(localizationManager.tr("Для награды выберите этот профиль в разделе «Профили детей».",
                                                     "Select this profile in Child Profiles to grant the reward."))
                            .font(.caption)
                    }
                    
                    Text(localizationManager.tr(
                        "Награда: +\(chore.rewardMinutes) минут экранного времени",
                        "Reward: +\(chore.rewardMinutes) minutes screen time"
                    ))
                        .font(.caption)
                        .foregroundColor(.green)
                        .fontWeight(.semibold)
                }
                
                Spacer()
                
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(localizationManager.tr("Удалить задание", "Delete quest"))
            }
            
            // Статус и кнопка одобрения
            HStack {
                switch chore.status {
                case .pending:
                    Text(localizationManager.tr("Ждёт выполнения ребёнком", "Waiting for child"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                case .waitingApproval:
                    HStack(spacing: 8) {
                        Text(localizationManager.tr("Ребёнок выполнил! 🎉", "Child completed! 🎉"))
                            .font(.caption)
                            .fontWeight(.bold)
                            .foregroundColor(.orange)
                        
                        Spacer()
                        
                        Button(action: onReject) {
                            Text(localizationManager.tr("Отклонить", "Reject"))
                                .font(.caption)
                                .fontWeight(.semibold)
                                .foregroundColor(.red)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Color.red.opacity(0.12))
                                .cornerRadius(10)
                        }
                        
                        Button(action: onApprove) {
                            Text(localizationManager.tr("Одобрить и наградить", "Approve & Reward"))
                                .font(.caption)
                                .fontWeight(.bold)
                                .foregroundColor(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Color.green)
                                .cornerRadius(10)
                        }
                        .disabled(!chore.belongs(to: profiles.activeProfile?.id))
                        .opacity(chore.belongs(to: profiles.activeProfile?.id) ? 1 : 0.45)
                    }
                case .approved:
                    Text(localizationManager.tr("Выполнено и начислено ✅", "Completed & Rewarded ✅"))
                        .font(.caption)
                        .foregroundColor(.green)
                case .rejected:
                    Text(localizationManager.tr("Отклонено", "Rejected"))
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }
        }
        .familyCard()
        .padding(.horizontal, 16)
    }
}
