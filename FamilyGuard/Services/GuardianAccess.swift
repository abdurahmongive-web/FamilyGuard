import Foundation
import Security
import CryptoKit
import CommonCrypto

// Use elapsed time, including sleep, for new lockouts. The date remains for
// migration of records written before the monotonic start was available.
enum AttemptClock {
    static var ticks: UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }

    static func remaining(start: UInt64, ticks: UInt64, duration: Int) -> Int {
        // After a restart with a smaller counter, count only time since boot.
        let elapsed = ticks >= start ? ticks - start : ticks
        return max(0, duration - Int(elapsed / 1_000_000_000))
    }
}

enum PINFailure: Error, Equatable {
    case unavailable, invalid, missing, changed
    case incorrect(remaining: Int), locked(seconds: Int)
}

protocol PINStorage: Sendable {
    func read(_ account: String) throws -> Data?
    func write(_ data: Data, account: String, create: Bool) throws
}

struct GuardianKeychain: PINStorage {
    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.familyguard.security",
         kSecAttrAccount as String: account]
    }

    func read(_ account: String) throws -> Data? {
        var request = query(account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw PINFailure.unavailable }
        return data
    }

    func write(_ data: Data, account: String, create: Bool) throws {
        let key = query(account)
        let values: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        // Initial setup can never replace a record that appeared in the meantime.
        let status = create
            ? SecItemAdd(key.merging(values) { _, new in new } as CFDictionary, nil)
            : SecItemUpdate(key as CFDictionary, values as CFDictionary)
        guard status == errSecSuccess else { throw PINFailure.unavailable }
    }
}

enum GuardianCode: String {
    case parent = "parent_pin_record"
    case quick = "quick_passcode_record"

    var limit: Int { self == .parent ? 5 : 3 }
    var legacyCounter: String { self == .parent ? "lockout_parentPin" : "lockout_quickPasscode" }
    func valid(_ pin: String) -> Bool {
        (4...(self == .parent ? 6 : 4)).contains(pin.count) && pin.allSatisfy(\.isNumber)
    }
}

// Keep the short-lived child action independent of changes to the wall clock.
struct QuickAccessGrant {
    private var expires: ContinuousClock.Instant?
    var isValid: Bool { expires.map { $0 > .now } ?? false }

    mutating func authorize(at now: ContinuousClock.Instant = .now) {
        expires = now.advanced(by: .seconds(30))
    }

    mutating func invalidate() { expires = nil }

    mutating func consume(at now: ContinuousClock.Instant = .now) -> Bool {
        defer { invalidate() }
        return expires.map { $0 > now } ?? false
    }
}

struct RoleAccess {
    let saved: UserRole?
    let linked: UserRole?
    let linkAvailable: Bool

    // A child binding always restricts this device. A parent binding alone
    // cannot establish a parent role if local storage is missing or disagrees.
    var effective: UserRole? {
        if linked == .child { return .child }
        if linked == .parent && saved != .parent { return nil }
        return saved
    }
    func canSelect(_ role: UserRole) -> Bool {
        linkAvailable && linked == nil && (saved == nil || saved == role)
    }
    var canReset: Bool { saved == .parent && canSelect(.parent) }
    var canLiftLocalRestrictions: Bool { saved == .child && canSelect(.child) }
}

// Session identifiers exist only in memory. A suspended editor cannot finish
// a privileged operation under another sign-in.
struct GuardianSession {
    private var token: UUID?

    mutating func unlock() { token = UUID() }
    mutating func lock() { token = nil }

    func activeToken(foreground: Bool, saved: UserRole?, linked: UserRole?) -> UUID? {
        guard foreground, saved == .parent, linked == nil || linked == .parent else { return nil }
        return token
    }
}

