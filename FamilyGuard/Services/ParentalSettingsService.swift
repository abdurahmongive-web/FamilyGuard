// ParentalSettingsService.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Реактивный сервис для управления дополнительными настройками опекуна (ParentalSettings)
// с сохранением в AppGroupStorage, чтобы настройки были синхронизированы
// между экранами опекуна, ребёнка и расширениями.

import Foundation
import Combine

@MainActor
public final class ParentalSettingsService: ObservableObject {
    
    public static let shared = ParentalSettingsService()
    
    @Published public var settings: ParentalSettings
    
    private init() {
        self.settings = AppGroupStorage.shared.loadParentalSettings()
    }
    
    public func refreshFromStorage() {
        self.settings = AppGroupStorage.shared.loadParentalSettings()
    }
    
    public func setStudyFocusEnabled(_ enabled: Bool) {
        settings.isStudyFocusEnabled = enabled
        AppGroupStorage.shared.saveParentalSettings(settings)
        let selection = FamilyControlsService.shared.activitySelection
        ManagedSettingsService.shared.setStudyFocusEnabled(enabled, selection: selection)
    }
    
    public func setQuickPasscodeEnabled(_ enabled: Bool) {
        if enabled && !SecurityService.shared.hasQuickPasscode {
            settings.isQuickPasscodeEnabled = false
        } else {
            settings.isQuickPasscodeEnabled = enabled
        }
        AppGroupStorage.shared.saveParentalSettings(settings)
    }
    
    public func setHabitStreakEnabled(_ enabled: Bool) {
        settings.isHabitStreakEnabled = enabled
        AppGroupStorage.shared.saveParentalSettings(settings)
    }
}
