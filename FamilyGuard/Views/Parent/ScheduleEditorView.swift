// ScheduleEditorView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Экран создания и редактирования расписания блокировки.

import SwiftUI
import FamilyControls

struct ScheduleEditorView: View {
    let existingSchedule: BlockSchedule?
    let remote: Bool
    var onSave: ((BlockSchedule) -> Void)? = nil
    
    // MARK: - Environment
    
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var deviceActivityService: DeviceActivityService
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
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
    
    init(existingSchedule: BlockSchedule? = nil, remote: Bool = false, onSave: ((BlockSchedule) -> Void)? = nil) {
        self.existingSchedule = existingSchedule
        self.remote = remote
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
                    TextField(localizationManager.tr("Название расписания", "Schedule Name"), text: $name)
                } header: {
                    Text(localizationManager.tr("Название", "Name"))
                }
                
                Section {
                    DatePicker(
                        localizationManager.tr("Начало", "Start Time"),
                        selection: $startTime,
                        displayedComponents: .hourAndMinute
                    )
                    
                    DatePicker(
                        localizationManager.tr("Окончание", "End Time"),
                        selection: $endTime,
                        displayedComponents: .hourAndMinute
                    )
                    
                    if !isIntervalValid {
                        Text(localizationManager.tr(
                            "Длительность расписания должна быть не менее 15 минут (начало и конец не могут совпадать).",
                            "Schedule duration must be at least 15 minutes (start and end cannot be equal)."
                        ))
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text(localizationManager.tr("Интервал времени", "Time Range"))
                } footer: {
                    Text(localizationManager.tr(
                        "Расписание блокирует выбранные приложения между временем начала и окончания. Поддерживаются ночные интервалы (например, 22:00 — 07:00).",
                        "The schedule will block selected apps between the start and end times. Overnight schedules (e.g., 10 PM — 7 AM) are supported."
                    ))
                }
                
                Section {
                    Button {
                        isPickerPresented = true
                    } label: {
                        Label(localizationManager.tr("Выбрать приложения и категории", "Select Apps & Categories"), systemImage: "plus.app")
                    }
                    
                    if !selection.applicationTokens.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(localizationManager.tr("Приложения", "Applications"))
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
                            Text(localizationManager.tr("Категории", "Categories"))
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
                            Text(localizationManager.tr("Веб-домены", "Web Domains"))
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
                    Text(localizationManager.tr("Блокируемые приложения", "Apps to Block"))
                } footer: {
                    Text(localizationManager.tr(
                        "Выберите приложения, категории и сайты, которые будут заблокированы во время действия расписания.",
                        "Choose which apps, categories, and websites will be blocked during this schedule."
                    ))
                }
                
                Section {
                    Picker(localizationManager.tr("Предупредить за", "Warn Before"), selection: $warningMinutes) {
                        ForEach(availableWarningOptions, id: \.self) { minutes in
                            Text(localizationManager.tr("\(minutes) мин.", "\(minutes) minutes")).tag(minutes)
                        }
                    }
                } header: {
                    Text(localizationManager.tr("Предупреждение", "Warning"))
                } footer: {
                    Text(localizationManager.tr(
                        "За столько минут до начала расписания придёт уведомление.",
                        "A notification will be sent this many minutes before the schedule starts."
                    ))
                }
                
                Section {
                    Toggle(localizationManager.tr("Повторять ежедневно", "Repeat Daily"), isOn: $repeats)
                } footer: {
                    Text(localizationManager.tr(
                        "Когда включено, расписание автоматически повторяется каждый день. Если выключено — сработает один раз и отключится автоматически.",
                        "When enabled, this schedule will automatically repeat every day. When off, it runs once and disables automatically."
                    ))
                }
                
                Section {
                    Button {
                        saveSchedule()
                    } label: {
                        HStack {
                            Spacer()
                            Label(existingSchedule == nil
                                  ? localizationManager.tr("Сохранить расписание", "Save Schedule")
                                  : localizationManager.tr("Обновить расписание", "Update Schedule"),
                                  systemImage: "checkmark.circle.fill")
                                .font(.headline)
                            Spacer()
                        }
                    }
                    .disabled(!canSave)
                }
            }
            .navigationTitle(existingSchedule == nil
                             ? localizationManager.tr("Новое расписание", "New Schedule")
                             : localizationManager.tr("Редактировать расписание", "Edit Schedule"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localizationManager.tr("Отмена", "Cancel")) {
                        dismiss()
                    }
                }
            }
            .familyActivityPicker(
                isPresented: $isPickerPresented,
                selection: $selection
            )
            .alert(alertTitle, isPresented: $showAlert) {
                Button(localizationManager.tr("ОК", "OK")) {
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
    
    @MainActor
    private func saveSchedule() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            alertTitle = localizationManager.tr("Не удалось сохранить", "Cannot Save")
            alertMessage = localizationManager.tr("Введите название расписания.", "Please enter a schedule name.")
            shouldDismissAfterAlert = false
            showAlert = true
            return
        }
        
        guard isIntervalValid else {
            alertTitle = localizationManager.tr("Неверный интервал", "Invalid Time Range")
            alertMessage = localizationManager.tr("Длительность расписания должна быть не менее 15 минут.", "Schedule duration must be at least 15 minutes.")
            shouldDismissAfterAlert = false
            showAlert = true
            return
        }
        
        guard hasSelection else {
            alertTitle = localizationManager.tr("Не удалось сохранить", "Cannot Save")
            alertMessage = localizationManager.tr("Выберите хотя бы одно приложение, категорию или сайт.", "Please select at least one app, category, or website.")
            shouldDismissAfterAlert = false
            showAlert = true
            return
        }
        
        let startHour = Calendar.current.component(.hour, from: startTime)
        let startMinute = Calendar.current.component(.minute, from: startTime)
        let endHour = Calendar.current.component(.hour, from: endTime)
        let endMinute = Calendar.current.component(.minute, from: endTime)
        
        let resolvedIsEnabled = existingSchedule?.isEnabled ?? true
        let resolvedOneTimeEndDate: Date?
        if repeats {
            resolvedOneTimeEndDate = nil
        } else if resolvedIsEnabled {
            resolvedOneTimeEndDate = BlockSchedule.computeOneTimeWindow(
                startHour: startHour,
                startMinute: startMinute,
                endHour: endHour,
                endMinute: endMinute,
                relativeTo: Date()
            )?.end
        } else if let existing = existingSchedule,
                  !existing.repeats,
                  existing.startHour == startHour,
                  existing.startMinute == startMinute,
                  existing.endHour == endHour,
                  existing.endMinute == endMinute {
            resolvedOneTimeEndDate = existing.oneTimeEndDate
        } else {
            resolvedOneTimeEndDate = nil
        }

        let schedule = BlockSchedule(
            id: existingSchedule?.id ?? UUID(),
            name: trimmedName,
            startHour: startHour,
            startMinute: startMinute,
            endHour: endHour,
            endMinute: endMinute,
            selection: selection,
            isEnabled: resolvedIsEnabled,
            repeats: repeats,
            warningMinutesBefore: warningMinutes,
            createdAt: existingSchedule?.createdAt ?? Date(),
            oneTimeEndDate: resolvedOneTimeEndDate
        )
        
        if remote {
            onSave?(schedule)
            dismiss()
            return
        }

        let previousSchedules = AppGroupStorage.shared.loadSchedules()
        var updatedSchedules = previousSchedules
        if let index = updatedSchedules.firstIndex(where: { $0.id == schedule.id }) {
            updatedSchedules[index] = schedule
        } else {
            updatedSchedules.append(schedule)
        }
        AppGroupStorage.shared.saveSchedules(updatedSchedules)
        
        if let existing = existingSchedule, existing.isEnabled {
            deviceActivityService.stopScheduleMonitoring(for: existing)
        }
        
        if schedule.isEnabled {
            let started = deviceActivityService.startScheduleMonitoring(for: schedule)
            if !started {
                AppGroupStorage.shared.saveSchedules(previousSchedules)
                if let existing = existingSchedule, existing.isEnabled {
                    _ = deviceActivityService.startScheduleMonitoring(for: existing)
                }
                alertTitle = localizationManager.tr("Уведомление мониторинга", "Monitoring Notice")
                alertMessage = deviceActivityService.errorMessage ?? "Failed to start schedule monitoring."
                shouldDismissAfterAlert = false
                showAlert = true
                return
            }
        }
        
        if let onSave = onSave {
            onSave(schedule)
        }
        
        ManagedSettingsService.shared.syncScheduleStoreAfterRuleChange()
        dismiss()
    }
}
