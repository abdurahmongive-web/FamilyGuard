// AppState.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Глобальное состояние приложения. Решает, какой экран показать пользователю:
//
// 1. Первый запуск? → Onboarding (Welcome → Пошаговая инструкция → Выбор роли)
// 2. Onboarding пройден, роль = Parent? → Parent Dashboard
// 3. Onboarding пройден, роль = Child? → Child Dashboard

import Foundation
import SwiftUI
import UIKit

@MainActor
enum GuardianActions {
    private static var session = GuardianSession()
    static func unlock() { session.unlock() }
    static func lock() { session.lock() }
    static var current: UUID? {
        guard !FamilyLink.shared.blocked else { return nil }
        return session.activeToken(foreground: UIApplication.shared.applicationState == .active,
                            saved: AppGroupStorage.shared.loadUserRole().flatMap(UserRole.init(rawValue:)),
                            linked: FamilyLink.shared.archive.boundRole)
    }
}

@MainActor
final class AppState: ObservableObject {
    
    // MARK: - Navigation State
    
    enum NavigationState {
        /// Первый запуск — приветственный экран
        case onboarding
        /// Инструкция по настройке перед выбором роли
        case setupGuide
        /// Выбор роли — Parent или Child
        case roleSelection
        case roleUnavailable
        /// Авторизация родителя в Apple Screen Time
        case parentAuthorization
        /// Основной экран родителя
        case parentDashboard
        /// Основной экран ребёнка
        case childDashboard
    }
    
    @Published private(set) var currentState: NavigationState = .onboarding
    @Published private(set) var userRole: UserRole?
    
    init() {
        loadSavedState()
    }

    private var access: RoleAccess {
        let link = FamilyLink.shared
        return RoleAccess(saved: AppGroupStorage.shared.loadUserRole().flatMap(UserRole.init(rawValue:)),
                          linked: link.archive.boundRole, linkAvailable: link.allowsRoleChange)
    }
    
    // MARK: - Navigation Methods
    
    /// Переход к инструкции по настройке
    func proceedToSetupGuide() {
        guard currentState == .onboarding else { return }
        currentState = .setupGuide
    }
    
    /// Переход к выбору роли (после инструкции)
    func proceedToRoleSelection() {
        guard currentState == .setupGuide else { return }
        currentState = .roleSelection
    }
    
    /// Выбор роли и переход к соответствующему экрану
    func selectRole(_ role: UserRole) {
        let configureLocalParent = currentState == .parentDashboard && role == .parent && userRole == .parent
        guard currentState == .roleSelection || configureLocalParent,
              access.canSelect(role) else { return }
        userRole = role
        AppGroupStorage.shared.saveUserRole(role.rawValue)
        
        switch role {
        case .parent:
            currentState = .parentAuthorization
        case .child:
            proceedToChildDashboard()
        }
    }
    
    /// Переход к Parent Dashboard после успешной авторизации
    func proceedToParentDashboard() {
        guard currentState == .parentAuthorization, userRole == .parent,
              AppGroupStorage.shared.loadUserRole() == UserRole.parent.rawValue else { return }
        AppGroupStorage.shared.setOnboardingCompleted()
        currentState = .parentDashboard
    }
    
    /// Переход к Child Dashboard
    private func proceedToChildDashboard() {
        AppGroupStorage.shared.setOnboardingCompleted()
        currentState = .childDashboard
    }
    
    /// Сброс состояния
    func reset(parentPIN: String) async throws {
        guard canResetRole else { throw PINFailure.changed }
        guard let session = GuardianActions.current else { throw PINFailure.changed }
        try await GuardianAccess.shared.verify(.parent, code: parentPIN)
        try Task.checkCancellation()
        guard canResetRole, GuardianActions.current == session else { throw PINFailure.changed }
        GuardianActions.lock()
        AppGroupStorage.shared.resetOnboardingAndRole()
        UserDefaults.standard.removeObject(forKey: "guardianRemoteMode")
        userRole = nil
        currentState = .onboarding
    }

    private var canResetRole: Bool {
        currentState == .parentDashboard && userRole == .parent &&
        access.canReset && UIApplication.shared.applicationState == .active
    }
    
    // MARK: - Persistence
    
    private func loadSavedState() {
        let storage = AppGroupStorage.shared
        let policy = access
        guard !FamilyLink.shared.blocked else {
            currentState = .roleUnavailable
            return
        }
        guard let role = policy.effective else {
            // An unreadable role on a configured device is not a new install.
            if storage.hasCompletedOnboarding() || storage.loadUserRole() != nil || !policy.linkAvailable {
                currentState = .roleUnavailable
            }
            return
        }
        userRole = role
        switch role {
        case .parent:
            currentState = storage.hasCompletedOnboarding() || policy.linked != nil ? .parentDashboard : .parentAuthorization
        case .child:
            currentState = .childDashboard
        }
    }
}
