// ScheduleEditorView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Экран создания и редактирования расписания блокировки.

import SwiftUI
import FamilyControls

struct ScheduleEditorView: View {
    let existingSchedule: BlockSchedule?
    var onSave: ((BlockSchedule) -> Void)? = nil
    
    // MARK: - Environment
    
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var deviceActivityService: DeviceActivityService
    
    // MARK: - State Properties
    
    @State var name: String = ""
    @State var startTime: Date
    @State var endTime: Date
    @State var selection = FamilyActivitySelection()
    @State var warningMinutes: Int = 15
    @State var repeats: Bool = true
    @State private var isPickerPresented: Bool = false
    
    @State private var showAlert: Bool = false
    @State private var alertTitle: String = ""
    @State private var alertMessage: String = ""
    @State private var shouldDismissAfterAlert: Bool = false
    
    private let warningOptions: [Int] = [5, 10, 15, 30]
    
    private var availableWarningOptions: [Int] {
        var options = Set(warningOptions)
        if warningMinutes > 0 {
            options.insert(warningMinutes)
        }
        return options.sorted()
    }
    
    // MARK: - Init
    
    init(existingSchedule: BlockSchedule? = nil, onSave: ((BlockSchedule) -> Void)? = nil) {
        self.existingSchedule = existingSchedule
        self.onSave = onSave
        
        if let existing = existingSchedule {
            _name = State(initialValue: existing.name)
            _startTime = State(initialValue: Calendar.current.date(
                from: DateComponents(hour: existing.startHour, minute: existing.startMinute)
            ) ?? Date())
            _endTime = State(initialValue: Calendar.current.date(
                from: DateComponents(hour: existing.endHour, minute: existing.endMinute)
            ) ?? Date())
            _selection = State(initialValue: existing.selection)
            _warningMinutes = State(initialValue: existing.warningMinutesBefore)
            _repeats = State(initialValue: existing.repeats)
        } else {
            _startTime = State(initialValue: Calendar.current.date(
                from: DateComponents(hour: 22, minute: 0)
            ) ?? Date())
            _endTime = State(initialValue: Calendar.current.date(
                from: DateComponents(hour: 7, minute: 0)
            ) ?? Date())
        }
    }
    
    // MARK: - Validation Helpers
    
    private var hasSelection: Bool {
        !selection.applicationTokens.isEmpty ||
        !selection.categoryTokens.isEmpty ||
        !selection.webDomainTokens.isEmpty
    }
    
    private var intervalDurationMinutes: Int {
        let startHour = Calendar.current.component(.hour, from: startTime)
        let startMinute = Calendar.current.component(.minute, from: startTime)
        let endHour = Calendar.current.component(.hour, from: endTime)
        let endMinute = Calendar.current.component(.minute, from: endTime)
        let startTotal = startHour * 60 + startMinute
        let endTotal = endHour * 60 + endMinute
        return (endTotal - startTotal + 1440) % 1440
    }
    
