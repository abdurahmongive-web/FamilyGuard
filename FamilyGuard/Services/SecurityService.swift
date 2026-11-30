// SecurityService.swift
// FamilyGuard
//
// ЗАЧЕМ ЭТОТ ФАЙЛ:
// Обеспечивает безопасное хранение секретов (PIN-коды, хэши, ключи восстановления,
// счётчики блокировки от подбора) в системном Keychain с использованием
// криптографически стойкой соли (random salt) и SHA-256.

import Foundation
import Security
import CryptoKit

public final class SecurityService {
    
    public static let shared = SecurityService()
    
    private let keychainService = "com.familyguard.security"
    
    private enum Account {
        static let quickPasscodeRecord = "quick_passcode_record"
        static let parentPinRecord = "parent_pin_record"
        static let emergencyRecord = "emergency_recovery_record"
        static let lockoutPrefix = "lockout_"
    }
    
    private struct SaltedHashRecord: Codable {
        let saltHex: String
        let hashHex: String
    }
    
    public struct StoredEmergencyRecord: Codable {
        public let masterPinSaltHex: String
        public let masterPinHashHex: String
        public let recoveryKeySaltHex: String
        public let recoveryKeyHashHex: String
        public let backupContactEmail: String
        public let createdAt: Date
    }
    
    private struct LockoutRecord: Codable {
        var failedAttempts: Int
        var lockoutUntil: Date?
    }
    
    private init() {}
    
    // MARK: - Salted Hashing
    
