// ScheduleListView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Экран управления расписаниями блокировки (создание, редактирование, пресеты, вкл/выкл, удаление).

import SwiftUI
import FamilyControls

struct ScheduleListView: View {
    
    // MARK: - State Properties
    
    @State private var schedules: [BlockSchedule] = []
    @State private var showEditorSheet: Bool = false
    @State private var editingSchedule: BlockSchedule?
    @State private var showPresetPicker: Bool = false
    @State private var selectedPresetType: PresetType?
    @State private var presetSelection: FamilyActivitySelection = FamilyActivitySelection()
    @State private var showErrorAlert: Bool = false
    @State private var errorAlertMessage: String = ""
    
    // MARK: - Environment
    
    @EnvironmentObject var deviceActivityService: DeviceActivityService
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
    // MARK: - Enum: Тип пресета
    
    private enum PresetType: CaseIterable {
        case bedtime
        case school
        case homework
        
        var title: String {
            switch self {
            case .bedtime: return "Bedtime"
            case .school: return "School"
            case .homework: return "Homework"
            }
        }

        func localizedTitle(language: AppLanguage) -> String {
            let isRu = language == .russian
            switch self {
            case .bedtime: return isRu ? "Сон" : "Bedtime"
            case .school: return isRu ? "Школа" : "School"
            case .homework: return isRu ? "Уроки" : "Homework"
            }
        }
        
        var icon: String {
            switch self {
            case .bedtime: return "moon.fill"
            case .school: return "building.2.fill"
            case .homework: return "book.fill"
            }
        }
        
        var color: Color {
            switch self {
            case .bedtime: return .indigo
            case .school: return .orange
            case .homework: return .green
            }
        }
        
        func createSchedule(with selection: FamilyActivitySelection) -> BlockSchedule {
            switch self {
            case .bedtime:
                return BlockSchedule.bedtimePreset(selection: selection)
            case .school:
                return BlockSchedule.schoolPreset(selection: selection)
            case .homework:
                return BlockSchedule.homeworkPreset(selection: selection)
            }
        }
    }
    
    // MARK: - Body
    
