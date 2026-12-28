// ParentChoreCreatorSheet.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Модальное окно, где опекун пишет условие и сам указывает время награды.

import SwiftUI

public struct ParentChoreCreatorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var childProfileService: ChildProfileService
    @ObservedObject private var rewardService = ChoreRewardService.shared
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
    @State private var taskTitle: String = ""
    @State private var selectedMinutes: Int = 30
    @State private var customMinutesText: String = ""
    @State private var isCustomMinutes: Bool = false
    @State private var selectedChildID: UUID?
    @State private var saveFailed = false
    
    let minutePresets = [15, 30, 45, 60, 90]
    
    public init() {}
    
    private var parsedCustomMinutes: Int? {
        let trimmed = customMinutesText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 4, let value = Int(trimmed) else {
            return nil
        }
        return value
    }
    
    private var isCustomMinutesValid: Bool {
        guard isCustomMinutes else { return true }
        guard let value = parsedCustomMinutes else { return false }
        return (5...480).contains(value)
    }
    
    private var canCreate: Bool {
        !taskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && isCustomMinutesValid
    }
    
    public var body: some View {
        NavigationStack {
            Form {
                Section(header: Text(localizationManager.tr("Условие задания", "Quest Description"))) {
                    TextField(localizationManager.tr("Например: Выучить стихотворение, помыть посуду...", "e.g. Read 20 pages, clean room..."), text: $taskTitle)
                        .accessibilityIdentifier("questTitle")
                        .font(.body)
                }

                if childProfileService.profiles.count > 1 {
                    Section(header: Text(localizationManager.tr("Для кого задание", "Assign To"))) {
                        Picker(localizationManager.tr("Профиль ребёнка", "Child Profile"), selection: $selectedChildID) {
                            ForEach(childProfileService.profiles) { profile in
                                Text(profile.name).tag(Optional(profile.id))
                            }
                        }
                    }
                }
                
                Section(
                    header: Text(localizationManager.tr("Награда (сколько минут добавить)", "Reward (minutes to grant)")),
                    footer: Text(localizationManager.tr("Допустимое значение вручную: от 5 до 480 минут (8 часов).", "Allowed custom range: 5 to 480 minutes (8 hours)."))
                ) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(minutePresets, id: \.self) { mins in
                                Button(action: {
                                    selectedMinutes = mins
                                    isCustomMinutes = false
                                }) {
                                    Text(localizationManager.tr("+\(mins) мин", "+\(mins) min"))
                                        .font(.subheadline)
                                        .fontWeight(.bold)
                                        .foregroundColor(selectedMinutes == mins && !isCustomMinutes ? .white : .primary)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(selectedMinutes == mins && !isCustomMinutes ? Color.green : Color(uiColor: .tertiarySystemFill))
                                        .cornerRadius(10)
                                }
                                .buttonStyle(PlainButtonStyle())
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    
                    Toggle(localizationManager.tr("Ввести своё время вручную", "Enter custom minutes"), isOn: $isCustomMinutes)
                        .accessibilityIdentifier("customRewardToggle")
                    
                    if isCustomMinutes {
                        HStack {
                            TextField(localizationManager.tr("От 5 до 480", "5 to 480"), text: $customMinutesText)
                                .accessibilityIdentifier("customRewardMinutes")
                                .keyboardType(.numberPad)
                                .onChange(of: customMinutesText) { newValue in
                                    let digits = String(newValue.filter(\.isNumber).prefix(4))
                                    if digits != newValue {
                                        customMinutesText = digits
                                    }
                                }
                            Text(localizationManager.tr("минут", "minutes"))
                                .foregroundColor(.secondary)
                        }
                        
                        if !customMinutesText.isEmpty && !isCustomMinutesValid {
                            Text(localizationManager.tr("Введите число от 5 до 480 минут", "Enter a number between 5 and 480 minutes"))
                                .font(.caption)
                                .foregroundColor(.red)
                        }
                    }
                }
            }
            .navigationTitle(localizationManager.tr("Новое задание", "New Quest"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localizationManager.tr("Отмена", "Cancel")) { dismiss() }
                }
                
                ToolbarItem(placement: .confirmationAction) {
                    Button(localizationManager.tr("Создать", "Create")) {
                        let finalMinutes = isCustomMinutes ? (parsedCustomMinutes ?? 30) : selectedMinutes
                        let trimmedTitle = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmedTitle.isEmpty {
                            guard let selectedChildID,
                                  rewardService.createChore(title: trimmedTitle, rewardMinutes: finalMinutes,
                                                            childID: selectedChildID) else {
                                saveFailed = true
                                return
                            }
                            dismiss()
                        }
                    }
                    .accessibilityIdentifier("saveQuest")
                    .fontWeight(.bold)
                    .disabled(!canCreate)
                }
            }
            .alert(localizationManager.tr("Не удалось сохранить задание. Проверьте профиль и повторите попытку.",
                                          "Could not save this quest. Check the profile and try again."), isPresented: $saveFailed) {
                Button("OK", role: .cancel) {}
            }
            .onAppear {
                if selectedChildID == nil {
                    selectedChildID = childProfileService.activeProfile?.id
                }
            }
        }
    }
}
