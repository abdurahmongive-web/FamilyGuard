// GrantExtraTimeSheet.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Модальный экран для родителя: выдача дополнительного времени
// (+15 минут, +30 минут, +1 час, +2-3 часа или без лимита на сегодня).

import SwiftUI

public struct GrantExtraTimeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var managedSettingsService: ManagedSettingsService
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
    @State private var bonusFailed = false

    public init() {}
    
    public var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                
                // Верхний блок с иконкой
                VStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(Color.orange.opacity(0.12))
                            .frame(width: 68, height: 68)
                        Image(systemName: "hourglass.badge.plus")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 36, height: 36)
                            .foregroundColor(.orange)
                    }
                    .padding(.top, 16)
                    
                    Text(localizationManager.tr("Добавить время", "Add Extra Time"))
                        .font(.title2)
                        .fontWeight(.bold)
                    
                    Text(localizationManager.tr(
                        "Дополнительное время действует только на дневной лимит. Ручная блокировка и расписания остаются в силе.",
                        "Extra time only pauses daily limits. Manual blocks and schedules stay active."
                    ))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                
                // Список вариантов
                ScrollView {
                    VStack(spacing: 12) {
                        if managedSettingsService.isBlockNowActive {
                            Button(action: {
                                managedSettingsService.unblock()
                                dismiss()
                            }) {
                                HStack(spacing: 16) {
                                    Image(systemName: "lock.open.fill")
                                        .font(.title3)
                                        .foregroundColor(.red)
                                        .frame(width: 32)
                                    
                                    Text(localizationManager.tr("Снять мгновенную блокировку", "Remove Instant Block"))
                                        .font(.headline)
                                        .foregroundColor(.red)
                                    
                                    Spacer()
                                    
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                .padding(16)
                                .background(Color.red.opacity(0.1))
                                .cornerRadius(16)
                            }
                            .buttonStyle(PlainButtonStyle())
                        }

                        ForEach(ExtraTimeOption.allCases) { option in
                            Button(action: {
                                if option == .unlimitedToday {
                                    managedSettingsService.removeDailyLimitForToday()
                                } else if !managedSettingsService.grantBonusTime(minutes: option.minutes) {
                                    bonusFailed = true
                                    return
                                }
                                dismiss()
                            }) {
                                HStack(spacing: 16) {
                                    Image(systemName: option.icon)
                                        .font(.title3)
                                        .foregroundColor(option == .unlimitedToday ? .green : .orange)
                                        .frame(width: 32)
                                    
                                    Text(option.title(for: localizationManager.currentLanguage))
                                        .font(.headline)
                                        .foregroundColor(.primary)
                                    
                                    Spacer()
                                    
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                .padding(16)
                                .background(Color(uiColor: .secondarySystemGroupedBackground))
                                .cornerRadius(16)
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                }
                
                Spacer()
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(localizationManager.tr("Продление времени", "Grant Time"))
            .navigationBarTitleDisplayMode(.inline)
            .alert(localizationManager.bonusFailureMessage, isPresented: $bonusFailed) {
                Button("OK", role: .cancel) {}
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localizationManager.tr("Отмена", "Cancel")) { dismiss() }
                }
            }
        }
    }
}