    var body: some View {
        Group {
            if schedules.isEmpty {
                emptyStateView
            } else {
                schedulesListView
            }
        }
        .navigationTitle(localizationManager.tr("Расписания", "Schedules"))
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showEditorSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showEditorSheet) {
            ScheduleEditorView { newSchedule in
                upsertSchedule(newSchedule)
            }
        }
        .sheet(item: $editingSchedule) { schedule in
            ScheduleEditorView(existingSchedule: schedule) { updatedSchedule in
                upsertSchedule(updatedSchedule)
            }
        }
        .familyActivityPicker(
            isPresented: $showPresetPicker,
            selection: $presetSelection
        )
        .onChange(of: showPresetPicker) { isPresented in
            if !isPresented {
                handlePresetSelection(presetSelection)
            }
        }
        .onAppear {
            loadSchedules()
        }
        .alert(localizationManager.tr("Ошибка мониторинга", "Monitoring Error"), isPresented: $showErrorAlert) {
            Button(localizationManager.tr("ОК", "OK"), role: .cancel) { }
        } message: {
            Text(errorAlertMessage)
        }
    }
    
    // MARK: - Subviews
    
    @MainActor
    private var schedulesListView: some View {
        List {
            presetButtonsSection
            
            Section {
                ForEach($schedules) { $schedule in
                    scheduleRow(schedule: $schedule)
                }
                .onDelete(perform: deleteSchedule)
            } header: {
                Text(localizationManager.tr("Ваши расписания", "Your Schedules"))
            }
        }
        .listStyle(.insetGrouped)
    }
    
    @MainActor
    private func scheduleRow(schedule: Binding<BlockSchedule>) -> some View {
        HStack {
            Button {
                editingSchedule = schedule.wrappedValue
            } label: {
                HStack {
                    scheduleIcon(for: schedule.wrappedValue)
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text(schedule.wrappedValue.name)
                            .font(.headline)
                            .foregroundStyle(schedule.wrappedValue.isEnabled ? .primary : .secondary)
                        
                        HStack(spacing: 4) {
                            Image(systemName: "clock")
                                .font(.caption)
                            Text(schedule.wrappedValue.formattedTimeRange)
                                .font(.subheadline)
                        }
                        .foregroundStyle(.secondary)
                        
                        if schedule.wrappedValue.repeats {
                            HStack(spacing: 4) {
                                Image(systemName: "repeat")
                                    .font(.caption2)
                                Text(localizationManager.tr("Повторяется ежедневно", "Repeats daily"))
                                    .font(.caption)
                            }
                            .foregroundStyle(.tertiary)
                        } else {
                            let isCompleted = !schedule.wrappedValue.isEnabled && schedule.wrappedValue.isExpiredOneTime()
                            HStack(spacing: 4) {
                                Image(systemName: isCompleted ? "checkmark.circle" : "1.circle")
                                    .font(.caption2)
                                Text(isCompleted
                                     ? localizationManager.tr("Однократно • Завершено", "One-time • Completed")
                                     : localizationManager.tr("Однократно", "One-time"))
                                    .font(.caption)
                            }
                            .foregroundStyle(isCompleted ? .secondary : .tertiary)
                        }
                    }
                    
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            
            Toggle("", isOn: Binding(
                get: { schedule.wrappedValue.isEnabled },
                set: { newValue in
                    setScheduleEnabled(newValue, for: schedule.wrappedValue.id)
                }
            ))
            .labelsHidden()
        }
        .padding(.vertical, 4)
    }
    
    private func scheduleIcon(for schedule: BlockSchedule) -> some View {
        let iconName: String
        let iconColor: Color
        
        switch schedule.name.lowercased() {
        case let name where name.contains("bedtime") || name.contains("sleep") || name.contains("сон"):
            iconName = "moon.fill"
            iconColor = .indigo
        case let name where name.contains("school") || name.contains("школ"):
            iconName = "building.2.fill"
            iconColor = .orange
        case let name where name.contains("homework") || name.contains("study") || name.contains("урок"):
            iconName = "book.fill"
            iconColor = .green
        default:
            iconName = "calendar.badge.clock"
            iconColor = .blue
        }
        
        return Image(systemName: iconName)
            .font(.body)
            .foregroundStyle(.white)
            .frame(width: 36, height: 36)
            .background(iconColor.gradient)
            .clipShape(Circle())
    }
    
    @MainActor
    private var presetButtonsSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(PresetType.allCases, id: \.title) { preset in
                        Button {
                            selectedPresetType = preset
                            presetSelection = FamilyActivitySelection()
                            showPresetPicker = true
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: preset.icon)
                                    .font(.title3)
                                    .foregroundStyle(.white)
                                    .frame(width: 44, height: 44)
                                    .background(preset.color.gradient)
                                    .clipShape(Circle())
                                
                                Text(localizationManager.tr(
                                    "+ \(preset.localizedTitle(language: localizationManager.currentLanguage))",
                                    "Add \(preset.localizedTitle(language: localizationManager.currentLanguage))"
                                ))
                                    .font(.caption)
                                    .fontWeight(.medium)
                                    .foregroundStyle(.primary)
                            }
                            .padding(.vertical, 8)
                            .padding(.horizontal, 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 4)
            }
        } header: {
            Text(localizationManager.tr("Быстрое добавление", "Quick Add"))
        } footer: {
            Text(localizationManager.tr(
                "Нажмите на шаблон, чтобы быстро создать расписание с рекомендуемым временем и выбрать приложения.",
                "Tap a preset to quickly create a schedule with suggested times. You'll choose which apps to block."
            ))
        }
    }
    
    @MainActor
    private var emptyStateView: some View {
        VStack(spacing: 24) {
            VStack(spacing: 16) {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 48))
                    .foregroundColor(.secondary)
                Text(localizationManager.tr("Нет расписаний", "No Schedules"))
                    .font(.title3)
                    .fontWeight(.bold)
                Text(localizationManager.tr(
                    "Создайте расписания, чтобы автоматически блокировать приложения во время сна, школы или домашних заданий.",
                    "Create schedules to automatically block apps during specific times like bedtime, school hours, or homework time."
                ))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                Button {
                    showEditorSheet = true
                } label: {
                    Text(localizationManager.tr("Создать расписание", "Create Schedule"))
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
            }
            
            VStack(alignment: .leading, spacing: 12) {
                Text(localizationManager.tr("Или начните с шаблона:", "Or start with a preset:"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                
                HStack(spacing: 12) {
                    ForEach(PresetType.allCases, id: \.title) { preset in
                        Button {
                            selectedPresetType = preset
                            presetSelection = FamilyActivitySelection()
                            showPresetPicker = true
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: preset.icon)
                                    .font(.title2)
                                    .foregroundStyle(.white)
                                    .frame(width: 50, height: 50)
                                    .background(preset.color.gradient)
                                    .clipShape(Circle())
                                
                                Text(preset.localizedTitle(language: localizationManager.currentLanguage))
                                    .font(.caption)
                                    .fontWeight(.medium)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
            .padding(.vertical, 16)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal)
        }
    }
    
    // MARK: - Data Methods
    
    @MainActor
    private func loadSchedules() {
        ManagedSettingsService.shared.syncScheduleStoreAfterRuleChange()
        schedules = AppGroupStorage.shared.loadSchedules()
    }
    
    private func saveSchedules() {
        AppGroupStorage.shared.saveSchedules(schedules)
    }
    
    private func upsertSchedule(_ schedule: BlockSchedule) {
        if let index = schedules.firstIndex(where: { $0.id == schedule.id }) {
            schedules[index] = schedule
        } else {
            schedules.append(schedule)
        }
        saveSchedules()
    }
    
    @MainActor
    private func setScheduleEnabled(_ isEnabled: Bool, for scheduleID: UUID) {
        guard let index = schedules.firstIndex(where: { $0.id == scheduleID }) else { return }
        guard schedules[index].isEnabled != isEnabled else { return }
        
        let previousOneTimeEndDate = schedules[index].oneTimeEndDate
        schedules[index].isEnabled = isEnabled
        if !schedules[index].repeats {
            if isEnabled {
                schedules[index].oneTimeEndDate = BlockSchedule.computeOneTimeWindow(
                    startHour: schedules[index].startHour,
                    startMinute: schedules[index].startMinute,
                    endHour: schedules[index].endHour,
                    endMinute: schedules[index].endMinute,
                    relativeTo: Date()
                )?.end
            } else {
                schedules[index].oneTimeEndDate = nil
            }
        }
        saveSchedules()
        
        if isEnabled {
            let started = deviceActivityService.startScheduleMonitoring(for: schedules[index])
            if !started, let error = deviceActivityService.errorMessage, AppGroupStorage.shared.isAppGroupAvailable {
                schedules[index].isEnabled = false
                schedules[index].oneTimeEndDate = previousOneTimeEndDate
                saveSchedules()
                errorAlertMessage = error
                showErrorAlert = true
                return
            }
        } else {
            deviceActivityService.stopScheduleMonitoring(for: schedules[index])
        }
        ManagedSettingsService.shared.syncScheduleStoreAfterRuleChange()
    }
    
    @MainActor
    private func deleteSchedule(at offsets: IndexSet) {
        for index in offsets {
            let schedule = schedules[index]
            if schedule.isEnabled {
                deviceActivityService.stopScheduleMonitoring(for: schedule)
            }
        }
        schedules.remove(atOffsets: offsets)
        saveSchedules()
        ManagedSettingsService.shared.syncScheduleStoreAfterRuleChange()
    }
    
    @MainActor
    private func handlePresetSelection(_ selection: FamilyActivitySelection) {
        defer {
            selectedPresetType = nil
            presetSelection = FamilyActivitySelection()
        }
        
        guard !selection.applicationTokens.isEmpty ||
              !selection.categoryTokens.isEmpty ||
              !selection.webDomainTokens.isEmpty else {
            return
        }
        
        guard let presetType = selectedPresetType else {
            return
        }
        
        let newSchedule = presetType.createSchedule(with: selection)
        upsertSchedule(newSchedule)
        
        let started = deviceActivityService.startScheduleMonitoring(for: newSchedule)
        if !started, let error = deviceActivityService.errorMessage, AppGroupStorage.shared.isAppGroupAvailable {
            schedules.removeAll { $0.id == newSchedule.id }
            saveSchedules()
            errorAlertMessage = error
            showErrorAlert = true
            return
        }
        
        ManagedSettingsService.shared.syncScheduleStoreAfterRuleChange()
    }
}

#Preview {
    NavigationStack {
        ScheduleListView()
            .environmentObject(DeviceActivityService.shared)
    }
}
