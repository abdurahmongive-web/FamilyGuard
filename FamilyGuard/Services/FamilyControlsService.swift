// FamilyControlsService.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Это ПЕРВЫЙ сервис, который запускается при работе приложения.
// Он отвечает за АВТОРИЗАЦИЮ — получение разрешения от Apple
// на использование Screen Time API.
//
// Без авторизации приложение НЕ МОЖЕТ:
// - Показать FamilyActivityPicker (выбор приложений)
// - Применить ограничения через ManagedSettings
// - Запустить мониторинг через DeviceActivity
//
// КАК ЭТО РАБОТАЕТ:
//
// 1. Приложение вызывает requestAuthorization()
// 2. iOS показывает СИСТЕМНЫЙ диалог (не наш — мы не можем его изменить)
// 3. Пользователь подтверждает или отказывает
// 4. Apple устанавливает статус авторизации:
//    - .notDetermined → ещё не спрашивали
//    - .denied → пользователь отказал
//    - .approved → разрешено (токены, но без подробных данных)
//    - .approvedWithDataAccess → разрешено + подробные данные (только ЕС)
// 5. Мы наблюдаем за изменениями статуса через Combine ($authorizationStatus)

import Foundation
import FamilyControls
import Combine

/// Сервис авторизации и управления FamilyControls.
///
/// @MainActor означает, что все методы этого класса выполняются
/// на главном потоке (main thread). Это нужно, потому что SwiftUI
/// обновляет интерфейс только с главного потока.
///
/// ObservableObject означает, что SwiftUI будет автоматически
/// перерисовывать экран, когда @Published свойства изменяются.
@MainActor
final class FamilyControlsService: ObservableObject {
    
    // MARK: - Singleton
    
    /// Единственный экземпляр сервиса.
    /// Использование: FamilyControlsService.shared
    static let shared = FamilyControlsService()
    
    // MARK: - Published Properties (SwiftUI наблюдает за ними)
    
    /// Текущий статус авторизации.
    /// Когда он меняется, SwiftUI автоматически обновляет интерфейс.
    @Published var authorizationStatus: AuthorizationStatus = .notDetermined
    
    /// Текущий выбор приложений/категорий родителем.
    /// Обновляется через FamilyActivityPicker.
    @Published var activitySelection = FamilyActivitySelection()
    
    /// Текст ошибки для отображения пользователю.
    @Published var errorMessage: String?
    
    /// Показывать ли ошибку в UI.
    @Published var showError: Bool = false
    
    // MARK: - Private Properties
    
    /// Набор подписок Combine (для наблюдения за изменениями).
    ///
    /// Combine — это фреймворк Apple для реактивного программирования.
    /// Мы "подписываемся" на изменения authorizationStatus,
    /// и каждый раз, когда Apple меняет статус, наш код получает уведомление.
    private var cancellables = Set<AnyCancellable>()
    
    // MARK: - Init
    
    private init() {
        // Подписываемся на изменения статуса авторизации от Apple.
        // Если пользователь отзовёт разрешение (в Настройках iOS),
        // мы узнаем об этом мгновенно.
        AuthorizationCenter.shared.$authorizationStatus
            .receive(on: DispatchQueue.main) // Гарантируем выполнение на главном потоке
            .sink { [weak self] newStatus in
                self?.authorizationStatus = newStatus
                print("📱 [FamilyControlsService] Статус авторизации: \(newStatus)")
            }
            .store(in: &cancellables)
        
        // Устанавливаем начальное значение
        self.authorizationStatus = AuthorizationCenter.shared.authorizationStatus
        
        // Загружаем ранее сохранённый выбор приложений
        if let savedSelection = AppGroupStorage.shared.loadSelection() {
            self.activitySelection = savedSelection
        }
    }
    
    // MARK: - Authorization Methods
    
    /// Запрашивает авторизацию для ИНДИВИДУАЛЬНОГО использования.
    ///
    /// Используется для:
    /// - Разработки и тестирования на одном iPhone
    /// - Приложений самоконтроля (не родительский контроль)
    ///
    /// НЕ требует Family Sharing.
    /// НЕ требует второго устройства.
    ///
    /// iOS покажет системный диалог:
    /// "FamilyGuard would like to manage your Screen Time"
    func requestIndividualAuthorization() async {
        do {
            // Эта строка вызывает СИСТЕМНЫЙ диалог Apple.
            // Мы не контролируем его внешний вид — это требование Apple.
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            
            // Если мы здесь — пользователь дал разрешение
            self.authorizationStatus = AuthorizationCenter.shared.authorizationStatus
            self.errorMessage = nil
            self.showError = false
            
            print("✅ [FamilyControlsService] Авторизация получена: \(authorizationStatus)")
            
        } catch {
            // Пользователь отказал ИЛИ произошла ошибка
            handleAuthorizationError(error)
        }
    }
    
