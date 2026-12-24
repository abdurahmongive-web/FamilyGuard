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
    
    public init() {}
    
    public var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                
                Text(localizationManager.tr(
                    "Только на этом iPhone. Для отправки задания откройте «iPhone ребёнка», выберите профиль и нажмите «Задания и награды».",
                    "This iPhone only. To send a quest, open Child’s iPhone, select a profile and tap Quests and rewards."
                ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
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
                .buttonStyle(PlainButtonStyle())
                .padding(.horizontal, 16)
                .padding(.top, 16)
                
                // Список заданий
                VStack(alignment: .leading, spacing: 14) {
                    Text(localizationManager.tr("Активные задания и награды", "Active Quests & Rewards"))
                        .font(.headline)
                        .padding(.horizontal, 16)
                    
                    ForEach(rewardService.chores) { chore in
                        ChoreRowView(chore: chore, localizationManager: localizationManager, onApprove: {
                            rewardService.approveChore(choreId: chore.id)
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
        .navigationTitle(localizationManager.tr("Задания и Награды", "Quests & Rewards"))
        .sheet(isPresented: $showCreateSheet) {
            ParentChoreCreatorSheet()
        }
    }
}

private struct ChoreRowView: View {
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

                    Text(localizationManager.tr("Для: \(chore.assignedChildName)", "For: \(chore.assignedChildName)"))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    
                    Text(localizationManager.tr(
                        "Награда: +\(chore.rewardMinutes) минут экранного времени",
                        "Reward: +\(chore.rewardMinutes) minutes screen time"
                    ))
                        .font(.caption)
                        .foregroundColor(.green)
                        .fontWeight(.semibold)
                }
                
                Spacer()
                
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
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
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(16)
        .padding(.horizontal, 16)
    }
}
