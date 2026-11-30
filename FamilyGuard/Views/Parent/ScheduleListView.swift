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
        .navigationTitle("Schedules")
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
        .onChange(of: presetSelection) { newSelection in
            handlePresetSelection(newSelection)
        }
        .onAppear {
            loadSchedules()
        }
        .alert("Monitoring Error", isPresented: $showErrorAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(errorAlertMessage)
        }
    }
    
    // MARK: - Subviews
    
    private var schedulesListView: some View {
        List {
            presetButtonsSection
            
            Section {
                ForEach($schedules) { $schedule in
                    scheduleRow(schedule: $schedule)
                }
                .onDelete(perform: deleteSchedule)
            } header: {
                Text("Your Schedules")
            }
        }
        .listStyle(.insetGrouped)
    }
    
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
                                Text("Repeats daily")
                                    .font(.caption)
                            }
                            .foregroundStyle(.tertiary)
                        }
                    }
                    
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            
            Toggle("", isOn: schedule.isEnabled)
                .labelsHidden()
                .onChange(of: schedule.wrappedValue.isEnabled) { isEnabled in
                    if isEnabled {
                        let started = deviceActivityService.startScheduleMonitoring(for: schedule.wrappedValue)
                        if !started, let error = deviceActivityService.errorMessage, AppGroupStorage.shared.isAppGroupAvailable {
                            schedule.wrappedValue.isEnabled = false
                            saveSchedules()
                            errorAlertMessage = error
                            showErrorAlert = true
                            return
                        }
                    } else {
                        deviceActivityService.stopScheduleMonitoring(for: schedule.wrappedValue)
                    }
                    saveSchedules()
                    ManagedSettingsService.shared.syncScheduleStoreAfterRuleChange()
                }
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
                                
                                Text("Add \(preset.title)")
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
            Text("Quick Add")
        } footer: {
            Text("Tap a preset to quickly create a schedule with suggested times. You'll choose which apps to block.")
        }
    }
    
    private var emptyStateView: some View {
        VStack(spacing: 24) {
            VStack(spacing: 16) {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 48))
                    .foregroundColor(.secondary)
                Text("No Schedules")
                    .font(.title3)
                    .fontWeight(.bold)
                Text("Create schedules to automatically block apps during specific times like bedtime, school hours, or homework time.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                Button {
                    showEditorSheet = true
                } label: {
                    Text("Create Schedule")
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
            }
            
            VStack(alignment: .leading, spacing: 12) {
                Text("Or start with a preset:")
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
                                
                                Text(preset.title)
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
    
    private func loadSchedules() {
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
    
    private func handlePresetSelection(_ selection: FamilyActivitySelection) {
        guard !selection.applicationTokens.isEmpty ||
              !selection.categoryTokens.isEmpty ||
              !selection.webDomainTokens.isEmpty else {
            return
        }
        
        guard let presetType = selectedPresetType else {
            return
        }
        
        let newSchedule = presetType.createSchedule(with: selection)
        let started = deviceActivityService.startScheduleMonitoring(for: newSchedule)
        if !started, let error = deviceActivityService.errorMessage, AppGroupStorage.shared.isAppGroupAvailable {
            errorAlertMessage = error
            showErrorAlert = true
            selectedPresetType = nil
            presetSelection = FamilyActivitySelection()
            return
        }
        upsertSchedule(newSchedule)
        ManagedSettingsService.shared.syncScheduleStoreAfterRuleChange()
        selectedPresetType = nil
        presetSelection = FamilyActivitySelection()
    }
}

#Preview {
    NavigationStack {
        ScheduleListView()
            .environmentObject(DeviceActivityService.shared)
    }
}