// Serialized, with no suspension between checking the lock, recording an
// attempt and validating a PIN. No emergency credentials are handled here.
actor GuardianAccess {
    static let shared = GuardianAccess(storage: GuardianKeychain())

    struct Status: Equatable {
        let identity: String
        let biometrics: Data?
        let seconds: Int

        func permitsBiometrics(_ state: Data?) -> Bool {
            seconds == 0 && biometrics?.isEmpty == false && biometrics == state
        }
    }

    private struct Attempts: Codable {
        var failedAttempts = 0
        var lockoutUntil: Date?
        var level: Int?
        var startTicks: UInt64?
        private static let intervals = [60, 300, 900, 1800, 3600]

        mutating func remaining(at date: Date, ticks: UInt64) throws -> Int {
            guard failedAttempts >= 0, (0...Self.intervals.count).contains(level ?? 0) else { throw PINFailure.unavailable }
            if let startTicks {
                guard lockoutUntil != nil, let level, level > 0 else { throw PINFailure.unavailable }
                let delay = Self.intervals[level - 1]
                let left = AttemptClock.remaining(start: startTicks, ticks: ticks, duration: delay)
                if left > 0 { return left }
                self.startTicks = nil
            } else {
                guard let until = lockoutUntil else { return 0 }
                let seconds = until.timeIntervalSince(date)
                guard seconds.isFinite else { throw PINFailure.unavailable }
                if seconds > 0 { return Int(min(ceil(seconds), Double(Int32.max))) }
            }
            lockoutUntil = nil
            failedAttempts = 0
            return 0
        }

        mutating func charge(_ kind: GuardianCode, at date: Date, ticks: UInt64) throws -> PINFailure {
            let seconds = try remaining(at: date, ticks: ticks)
            guard seconds == 0 else { throw PINFailure.locked(seconds: seconds) }
            guard failedAttempts < kind.limit else { throw PINFailure.unavailable }
            failedAttempts += 1
            if failedAttempts < kind.limit { return .incorrect(remaining: kind.limit - failedAttempts) }
            let intervals = Self.intervals
            let index = min(level ?? 0, intervals.count - 1)
            level = index + 1
            startTicks = ticks
            lockoutUntil = date.addingTimeInterval(TimeInterval(intervals[index]))
            return .locked(seconds: intervals[index])
        }
    }

    private struct Record: Codable {
        var version: Int?
        let saltHex: String
        let hashHex: String
        var attempts: Attempts?
        var biometrics: Data?
    }

    private let storage: PINStorage
    private let now: @Sendable () -> Date
    private let ticks: @Sendable () -> UInt64
    init(storage: PINStorage, now: @escaping @Sendable () -> Date = { Date() },
         ticks: @escaping @Sendable () -> UInt64 = { AttemptClock.ticks }) {
        self.ticks = ticks
        self.storage = storage
        self.now = now
    }

    private func read(_ kind: GuardianCode) throws -> Record? {
        guard let data = try storage.read(kind.rawValue) else { return nil }
        guard var record = try? JSONDecoder().decode(Record.self, from: data),
              record.saltHex.utf8.count == 32, record.saltHex.allSatisfy(\.isHexDigit),
              record.hashHex.utf8.count == 64, record.hashHex.allSatisfy(\.isHexDigit),
              record.version == nil || record.version == 2 else { throw PINFailure.unavailable }
        if record.version == nil {
            guard record.biometrics == nil else { throw PINFailure.unavailable }
            if record.attempts == nil, let legacy = try storage.read(kind.legacyCounter) {
                guard let attempts = try? JSONDecoder().decode(Attempts.self, from: legacy) else {
                    throw PINFailure.unavailable
                }
                record.attempts = attempts
            }
            if record.attempts == nil { record.attempts = Attempts() }
        }
        guard let attempts = record.attempts, (0...kind.limit).contains(attempts.failedAttempts),
              attempts.startTicks == nil || (attempts.failedAttempts == kind.limit && attempts.lockoutUntil != nil),
              kind == .parent || record.biometrics == nil else { throw PINFailure.unavailable }
        return record
    }

    func status(_ kind: GuardianCode) throws -> Status? {
        guard let record = try read(kind) else { return nil }
        guard var attempts = record.attempts else { throw PINFailure.unavailable }
        let seconds = try attempts.remaining(at: now(), ticks: ticks())
        guard seconds > 0 || attempts.failedAttempts < kind.limit else { throw PINFailure.unavailable }
        return Status(identity: record.saltHex, biometrics: record.biometrics, seconds: seconds)
    }

    private func save(_ record: Record, for kind: GuardianCode, create: Bool = false) throws {
        try storage.write(JSONEncoder().encode(record), account: kind.rawValue, create: create)
    }

    private static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func derive(_ pin: String, salt: String) throws -> String {
        let saltBytes = Array(salt.utf8)
        var key = [UInt8](repeating: 0, count: 32)
        let status = pin.withCString { password in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, pin.utf8.count,
                                 saltBytes, saltBytes.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                                 600_000, &key, 32)
        }
        guard status == kCCSuccess else { throw PINFailure.unavailable }
        return hex(key)
    }

    private func newRecord(_ code: String, biometrics: Data? = nil) throws -> Record {
        var bytes = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, 16, &bytes) == errSecSuccess else { throw PINFailure.unavailable }
        let salt = Self.hex(bytes)
        return Record(version: 2, saltHex: salt, hashHex: try Self.derive(code, salt: salt),
                      attempts: Attempts(), biometrics: biometrics)
    }

    func createParent(_ pin: String, biometrics: Data?) throws {
        guard GuardianCode.parent.valid(pin) else { throw PINFailure.invalid }
        guard try read(.parent) == nil else { throw PINFailure.changed }
        let record = try newRecord(pin, biometrics: biometrics)
        try Task.checkCancellation()
        try save(record, for: .parent, create: true)
    }

    func verify(_ kind: GuardianCode, code: String, enableBiometrics: Data? = nil) throws {
        try Task.checkCancellation()
        guard kind.valid(code) else { throw PINFailure.invalid }
        guard var record = try read(kind), var attempts = record.attempts else { throw PINFailure.missing }
        // Reserve the attempt durably before comparison. A failed write or a
        // process restart must not grant an uncounted guess.
        let denial = try attempts.charge(kind, at: now(), ticks: ticks())
        record.attempts = attempts
        try save(record, for: kind)
        let candidate: String
        if record.version == nil {
            let input = Data("\(record.saltHex):\(code)".utf8)
            candidate = Self.hex(Array(SHA256.hash(data: input)))
        } else {
            candidate = try Self.derive(code, salt: record.saltHex)
        }
        var difference: UInt8 = 0
        for (a, b) in zip(candidate.utf8, record.hashHex.utf8) { difference |= a ^ b }
        guard difference == 0 else { throw denial }
        if record.version == nil { record = try newRecord(code) }
        if !Task.isCancelled, kind == .parent, let enableBiometrics { record.biometrics = enableBiometrics }
        record.attempts = Attempts()
        try save(record, for: kind)
    }

    func confirmBiometrics(identity: String, state: Data?) throws {
        guard let latest = try status(.parent), latest.identity == identity,
              latest.permitsBiometrics(state) else { throw PINFailure.changed }
    }

    func disableBiometrics(parentPIN: String) throws {
        try verify(.parent, code: parentPIN)
        guard var record = try read(.parent) else { throw PINFailure.missing }
        record.biometrics = nil
        try Task.checkCancellation()
        try save(record, for: .parent)
    }

    func replace(_ kind: GuardianCode, code: String, currentParentPIN: String) throws {
        guard kind.valid(code) else { throw PINFailure.invalid }
        try verify(.parent, code: currentParentPIN)
        let create = try read(kind) == nil
        guard !create || kind == .quick else { throw PINFailure.missing }
        let record = try newRecord(code)
        try Task.checkCancellation()
        try save(record, for: kind, create: create)
    }
}
