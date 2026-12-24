// FamilyGuardApp.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Главная точка входа (@main) iOS-приложения FamilyGuard.
// Инициализирует глобальные сервисы, отслеживает scenePhase и роутер навигации AppState.

import SwiftUI
import FamilyControls

@main
struct FamilyGuardApp: App {
    
    @UIApplicationDelegateAdaptor(LinkAppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase
    
    @StateObject private var appState = AppState()
    @StateObject private var familyControlsService = FamilyControlsService.shared
    @StateObject private var managedSettingsService = ManagedSettingsService.shared
    @StateObject private var deviceActivityService = DeviceActivityService.shared
    @StateObject private var parentalSettingsService = ParentalSettingsService.shared
    @StateObject private var localizationManager = LocalizationManager.shared
    @StateObject private var childProfileService = ChildProfileService.shared
    @StateObject private var subscriptionService = SubscriptionService.shared
    
    private var simulationRole: String? {
        #if DEBUG && targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--simulate-parent") { return "parent" }
        if args.contains("--simulate-child") { return "child" }
        #endif
        return nil
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG && targetEnvironment(simulator)
            if let simulationRole {
                SimulatorLinkView(role: simulationRole)
            } else {
                applicationContent
            }
            #else
            applicationContent
            #endif
        }
    }

    private var applicationContent: some View {
            currentContentView
                .environmentObject(appState)
                .environmentObject(familyControlsService)
                .environmentObject(managedSettingsService)
                .environmentObject(deviceActivityService)
                .environmentObject(parentalSettingsService)
                .environmentObject(localizationManager)
                .environmentObject(childProfileService)
                .environmentObject(subscriptionService)
                .environment(\.locale, Locale(identifier: localizationManager.currentLanguage.rawValue))
                .onChange(of: familyControlsService.authorizationStatus) { status in
                    Task { await FamilyLink.shared.authorizationChanged(status) }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                    subscriptionService.refreshStatus()
                }
                .onChange(of: scenePhase) { newPhase in
                    if newPhase == .active {
                        Task { await FamilyLink.shared.refresh() }
                        managedSettingsService.refreshFromStorage()
                        deviceActivityService.refreshActiveMonitorings()
                        parentalSettingsService.refreshFromStorage()
                        childProfileService.refreshFromStorage()
                        subscriptionService.refreshStatus()
                    }
                }
    }
    
    @ViewBuilder
    private var currentContentView: some View {
        switch appState.currentState {
        case .onboarding:
            WelcomeView {
                appState.proceedToSetupGuide()
            }
            
        case .setupGuide:
            SetupGuideView {
                appState.proceedToRoleSelection()
            }
            
        case .roleSelection:
            RoleSelectionView()
            
        case .parentAuthorization:
            ParentAuthorizationView()
            
        case .parentDashboard:
            GuardianAuthGateView {
                GuardianHome()
            }
            
        case .childDashboard:
            ChildDashboardView()
        }
    }
}