    /// Запрашивает авторизацию для ДЕТСКОГО устройства.
    ///
    /// Используется для:
    /// - Реального родительского контроля
    /// - Устройство должно быть в Family Sharing группе
    ///
    /// ТРЕБУЕТ:
    /// - Apple Family Sharing настроен
    /// - На устройстве аккаунт ребёнка (до 18 лет)
    /// - Родитель должен ввести свой пароль Apple ID
    ///
    /// iOS покажет системный диалог с вводом родительского пароля.
    func requestChildAuthorization() async {
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .child)
            self.authorizationStatus = AuthorizationCenter.shared.authorizationStatus
            self.errorMessage = nil
            self.showError = false
            
            print("✅ [FamilyControlsService] Авторизация ребёнка получена: \(authorizationStatus)")
            
        } catch {
            handleAuthorizationError(error)
        }
    }
    
    /// Отзывает авторизацию.
    ///
    /// После отзыва:
    /// - Все ограничения ManagedSettings снимаются автоматически
    /// - Все мониторинги DeviceActivity останавливаются
    /// - Сохранённые токены становятся недействительными
    func revokeAuthorization() async {
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                AuthorizationCenter.shared.revokeAuthorization { result in
                    continuation.resume(with: result)
                }
            }
            self.authorizationStatus = .notDetermined
            self.errorMessage = nil
            self.showError = false
            
            // Очищаем сохранённые данные
            activitySelection = FamilyActivitySelection()
            AppGroupStorage.shared.clearSelection()
            if ParentalSettingsService.shared.settings.isStudyFocusEnabled {
                ParentalSettingsService.shared.setStudyFocusEnabled(false)
            }
            
            print("✅ [FamilyControlsService] Авторизация отозвана")
            
        } catch {
            print("❌ [FamilyControlsService] Ошибка отзыва: \(error.localizedDescription)")
            errorMessage = "Failed to revoke authorization: \(error.localizedDescription)"
            showError = true
        }
    }
    
    // MARK: - Selection Management
    
    /// Обновляет выбор приложений/категорий и сохраняет в App Group.
    ///
    /// Вызывается автоматически, когда FamilyActivityPicker закрывается
    /// и возвращает новый выбор.
    ///
    /// - Parameter selection: Новый выбор из FamilyActivityPicker
    func updateSelection(_ selection: FamilyActivitySelection) {
        self.activitySelection = selection
        AppGroupStorage.shared.saveSelection(selection)
        
        if ParentalSettingsService.shared.settings.isStudyFocusEnabled {
            if hasSelection {
                ManagedSettingsService.shared.setStudyFocusEnabled(true, selection: selection)
            } else {
                ParentalSettingsService.shared.setStudyFocusEnabled(false)
            }
        }
        
        print("✅ [FamilyControlsService] Выбор обновлён:")
        print("   Приложения: \(selection.applicationTokens.count)")
        print("   Категории: \(selection.categoryTokens.count)")
        print("   Веб-домены: \(selection.webDomainTokens.count)")
    }

    func clearError() {
        errorMessage = nil
        showError = false
    }
    
    // MARK: - Status Checks
    
    /// Авторизовано ли приложение (любой уровень).
    var isAuthorized: Bool {
        authorizationStatus == .approved
    }
    
    /// Доступны ли подробные данные об использовании.
    /// true только если .approvedWithDataAccess (EU DMA)
    var hasExtendedDataAccess: Bool {
        false
    }
    
    /// Есть ли выбранные приложения или категории.
    var hasSelection: Bool {
        !activitySelection.applicationTokens.isEmpty ||
        !activitySelection.categoryTokens.isEmpty ||
        !activitySelection.webDomainTokens.isEmpty
    }
    
    // MARK: - Error Handling
    
    /// Обрабатывает ошибки авторизации и формирует понятное сообщение.
    private func handleAuthorizationError(_ error: Error) {
        print("❌ [FamilyControlsService] Ошибка авторизации: \(error)")
        
        // Пытаемся извлечь конкретную ошибку FamilyControls
        if let fcError = error as? FamilyControlsError {
            switch fcError {
            case .restricted:
                errorMessage = "Screen Time is restricted on this device. Check Settings → Screen Time."
            case .unavailable:
                errorMessage = "Screen Time features are not available on this device."
            case .invalidAccountType:
                errorMessage = "This Apple Account type does not support Family Controls. A standard personal Apple Account is required."
            case .invalidArgument:
                errorMessage = "Invalid authorization request. Please try again."
            case .authorizationConflict:
                errorMessage = "Another app is already managing Screen Time on this device."
            case .authorizationCanceled:
                errorMessage = "Authorization was canceled. You can try again later."
            case .networkError:
                errorMessage = "Network error. Please check your internet connection and try again."
            default:
                errorMessage = "An unexpected error occurred: \(error.localizedDescription)"
            }
        } else {
            errorMessage = "Authorization failed: \(error.localizedDescription)"
        }
        
        showError = true
    }
}
