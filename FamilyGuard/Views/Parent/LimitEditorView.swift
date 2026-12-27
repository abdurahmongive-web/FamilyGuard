// LimitEditorView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Экран создания и редактирования дневного лимита.

import SwiftUI
import FamilyControls

struct LimitEditorView: View {
    
    // MARK: - Properties
    
    let existingLimit: AppLimit?
    let remote: Bool
    var onSave: (AppLimit) -> Void
    
    // MARK: - State Properties
    
    @State private var name: String = ""
    @State private var hours: Int = 1
    @State private var minutes: Int = 0
    @State private var selection: FamilyActivitySelection = FamilyActivitySelection()
    @State private var pickerIsPresented: Bool = false
    @State private var showValidationAlert: Bool = false
    @State private var validationMessage: String = ""
    @State private var showMonitoringErrorAlert: Bool = false
    @State private var monitoringErrorMessage: String = ""
    
    // MARK: - Environment
    
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var deviceActivityService: DeviceActivityService
    @EnvironmentObject var familyControlsService: FamilyControlsService
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
    // MARK: - Init
    
    init(existingLimit: AppLimit? = nil, remote: Bool = false, onSave: @escaping (AppLimit) -> Void) {
        self.existingLimit = existingLimit
        self.remote = remote
        self.onSave = onSave
        if let existing = existingLimit {
            _name = State(initialValue: existing.name)
            _hours = State(initialValue: min(max(existing.minutesPerDay / 60, 0), 12))
            _minutes = State(initialValue: existing.minutesPerDay % 60)
            _selection = State(initialValue: existing.selection)
        }
    }
    
    // MARK: - Computed Properties
    
    private var totalMinutes: Int {
        hours * 60 + minutes
    }
    
    private var hasSelection: Bool {
        !selection.applicationTokens.isEmpty ||
        !selection.categoryTokens.isEmpty ||
        !selection.webDomainTokens.isEmpty
    }
    
