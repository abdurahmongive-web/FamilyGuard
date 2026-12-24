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
        } else {
            LocalChildQuestsView()
        }
    }
}

private struct LocalChildQuestsView: View {
    @ObservedObject private var rewardService = ChoreRewardService.shared
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                
                // Верхний блок
                VStack(spacing: 8) {
                    Image(systemName: "star.circle.fill")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 60, height: 60)
                        .foregroundColor(.yellow)
                        .padding(.top, 16)
                    
                    Text(localizationManager.tr("Заработай время!", "Earn Extra Time!"))
                        .font(.title2)
                        .fontWeight(.bold)
                    
                    Text(localizationManager.tr(
                        "Выполняй задания от опекуна и получай дополнительное время на игры.",
                        "Complete quests from your guardian to earn extra screen time."
                    ))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                
                // Список заданий для выполнения
                VStack(spacing: 14) {
                    ForEach(rewardService.chores) { chore in
                        ChildChoreCard(chore: chore, localizationManager: localizationManager, onMarkDone: {
                            rewardService.markCompletedByChild(choreId: chore.id)
                        })
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(localizationManager.tr("Мои квесты", "My Quests"))
    }
}

private struct ChildChoreCard: View {
    let chore: ChoreTask
    @ObservedObject var localizationManager: LocalizationManager
    let onMarkDone: () -> Void
    
    var body: some View {
        HStack(spacing: 14) {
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
            
            Spacer()
            
            if chore.status == .pending {
                Button(action: onMarkDone) {
                    Text(localizationManager.tr("Я выполнил!", "I Did It!"))
                        .font(.caption)
                        .fontWeight(.bold)
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.blue)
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
            } else if chore.status == .rejected {
                Text(localizationManager.tr("Отклонено", "Rejected"))
                    .font(.caption)
                    .foregroundColor(.red)
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(16)
    }
}