    private var isIntervalValid: Bool {
        intervalDurationMinutes >= 15
    }
    
    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        hasSelection &&
        isIntervalValid
    }
    
    // MARK: - Body
    
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Schedule Name", text: $name)
                } header: {
                    Text("Name")
                }
                
                Section {
                    DatePicker(
                        "Start Time",
                        selection: $startTime,
                        displayedComponents: .hourAndMinute
                    )
                    
                    DatePicker(
                        "End Time",
                        selection: $endTime,
                        displayedComponents: .hourAndMinute
                    )
                    
                    if !isIntervalValid {
                        Text("Schedule duration must be at least 15 minutes (start and end cannot be equal).")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Time Range")
                } footer: {
                    Text("The schedule will block selected apps between the start and end times. Overnight schedules (e.g., 10 PM — 7 AM) are supported.")
                }
                
                Section {
                    Button {
                        isPickerPresented = true
                    } label: {
                        Label("Select Apps & Categories", systemImage: "plus.app")
                    }
                    
                    if !selection.applicationTokens.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Applications")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            
                            ForEach(Array(selection.applicationTokens), id: \.self) { token in
                                Label(token)
                                    .font(.callout)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    
                    if !selection.categoryTokens.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Categories")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            
                            ForEach(Array(selection.categoryTokens), id: \.self) { token in
                                Label(token)
                                    .font(.callout)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    
                    if !selection.webDomainTokens.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Web Domains")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            
                            ForEach(Array(selection.webDomainTokens), id: \.self) { token in
                                Label(token)
                                    .font(.callout)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text("Apps to Block")
                } footer: {
                    Text("Choose which apps, categories, and websites will be blocked during this schedule.")
                }
                
                Section {
                    Picker("Warn Before", selection: $warningMinutes) {
                        ForEach(availableWarningOptions, id: \.self) { minutes in
                            Text("\(minutes) minutes").tag(minutes)
                        }
                    }
                } header: {
                    Text("Warning")
                } footer: {
                    Text("A notification will be sent this many minutes before the schedule starts.")
                }
                
                Section {
                    Toggle("Repeat Daily", isOn: $repeats)
                } footer: {
                    Text("When enabled, this schedule will automatically repeat every day.")
                }
                
                Section {
                    Button {
                        saveSchedule()
                    } label: {
                        HStack {
                            Spacer()
                            Label(existingSchedule == nil ? "Save Schedule" : "Update Schedule", systemImage: "checkmark.circle.fill")
                                .font(.headline)
                            Spacer()
                        }
                    }
                    .disabled(!canSave)
                }
            }
            .navigationTitle(existingSchedule == nil ? "New Schedule" : "Edit Schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
            .familyActivityPicker(
                isPresented: $isPickerPresented,
                selection: $selection
            )
            .alert(alertTitle, isPresented: $showAlert) {
                Button("OK") {
                    if shouldDismissAfterAlert {
                        dismiss()
                    }
                }
            } message: {
                Text(alertMessage)
            }
        }
    }
    
    // MARK: - Save Logic
    
    private func saveSchedule() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            alertTitle = "Cannot Save"
            alertMessage = "Please enter a schedule name."
            shouldDismissAfterAlert = false
            showAlert = true
            return
        }
        
        guard isIntervalValid else {
            alertTitle = "Invalid Time Range"
            alertMessage = "Schedule duration must be at least 15 minutes."
            shouldDismissAfterAlert = false
            showAlert = true
            return
        }
        
        guard hasSelection else {
            alertTitle = "Cannot Save"
            alertMessage = "Please select at least one app, category, or website."
            shouldDismissAfterAlert = false
            showAlert = true
            return
        }
        
        let startHour = Calendar.current.component(.hour, from: startTime)
        let startMinute = Calendar.current.component(.minute, from: startTime)
        let endHour = Calendar.current.component(.hour, from: endTime)
        let endMinute = Calendar.current.component(.minute, from: endTime)
        
        let schedule = BlockSchedule(
            id: existingSchedule?.id ?? UUID(),
            name: trimmedName,
            startHour: startHour,
            startMinute: startMinute,
            endHour: endHour,
            endMinute: endMinute,
            selection: selection,
            isEnabled: existingSchedule?.isEnabled ?? true,
            repeats: repeats,
            warningMinutesBefore: warningMinutes,
            createdAt: existingSchedule?.createdAt ?? Date()
        )
        
        if let existing = existingSchedule, existing.isEnabled {
            deviceActivityService.stopScheduleMonitoring(for: existing)
        }
        
        if schedule.isEnabled {
            let started = deviceActivityService.startScheduleMonitoring(for: schedule)
            if !started, let error = deviceActivityService.errorMessage, AppGroupStorage.shared.isAppGroupAvailable {
                if let existing = existingSchedule, existing.isEnabled {
                    _ = deviceActivityService.startScheduleMonitoring(for: existing)
                }
                alertTitle = "Monitoring Notice"
                alertMessage = error
                shouldDismissAfterAlert = false
                showAlert = true
                return
            }
        }
        
        if let onSave = onSave {
            onSave(schedule)
        } else {
            var existingSchedules = AppGroupStorage.shared.loadSchedules()
            if let index = existingSchedules.firstIndex(where: { $0.id == schedule.id }) {
                existingSchedules[index] = schedule
            } else {
                existingSchedules.append(schedule)
            }
            AppGroupStorage.shared.saveSchedules(existingSchedules)
        }
        
        ManagedSettingsService.shared.syncScheduleStoreAfterRuleChange()
        dismiss()
    }
}