    private func generateSaltHex(byteCount: Int = 16) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        if status == errSecSuccess {
            return bytes.map { String(format: "%02x", $0) }.joined()
        }
        return UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }
    
    private func saltedSHA256(secret: String, saltHex: String) -> String {
        let combined = "\(saltHex):\(secret)"
        let digest = SHA256.hash(data: Data(combined.utf8))
        return digest.compactMap { String(format: "%02x", $0) }.joined()
    }
    
    private func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let lhsBytes = Array(lhs.utf8)
        let rhsBytes = Array(rhs.utf8)
        guard lhsBytes.count == rhsBytes.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<lhsBytes.count {
            diff |= lhsBytes[i] ^ rhsBytes[i]
        }
        return diff == 0
    }
    
    // MARK: - Quick 4-Digit Passcode (на телефоне ребёнка)
    
    public var hasQuickPasscode: Bool {
        loadCodable(SaltedHashRecord.self, account: Account.quickPasscodeRecord) != nil
    }
    
    @discardableResult
    public func setQuickPasscode(_ code: String) -> Bool {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 4, trimmed.allSatisfy({ $0.isNumber }) else {
            return false
        }
        let salt = generateSaltHex()
        let hash = saltedSHA256(secret: trimmed, saltHex: salt)
        let record = SaltedHashRecord(saltHex: salt, hashHex: hash)
        let saved = saveCodable(record, account: Account.quickPasscodeRecord)
        if saved {
            resetLockout(for: "quickPasscode")
        }
        return saved
    }
    
    public func clearQuickPasscode() {
        deleteKeychainItem(account: Account.quickPasscodeRecord)
        resetLockout(for: "quickPasscode")
    }
    
    public func verifyQuickPasscode(_ code: String) -> Bool {
        guard let record = loadCodable(SaltedHashRecord.self, account: Account.quickPasscodeRecord) else {
            return false
        }
        let candidate = saltedSHA256(secret: code, saltHex: record.saltHex)
        return constantTimeEquals(candidate, record.hashHex)
    }
    
    // MARK: - Parent App Lock PIN (4-6 цифр для панели опекуна)
    
    public var hasParentPin: Bool {
        loadCodable(SaltedHashRecord.self, account: Account.parentPinRecord) != nil
    }
    
    @discardableResult
    public func setParentPin(_ pin: String) -> Bool {
        let trimmed = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (4...6).contains(trimmed.count), trimmed.allSatisfy({ $0.isNumber }) else {
            return false
        }
        let salt = generateSaltHex()
        let hash = saltedSHA256(secret: trimmed, saltHex: salt)
        let record = SaltedHashRecord(saltHex: salt, hashHex: hash)
        let saved = saveCodable(record, account: Account.parentPinRecord)
        if saved {
            resetLockout(for: "parentPin")
        }
        return saved
    }
    
    public func clearParentPin() {
        deleteKeychainItem(account: Account.parentPinRecord)
        resetLockout(for: "parentPin")
    }
    
    public func verifyParentPin(_ pin: String) -> Bool {
        guard let record = loadCodable(SaltedHashRecord.self, account: Account.parentPinRecord) else {
            return false
        }
        let candidate = saltedSHA256(secret: pin, saltHex: record.saltHex)
        return constantTimeEquals(candidate, record.hashHex)
    }
    
    // MARK: - Emergency Recovery Storage (в Keychain с солью)
    
    public func saveEmergencySecrets(pin: String, recoveryKey: String, email: String) -> Bool {
        let pinSalt = generateSaltHex()
        let pinHash = saltedSHA256(secret: pin, saltHex: pinSalt)
        
        let normalizedKey = recoveryKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let keySalt = generateSaltHex()
        let keyHash = saltedSHA256(secret: normalizedKey, saltHex: keySalt)
        
        let record = StoredEmergencyRecord(
            masterPinSaltHex: pinSalt,
            masterPinHashHex: pinHash,
            recoveryKeySaltHex: keySalt,
            recoveryKeyHashHex: keyHash,
            backupContactEmail: email.trimmingCharacters(in: .whitespacesAndNewlines),
            createdAt: Date()
        )
        let saved = saveCodable(record, account: Account.emergencyRecord)
        if saved {
            resetLockout(for: "emergencyRecovery")
        }
        return saved
    }
    
    public func loadEmergencyRecord() -> StoredEmergencyRecord? {
        loadCodable(StoredEmergencyRecord.self, account: Account.emergencyRecord)
    }
    
    public func verifyEmergencyPin(_ pin: String) -> Bool {
        guard let record = loadEmergencyRecord() else { return false }
        let candidate = saltedSHA256(secret: pin, saltHex: record.masterPinSaltHex)
        return constantTimeEquals(candidate, record.masterPinHashHex)
    }
    
    public func verifyEmergencyRecoveryKey(_ key: String) -> Bool {
        guard let record = loadEmergencyRecord() else { return false }
        let normalized = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let candidate = saltedSHA256(secret: normalized, saltHex: record.recoveryKeySaltHex)
        return constantTimeEquals(candidate, record.recoveryKeyHashHex)
    }
    
    // MARK: - Persistent Anti-Brute-Force Lockout
    
    public func remainingLockoutSeconds(for scope: String) -> Int {
        guard var record = loadCodable(LockoutRecord.self, account: Account.lockoutPrefix + scope) else {
            return 0
        }
        guard let until = record.lockoutUntil else {
            return 0
        }
        let remaining = Int(ceil(until.timeIntervalSinceNow))
        if remaining <= 0 {
            record.lockoutUntil = nil
            record.failedAttempts = 0
            _ = saveCodable(record, account: Account.lockoutPrefix + scope)
            return 0
        }
        return remaining
    }
    
    public func currentFailedAttempts(for scope: String) -> Int {
        _ = remainingLockoutSeconds(for: scope)
        return loadCodable(LockoutRecord.self, account: Account.lockoutPrefix + scope)?.failedAttempts ?? 0
    }
    
    public func recordFailedAttempt(
        for scope: String,
        maxAttempts: Int,
        lockoutDuration: TimeInterval
    ) -> (isLockedOut: Bool, failedAttempts: Int, lockoutSeconds: Int) {
        let existingSeconds = remainingLockoutSeconds(for: scope)
        if existingSeconds > 0 {
            let attempts = loadCodable(LockoutRecord.self, account: Account.lockoutPrefix + scope)?.failedAttempts ?? maxAttempts
            return (true, attempts, existingSeconds)
        }
        
        var record = loadCodable(LockoutRecord.self, account: Account.lockoutPrefix + scope)
            ?? LockoutRecord(failedAttempts: 0, lockoutUntil: nil)
        record.failedAttempts += 1
        
        if record.failedAttempts >= maxAttempts {
            let until = Date().addingTimeInterval(lockoutDuration)
            record.lockoutUntil = until
            _ = saveCodable(record, account: Account.lockoutPrefix + scope)
            return (true, record.failedAttempts, Int(ceil(lockoutDuration)))
        } else {
            _ = saveCodable(record, account: Account.lockoutPrefix + scope)
            return (false, record.failedAttempts, 0)
        }
    }
    
    public func resetLockout(for scope: String) {
        deleteKeychainItem(account: Account.lockoutPrefix + scope)
    }
    
    // MARK: - Keychain Primitives
    
    private func saveCodable<T: Encodable>(_ value: T, account: String) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
        
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus == errSecItemNotFound {
            var newItem = query
            newItem[kSecValueData as String] = data
            newItem[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(newItem as CFDictionary, nil)
            return addStatus == errSecSuccess
        }
        return false
    }
    
    private func loadCodable<T: Decodable>(_ type: T.Type, account: String) -> T? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(T.self, from: data)
    }
    
    private func deleteKeychainItem(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
