// LimitListView.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Главный экран управления дневными лимитами (создание, редактирование, вкл/выкл, удаление).

import SwiftUI

struct LimitListView: View {
    
    // MARK: - Properties
    
    @State private var limits: [AppLimit] = []
    @State private var showErrorAlert: Bool = false
    @State private var alertMessage: String = ""
    
    @EnvironmentObject var deviceActivityService: DeviceActivityService
    @ObservedObject private var localizationManager = LocalizationManager.shared
    
    // MARK: - Body
    
    var body: some View {
        Group {
            if limits.isEmpty {
                emptyStateView
            } else {
                limitsListView
            }
        }
        .navigationTitle(localizationManager.tr("Дневные лимиты", "Daily Limits"))
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                NavigationLink {
                    LimitEditorView { newLimit in
                        upsertLimit(newLimit)
                    }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .onAppear {
            loadLimits()
        }
        .alert(localizationManager.tr("Ошибка мониторинга", "Monitoring Error"), isPresented: $showErrorAlert) {
            Button(localizationManager.tr("ОК", "OK"), role: .cancel) { }
        } message: {
            Text(alertMessage)
        }
    }
    
    // MARK: - Subviews
    
    @MainActor
    private var limitsListView: some View {
        List {
            ForEach($limits) { $limit in
                limitRow(limit: $limit)
            }
            .onDelete(perform: deleteLimit)
        }
        .listStyle(.insetGrouped)
    }
    
    @MainActor
    private func limitRow(limit: Binding<AppLimit>) -> some View {
        HStack {
            NavigationLink {
                LimitEditorView(existingLimit: limit.wrappedValue) { updatedLimit in
                    upsertLimit(updatedLimit)
                }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(limit.wrappedValue.name)
                        .font(.headline)
                        .foregroundStyle(limit.wrappedValue.isEnabled ? .primary : .secondary)
                    
                    HStack(spacing: 8) {
                        Label(limit.wrappedValue.formattedLimit, systemImage: "clock.fill")
                            .font(.subheadline)
                            .foregroundStyle(.blue)
                        
                        let appCount = limit.wrappedValue.selection.applicationTokens.count
                        let catCount = limit.wrappedValue.selection.categoryTokens.count
                        let webCount = limit.wrappedValue.selection.webDomainTokens.count
                        let totalCount = appCount + catCount + webCount
                        
                        if totalCount > 0 {
                            Text(localizationManager.tr("\(totalCount) эл.", "\(totalCount) items"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            
            Toggle("", isOn: Binding(
                get: { limit.wrappedValue.isEnabled },
                set: { newValue in
                    setLimitEnabled(newValue, for: limit.wrappedValue.id)
                }
            ))
            .labelsHidden()
        }
        .padding(.vertical, 4)
    }
    
    @MainActor
    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Image(systemName: "timer")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
            Text(localizationManager.tr("Лимиты не заданы", "No Limits Set"))
                .font(.title3)
                .fontWeight(.bold)
            Text(localizationManager.tr(
                "Задайте дневные лимиты времени для приложений и категорий. Нажмите '+', чтобы создать первый лимит.",
                "Set daily usage limits for apps and categories. Tap '+' to create your first limit."
            ))
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            NavigationLink {
                LimitEditorView { newLimit in
                    upsertLimit(newLimit)
                }
            } label: {
                Text(localizationManager.tr("Создать первый лимит", "Create First Limit"))
                    .fontWeight(.semibold)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.vertical, 40)
    }
    
    // MARK: - Data Methods
    
    private func loadLimits() {
        limits = AppGroupStorage.shared.loadLimits()
    }
    
    private func saveLimits() {
        AppGroupStorage.shared.saveLimits(limits)
    }
    
    private func upsertLimit(_ limit: AppLimit) {
        if let index = limits.firstIndex(where: { $0.id == limit.id }) {
            limits[index] = limit
        } else {
            limits.append(limit)
        }
        saveLimits()
    }
    
    @MainActor
    private func setLimitEnabled(_ isEnabled: Bool, for limitID: UUID) {
        guard let index = limits.firstIndex(where: { $0.id == limitID }) else { return }
        guard limits[index].isEnabled != isEnabled else { return }
        
        limits[index].isEnabled = isEnabled
        saveLimits()
        
        if isEnabled {
            let started = deviceActivityService.startDailyLimitMonitoring(for: limits[index])
            if !started, let error = deviceActivityService.errorMessage, AppGroupStorage.shared.isAppGroupAvailable {
                limits[index].isEnabled = false
                saveLimits()
                alertMessage = error
                showErrorAlert = true
                return
            }
        } else {
            deviceActivityService.stopDailyLimitMonitoring(for: limits[index])
        }
        ManagedSettingsService.shared.syncDailyLimitStoreAfterRuleChange()
    }
    
    @MainActor
    private func deleteLimit(at offsets: IndexSet) {
        for index in offsets {
            let limit = limits[index]
            if limit.isEnabled {
                deviceActivityService.stopDailyLimitMonitoring(for: limit)
            }
        }
        limits.remove(atOffsets: offsets)
        saveLimits()
        ManagedSettingsService.shared.syncDailyLimitStoreAfterRuleChange()
    }
}

#Preview {
    NavigationStack {
        LimitListView()
            .environmentObject(DeviceActivityService.shared)
            .environmentObject(FamilyControlsService.shared)
    }
}
