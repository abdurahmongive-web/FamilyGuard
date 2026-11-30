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
    
    // MARK: - Body
    
    var body: some View {
        Group {
            if limits.isEmpty {
                emptyStateView
            } else {
                limitsListView
            }
        }
        .navigationTitle("Daily Limits")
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
        .alert("Monitoring Error", isPresented: $showErrorAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(alertMessage)
        }
    }
    
    // MARK: - Subviews
    
    private var limitsListView: some View {
        List {
            ForEach($limits) { $limit in
                limitRow(limit: $limit)
            }
            .onDelete(perform: deleteLimit)
        }
        .listStyle(.insetGrouped)
    }
    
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
                            Text("\(totalCount) items")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            
            Toggle("", isOn: limit.isEnabled)
                .labelsHidden()
                .onChange(of: limit.wrappedValue.isEnabled) { isEnabled in
                    if isEnabled {
                        let started = deviceActivityService.startDailyLimitMonitoring(for: limit.wrappedValue)
                        if !started, let error = deviceActivityService.errorMessage, AppGroupStorage.shared.isAppGroupAvailable {
                            limit.wrappedValue.isEnabled = false
                            saveLimits()
                            alertMessage = error
                            showErrorAlert = true
                            return
                        }
                    } else {
                        deviceActivityService.stopDailyLimitMonitoring(for: limit.wrappedValue)
                    }
                    saveLimits()
                    ManagedSettingsService.shared.syncDailyLimitStoreAfterRuleChange()
                }
        }
        .padding(.vertical, 4)
    }
    
    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Image(systemName: "timer")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
            Text("No Limits Set")
                .font(.title3)
                .fontWeight(.bold)
            Text("Set daily usage limits for apps and categories. Tap '+' to create your first limit.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            NavigationLink {
                LimitEditorView { newLimit in
                    upsertLimit(newLimit)
                }
            } label: {
                Text("Create First Limit")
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
