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
    
    // MARK: - Init
    
    init(existingLimit: AppLimit? = nil, onSave: @escaping (AppLimit) -> Void) {
        self.existingLimit = existingLimit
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
        .navigationTitle(existingLimit == nil ? "New Limit" : "Edit Limit")
        .navigationBarTitleDisplayMode(.inline)
        .familyActivityPicker(
            isPresented: $pickerIsPresented,
            selection: $selection
        )
        .alert("Cannot Save", isPresented: $showValidationAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(validationMessage)
        }
        .alert("Monitoring Notice", isPresented: $showMonitoringErrorAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(monitoringErrorMessage)
        }
    }
    
    // MARK: - Form Sections
    
    private var nameSection: some View {
        Section {
            TextField("e.g. Social Media, Games", text: $name)
                .autocorrectionDisabled()
        } header: {
            Text("Limit Name")
        } footer: {
            Text("Give this limit a descriptive name so you can identify it later.")
        }
    }
    
    private var durationSection: some View {
        Section {
            HStack {
                Picker("Hours", selection: $hours) {
                    ForEach(0..<13, id: \.self) { h in
                        Text("\(h) hr").tag(h)
                    }
                }
                
                Picker("Minutes", selection: $minutes) {
                    ForEach(minuteOptions, id: \.self) { m in
                        Text("\(m) min").tag(m)
                    }
                }
            }
            
            if totalMinutes > 0 {
                HStack {
                    Image(systemName: "clock.fill")
                        .foregroundStyle(.blue)
                    Text("Total: \(formattedTotalTime)")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .font(.subheadline)
            }
        } header: {
            Text("Daily Time Limit")
        } footer: {
            Text("How long the child can use the selected apps each day before they are blocked.")
        }
    }
    
    private var appsSelectionSection: some View {
        Section {
            Button {
                pickerIsPresented = true
            } label: {
                HStack {
                    Label("Select Apps & Categories", systemImage: "apps.iphone")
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
            Text("Apps & Categories")
        } footer: {
            Text("Choose which apps, categories, and websites this time limit applies to.")
        }
    }
    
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
            Text("Selected Items (\(totalSelectedCount))")
        }
    }
    
    private var saveButtonSection: some View {
        Section {
            Button {
                saveLimit()
            } label: {
                HStack {
                    Spacer()
                    Label(existingLimit == nil ? "Save Limit" : "Update Limit", systemImage: "checkmark.circle.fill")
                        .fontWeight(.semibold)
                    Spacer()
                }
            }
            .disabled(!isFormValid)
        }
    }
    
    // MARK: - Methods
    
    private func saveLimit() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            validationMessage = "Please enter a name for this limit."
            showValidationAlert = true
            return
        }
        
        guard totalMinutes > 0 else {
            validationMessage = "Please set a time limit greater than 0 minutes."
            showValidationAlert = true
            return
        }
        
        guard hasSelection else {
            validationMessage = "Please select at least one app, category, or website."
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
        
        if let existing = existingLimit, existing.isEnabled {
            deviceActivityService.stopDailyLimitMonitoring(for: existing)
        }
        
        if savedLimit.isEnabled {
            let started = deviceActivityService.startDailyLimitMonitoring(for: savedLimit)
            if !started, let error = deviceActivityService.errorMessage, AppGroupStorage.shared.isAppGroupAvailable {
                if let existing = existingLimit, existing.isEnabled {
                    _ = deviceActivityService.startDailyLimitMonitoring(for: existing)
                }
                monitoringErrorMessage = error
                showMonitoringErrorAlert = true
                return
            }
        }
        
        onSave(savedLimit)
        ManagedSettingsService.shared.syncDailyLimitStoreAfterRuleChange()
        dismiss()
    }
    
    private var formattedTotalTime: String {
        if hours > 0 && minutes > 0 {
            return "\(hours)h \(minutes)m"
        } else if hours > 0 {
            return "\(hours)h"
        } else {
            return "\(minutes)m"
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
