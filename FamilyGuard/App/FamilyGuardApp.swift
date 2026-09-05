// FamilyGuardApp.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Главная точка входа (@main) iOS-приложения FamilyGuard.
// Инициализирует глобальные сервисы и роутер навигации AppState.

import SwiftUI
import FamilyControls

@main
struct FamilyGuardApp: App {
    
    @StateObject private var appState = AppState()
    @StateObject private var familyControlsService = FamilyControlsService.shared
    @StateObject private var managedSettingsService = ManagedSettingsService.shared
    
    var body: some Scene {
        WindowGroup {
            currentContentView
                .environmentObject(appState)
                .environmentObject(familyControlsService)
                .environmentObject(managedSettingsService)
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
            ParentDashboardView()
            
        case .childDashboard:
            ChildDashboardView()
        }
    }
}
