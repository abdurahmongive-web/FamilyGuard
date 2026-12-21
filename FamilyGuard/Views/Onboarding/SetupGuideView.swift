// SetupGuideView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Пошаговая иллюстрированная инструкция по правильной настройке FamilyGuard.
// Объясняет родителю 4 простых шага для безупречной работы контроля.

import SwiftUI

public struct SetupGuideView: View {
    public let onContinue: () -> Void
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
    public init(onContinue: @escaping () -> Void) {
        self.onContinue = onContinue
    }
    
    public var body: some View {
        VStack(spacing: 20) {
            
            VStack(spacing: 8) {
                Text(localizationManager.tr("Как настроить FamilyGuard", "How to Set Up FamilyGuard"))
                    .font(.title2)
                    .fontWeight(.bold)
                
                Text(localizationManager.tr(
                    "Настройте связь на двух iPhone",
                    "Connect two iPhones"
                ))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 24)
            .padding(.horizontal, 20)
            
            ScrollView {
                VStack(spacing: 16) {
                    GuideStepRow(
                        step: "1",
                        icon: "person.2.fill",
                        color: .blue,
                        title: localizationManager.tr("Семейный доступ Apple", "Apple Family Sharing"),
                        description: localizationManager.tr(
                            "Убедитесь, что iPhone ребёнка добавлен в вашу семейную группу в «Настройках» -> «Семья».",
                            "Make sure your child's iPhone is in your Family Sharing group in Settings -> Family."
                        )
                    )
                    
                    GuideStepRow(
                        step: "2",
                        icon: "iphone.badge.play",
                        color: .indigo,
                        title: localizationManager.tr("Установка на оба телефона", "Install on Both Devices"),
                        description: localizationManager.tr(
                            "Установите FamilyGuard на свой телефон (выберите роль Опекуна) и на телефон ребёнка (роль Ребёнка).",
                            "Install FamilyGuard on your phone (Guardian role) and your child's phone (Child role)."
                        )
                    )
                    
                    GuideStepRow(
                        step: "3",
                        icon: "key.fill",
                        color: .orange,
                        title: localizationManager.tr("Приглашения iCloud", "iCloud invitations"),
                        description: localizationManager.tr(
                            "У опекуна выберите «Управлять iPhone ребёнка». В разделе «Связь с опекуном» на втором телефоне введите код и верните ответный код опекуну.",
                            "Select Manage a child’s iPhone. Open Guardian connection on the other phone, enter the code and return the reply code."
                        )
                    )
                    
                    GuideStepRow(
                        step: "4",
                        icon: "checkmark.shield.fill",
                        color: .green,
                        title: localizationManager.tr("Проверка связи", "Check connection"),
                        description: localizationManager.tr(
                            "Отправьте первое правило, откройте FamilyGuard на обоих телефонах и проверьте ответ ребёнка.",
                            "Send a rule, open FamilyGuard on both phones and check the child device’s reply."
                        )
                    )
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            }
            
            Button(action: onContinue) {
                Text(localizationManager.tr("Понятно, продолжить", "Got It, Continue"))
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.blue)
                    .cornerRadius(14)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
    }
}

private struct GuideStepRow: View {
    let step: String
    let icon: String
    let color: Color
    let title: String
    let description: String
    
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(color)
                    .frame(width: 32, height: 32)
                Text(step)
                    .font(.caption)
                    .fontWeight(.bold)
                    .foregroundColor(.white)
            }
            
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: icon)
                        .foregroundColor(color)
                    Text(title)
                        .font(.headline)
                }
                
                Text(description)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            
            Spacer()
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(16)
    }
}
