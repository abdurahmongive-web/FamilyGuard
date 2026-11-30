// ParentChoreCreatorSheet.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Модальное окно, где опекун пишет условие и сам указывает время награды.

import SwiftUI

public struct ParentChoreCreatorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var rewardService = ChoreRewardService.shared
    
    @State private var taskTitle: String = ""
    @State private var selectedMinutes: Int = 30
    @State private var customMinutesText: String = ""
    @State private var isCustomMinutes: Bool = false
    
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
                Section(header: Text("Условие задания")) {
                    TextField("Например: Выучить стихотворение, помыть посуду...", text: $taskTitle)
                        .font(.body)
                }
                
                Section(
                    header: Text("Награда (сколько минут добавить)"),
                    footer: Text("Допустимое значение вручную: от 5 до 480 минут (8 часов).")
                ) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(minutePresets, id: \.self) { mins in
                                Button(action: {
                                    selectedMinutes = mins
                                    isCustomMinutes = false
                                }) {
                                    Text("+\(mins) мин")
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
                    
                    Toggle("Ввести своё время вручную", isOn: $isCustomMinutes)
                    
                    if isCustomMinutes {
                        HStack {
                            TextField("От 5 до 480", text: $customMinutesText)
                                .keyboardType(.numberPad)
                                .onChange(of: customMinutesText) { newValue in
                                    let digits = String(newValue.filter(\.isNumber).prefix(4))
                                    if digits != newValue {
                                        customMinutesText = digits
                                    }
                                }
                            Text("минут")
                                .foregroundColor(.secondary)
                        }
                        
                        if !customMinutesText.isEmpty && !isCustomMinutesValid {
                            Text("Введите число от 5 до 480 минут")
                                .font(.caption)
                                .foregroundColor(.red)
                        }
                    }
                }
            }
            .navigationTitle("Новое задание")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                
                ToolbarItem(placement: .confirmationAction) {
                    Button("Создать") {
                        let finalMinutes = isCustomMinutes ? (parsedCustomMinutes ?? 30) : selectedMinutes
                        let trimmedTitle = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmedTitle.isEmpty {
                            rewardService.createChore(title: trimmedTitle, rewardMinutes: finalMinutes)
                            dismiss()
                        }
                    }
                    .fontWeight(.bold)
                    .disabled(!canCreate)
                }
            }
        }
    }
}
