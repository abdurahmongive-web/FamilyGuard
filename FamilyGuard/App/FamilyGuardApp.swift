// FamilyGuardApp.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Главная точка входа (@main) iOS-приложения FamilyGuard.
// Инициализирует глобальные сервисы, отслеживает scenePhase и роутер навигации AppState.

import SwiftUI
import FamilyControls
import CloudKit
import Combine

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

    #if DEBUG && targetEnvironment(simulator)
    private var uiFlow: Bool {
        ProcessInfo.processInfo.arguments.contains("--ui-flow")
    }

    private var screenshotScreen: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--screenshot-screen"), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    @ViewBuilder private var screenshotContent: some View {
        switch screenshotScreen {
        case "recovery-parent", "recovery-child", "recovery-relaunch":
            RecoveryTestHost(screen: screenshotScreen ?? "")
        case "parent": GuardianHome()
        case "child": ChildDashboardView()
        case "grant", "grant-en": GrantExtraTimeSheet()
        case "profiles": NavigationStack { ChildProfilesView() }
        case "rewards": NavigationStack { ParentRewardsDashboardView() }
        case "devices": NavigationStack { FamilyLinkView(role: .parent) }
        case "settings": NavigationStack { OptionalFeaturesSettingsView() }
        case "pro": PaywallView()
        case "child-quests": NavigationStack { ChildQuestsView() }
        default: currentContentView
        }
    }
    #endif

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

    @ViewBuilder private var rootContent: some View {
        #if DEBUG && targetEnvironment(simulator)
        screenshotContent
            .onAppear {
                if uiFlow {
                    AppGroupStorage.shared.saveUserRole(UserRole.parent.rawValue)
                    GuardianActions.unlock()
                }
                guard screenshotScreen != nil else { return }
                // An active process may still be on the launch screen on a busy simulator.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    let marker = FileManager.default.temporaryDirectory.appendingPathComponent("fg-rendered")
                    try? String(ProcessInfo.processInfo.processIdentifier).write(to: marker, atomically: true, encoding: .utf8)
                }
            }
        #else
        currentContentView
        #endif
    }

    private var applicationContent: some View {
            rootContent
                .environmentObject(appState)
                .environmentObject(familyControlsService)
                .environmentObject(managedSettingsService)
                .environmentObject(deviceActivityService)
                .environmentObject(parentalSettingsService)
                .environmentObject(localizationManager)
                .environmentObject(childProfileService)
                .environmentObject(subscriptionService)
                .environment(\.locale, Locale(identifier: localizationManager.currentLanguage.rawValue))
                .onAppear { try? FamilyLink.shared.completeRecovery() }
                .onChange(of: familyControlsService.authorizationStatus) { status in
                    Task { await FamilyLink.shared.authorizationChanged(status) }
                }
                .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged).receive(on: DispatchQueue.main)) { _ in
                    FamilyLink.shared.accountChanged()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                    managedSettingsService.refreshFromStorage()
                    deviceActivityService.restoreMissingMonitoring()
                    subscriptionService.refreshStatus()
                }
                .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
                    managedSettingsService.refreshFromStorage()
                    deviceActivityService.restoreMissingMonitoring()
                }
                .onChange(of: scenePhase) { newPhase in
                    if newPhase == .active {
                        try? FamilyLink.shared.completeRecovery()
                        Task { await FamilyLink.shared.refresh() }
                        managedSettingsService.refreshFromStorage()
                        deviceActivityService.restoreMissingMonitoring()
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
        case .roleUnavailable:
            Label(localizationManager.tr("Не удалось проверить роль. Разблокируйте iPhone и снова откройте FamilyGuard.",
                                         "Could not verify your role. Unlock the iPhone and reopen FamilyGuard."),
                  systemImage: "lock.shield")
                .padding()
            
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
