// EmergencyRecoveryService.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Управляет экстренным доступом и восстановлением при потере телефона опекуна или ребёнка.
// Все секреты (Мастер-PIN и Recovery Key) хэшируются с криптографической солью
// и хранятся исключительно в системном Keychain.

import Foundation
import Security

public final class EmergencyRecoveryService {
    
    public static let shared = EmergencyRecoveryService()
    
    private let legacyStorageKey = "familyguard.emergencyRecoveryConfig"
    
    private init() {
        // Удаляем устаревшие незашифрованные данные из UserDefaults, если они оставались
        if UserDefaults.standard.data(forKey: legacyStorageKey) != nil {
            UserDefaults.standard.removeObject(forKey: legacyStorageKey)
        }
    }
    
    // MARK: - Setup Recovery
    
    /// Создаёт новую конфигурацию экстренного восстановления (PIN должен состоять из 6 цифр).
    /// Возвращает сгенерированный аварийный ключ для одноразового показа опекуну.
    public func setupRecovery(pin: String, email: String) -> String? {
        let trimmedPin = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedPin.count == 6, trimmedPin.allSatisfy({ $0.isNumber }) else {
            return nil
        }
        
        let key = generateRecoveryKey()
        let saved = SecurityService.shared.saveEmergencySecrets(
            pin: trimmedPin,
            recoveryKey: key,
            email: email
        )
        guard saved else { return nil }
        print("🛡️ [EmergencyRecoveryService] Экстренный аккаунт настроен в Keychain.")
        return key
    }
    
    // MARK: - Verification
    
    /// Проверяет введённый Мастер-PIN
    public func verifyPin(_ pin: String) -> Bool {
        let trimmed = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return SecurityService.shared.verifyEmergencyPin(trimmed)
    }
    
    /// Проверяет введённый Аварийный ключ (Recovery Key)
    public func verifyRecoveryKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return SecurityService.shared.verifyEmergencyRecoveryKey(trimmed)
    }
    
    /// Экстренная разблокировка: снимает все ограничения и останавливает мониторинг
    @MainActor
    public func performEmergencyUnlock() -> Bool {
        DeviceActivityService.shared.stopAllMonitoring()
        ManagedSettingsService.shared.removeAllRestrictions()
        print("🚨 [EmergencyRecoveryService] Выполнена ЭКСТРЕННАЯ РАЗБЛОКИРОВКА устройства!")
        return true
    }
    
    // MARK: - Helpers
    
    private func generateRecoveryKey() -> String {
        let parts = (0..<4).map { _ -> String in
            var randomValue: UInt32 = 0
            let status = SecRandomCopyBytes(kSecRandomDefault, MemoryLayout<UInt32>.size, &randomValue)
            let number: Int
            if status == errSecSuccess {
                number = Int(randomValue % 9000) + 1000
            } else {
                number = Int.random(in: 1000...9999)
            }
            return String(format: "%04d", number)
        }
        return "FG-" + parts.joined(separator: "-")
    }
    
    public var backupContactEmail: String? {
        SecurityService.shared.loadEmergencyRecord()?.backupContactEmail
    }
    
    public var isRecoveryConfigured: Bool {
        SecurityService.shared.loadEmergencyRecord() != nil
    }
}