    private var isFormValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        totalMinutes > 0 &&
        hasSelection
    }
    
    private var totalSelectedCount: Int {
        selection.applicationTokens.count +
        selection.categoryTokens.count +
        selection.webDomainTokens.count
    }
    
    private var minuteOptions: [Int] {
        var options = Set(stride(from: 0, through: 55, by: 5))
        options.insert(minutes)
        return options.sorted()
    }
    
    // MARK: - Body
    
    var body: some View {
        Form {
            nameSection
            durationSection
            appsSelectionSection
            
            if hasSelection {
                selectedItemsSection
            }
            
            saveButtonSection
        }
        .navigationTitle(existingLimit == nil
                         ? localizationManager.tr("Новый лимит", "New Limit")
                         : localizationManager.tr("Редактировать лимит", "Edit Limit"))
        .navigationBarTitleDisplayMode(.inline)
        .familyActivityPicker(
            isPresented: $pickerIsPresented,
            selection: $selection
        )
        .alert(localizationManager.tr("Не удалось сохранить", "Cannot Save"), isPresented: $showValidationAlert) {
            Button(localizationManager.tr("ОК", "OK"), role: .cancel) { }
        } message: {
            Text(validationMessage)
        }
        .alert(localizationManager.tr("Уведомление мониторинга", "Monitoring Notice"), isPresented: $showMonitoringErrorAlert) {
            Button(localizationManager.tr("ОК", "OK"), role: .cancel) { }
        } message: {
            Text(monitoringErrorMessage)
        }
    }
    
    // MARK: - Form Sections
    
    @MainActor
    private var nameSection: some View {
        Section {
            TextField(localizationManager.tr("Например: Соцсети, Игры", "e.g. Social Media, Games"), text: $name)
                .autocorrectionDisabled()
        } header: {
            Text(localizationManager.tr("Название лимита", "Limit Name"))
        } footer: {
            Text(localizationManager.tr(
                "Укажите понятное название, чтобы легко отличать лимит.",
                "Give this limit a descriptive name so you can identify it later."
            ))
        }
    }
    
    @MainActor
    private var durationSection: some View {
        Section {
            HStack {
                Picker(localizationManager.tr("Часы", "Hours"), selection: $hours) {
                    ForEach(0..<13, id: \.self) { h in
                        Text(localizationManager.tr("\(h) ч", "\(h) hr")).tag(h)
                    }
                }
                
                Picker(localizationManager.tr("Минуты", "Minutes"), selection: $minutes) {
                    ForEach(minuteOptions, id: \.self) { m in
                        Text(localizationManager.tr("\(m) мин", "\(m) min")).tag(m)
                    }
                }
            }
            
            if totalMinutes > 0 {
                HStack {
                    Image(systemName: "clock.fill")
                        .foregroundStyle(.blue)
                    Text(localizationManager.tr("Итого: \(formattedTotalTime)", "Total: \(formattedTotalTime)"))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .font(.subheadline)
            }
        } header: {
            Text(localizationManager.tr("Дневной лимит времени", "Daily Time Limit"))
        } footer: {
            Text(localizationManager.tr(
                "Сколько времени ребёнок может пользоваться выбранными приложениями в день до блокировки.",
                "How long the child can use the selected apps each day before they are blocked."
            ))
        }
    }
    
    @MainActor
    private var appsSelectionSection: some View {
        Section {
            Button {
                pickerIsPresented = true
            } label: {
                HStack {
                    Label(localizationManager.tr("Выбрать приложения и категории", "Select Apps & Categories"), systemImage: "apps.iphone")
                    Spacer()
                    if totalSelectedCount > 0 {
                        Text("\(totalSelectedCount)")
                            .font(.caption)
                            .fontWeight(.bold)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.15))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(localizationManager.tr("Приложения и категории", "Apps & Categories"))
        } footer: {
            Text(localizationManager.tr(
                "Выберите, к каким приложениям, категориям и сайтам применяется этот лимит.",
                "Choose which apps, categories, and websites this time limit applies to."
            ))
        }
    }
    
    @MainActor
    private var selectedItemsSection: some View {
        Section {
            if !selection.applicationTokens.isEmpty {
                ForEach(Array(selection.applicationTokens), id: \.self) { token in
                    Label(token)
                }
            }
            if !selection.categoryTokens.isEmpty {
                ForEach(Array(selection.categoryTokens), id: \.self) { token in
                    Label(token)
                }
            }
            if !selection.webDomainTokens.isEmpty {
                ForEach(Array(selection.webDomainTokens), id: \.self) { token in
                    Label(token)
                }
            }
        } header: {
            Text(localizationManager.tr("Выбрано (\(totalSelectedCount))", "Selected Items (\(totalSelectedCount))"))
        }
    }
    
    @MainActor
    private var saveButtonSection: some View {
        Section {
            Button {
                saveLimit()
            } label: {
                HStack {
                    Spacer()
                    Label(existingLimit == nil
                          ? localizationManager.tr("Сохранить лимит", "Save Limit")
                          : localizationManager.tr("Обновить лимит", "Update Limit"),
                          systemImage: "checkmark.circle.fill")
                        .fontWeight(.semibold)
                    Spacer()
                }
            }
            .disabled(!isFormValid)
        }
    }
    
    // MARK: - Methods
    
    @MainActor
    private func saveLimit() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            validationMessage = localizationManager.tr("Укажите название для этого лимита.", "Please enter a name for this limit.")
            showValidationAlert = true
            return
        }
        
        guard totalMinutes > 0 else {
            validationMessage = localizationManager.tr("Установите лимит времени больше 0 минут.", "Please set a time limit greater than 0 minutes.")
            showValidationAlert = true
            return
        }
        
        guard hasSelection else {
            validationMessage = localizationManager.tr("Выберите хотя бы одно приложение, категорию или сайт.", "Please select at least one app, category, or website.")
            showValidationAlert = true
            return
        }
        
        let savedLimit = AppLimit(
            id: existingLimit?.id ?? UUID(),
            name: trimmedName,
            minutesPerDay: totalMinutes,
            selection: selection,
            isEnabled: existingLimit?.isEnabled ?? true,
            createdAt: existingLimit?.createdAt ?? Date()
        )
        
        if remote {
            onSave(savedLimit)
            dismiss()
            return
        }

        let previousLimits = AppGroupStorage.shared.loadLimits()
        var updatedLimits = previousLimits
        if let index = updatedLimits.firstIndex(where: { $0.id == savedLimit.id }) {
            updatedLimits[index] = savedLimit
        } else {
            updatedLimits.append(savedLimit)
        }
        AppGroupStorage.shared.saveLimits(updatedLimits)
        
        let unchanged = existingLimit.map {
            $0.isEnabled && $0.minutesPerDay == savedLimit.minutesPerDay && $0.selection == savedLimit.selection
        } == true
        deviceActivityService.refreshActiveMonitorings()
        let running = deviceActivityService.activeMonitorings.contains("com.familyguard.limit.\(savedLimit.id.uuidString)")
        if savedLimit.isEnabled && !(unchanged && running) {
            let started = deviceActivityService.startDailyLimitMonitoring(for: savedLimit)
            if !started {
                AppGroupStorage.shared.saveLimits(previousLimits)
                if let existing = existingLimit, existing.isEnabled {
                    _ = deviceActivityService.startDailyLimitMonitoring(for: existing)
                }
                monitoringErrorMessage = deviceActivityService.errorMessage ?? "Failed to start limit monitoring."
                showMonitoringErrorAlert = true
                return
            }
        }
        
        if let existing = existingLimit, savedLimit.minutesPerDay > existing.minutesPerDay {
            ManagedSettingsService.shared.clearReachedStatus(for: savedLimit.id)
        }
        
        onSave(savedLimit)
        ManagedSettingsService.shared.syncDailyLimitStoreAfterRuleChange()
        dismiss()
    }
    
    @MainActor
    private var formattedTotalTime: String {
        if hours > 0 && minutes > 0 {
            return localizationManager.tr("\(hours) ч \(minutes) мин", "\(hours)h \(minutes)m")
        } else if hours > 0 {
            return localizationManager.tr("\(hours) ч", "\(hours)h")
        } else {
            return localizationManager.tr("\(minutes) мин", "\(minutes)m")
        }
    }
}

#Preview {
    NavigationStack {
        LimitEditorView { _ in }
            .environmentObject(DeviceActivityService.shared)
            .environmentObject(FamilyControlsService.shared)
    }
}
