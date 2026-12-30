import Foundation
import CryptoKit

// Isolated test double. Never access the runner's real Keychain.
final class TestStore: PINStorage, @unchecked Sendable {
    var records: [String: Data] = [:]
    var unreadable: String?
    var writesUntilFailure: Int?
    var date = Date(timeIntervalSinceReferenceDate: 1_000_000)

    func read(_ account: String) throws -> Data? {
        precondition(!account.contains("emergency"))
        if unreadable == account { throw PINFailure.unavailable }
        return records[account]
    }

    func write(_ data: Data, account: String, create: Bool) throws {
        precondition(account == GuardianCode.parent.rawValue || account == GuardianCode.quick.rawValue)
        if let count = writesUntilFailure {
            guard count > 0 else { throw PINFailure.unavailable }
            writesUntilFailure = count - 1
        }
        guard create == (records[account] == nil) else { throw PINFailure.unavailable }
        records[account] = data
    }

    var offset: TimeInterval = 0
    func service() -> GuardianAccess {
        GuardianAccess(storage: self, now: { self.date.addingTimeInterval(self.offset) },
                       ticks: { UInt64(self.date.timeIntervalSinceReferenceDate) * 1_000_000_000 })
    }
}

func expect(_ error: PINFailure, _ action: () async throws -> Void) async throws {
    do { try await action(); fatalError("Unexpected access for \(error)") }
    catch let actual as PINFailure { precondition(actual == error, "Expected \(error), got \(actual)") }
}

func oldRecord(_ code: String) throws -> Data {
    let salt = "0123456789abcdef0123456789abcdef"
    let digest = SHA256.hash(data: Data("\(salt):\(code)".utf8))
    return try JSONEncoder().encode(["saltHex": salt, "hashHex": digest.map { String(format: "%02x", $0) }.joined()])
}

func testStorageAndBiometrics() async throws {
    let store = TestStore()
    let access = store.service()
    let account = GuardianCode.parent.rawValue
    let state = Data([1, 2])
    let empty = try await access.status(.parent)
    precondition(empty == nil)
    store.unreadable = account
    try await expect(.unavailable) { _ = try await access.status(.parent) }
    try await expect(.unavailable) { try await access.createParent("123456", biometrics: state) }
    store.unreadable = nil
    store.records[account] = Data("invalid".utf8)
    try await expect(.unavailable) { try await access.createParent("123456", biometrics: state) }
    store.records[account] = nil
    try await expect(.invalid) { try await access.createParent("123", biometrics: state) }
    try await access.createParent("123456", biometrics: state)
    try await expect(.changed) { try await access.createParent("4444", biometrics: nil) }
    let status = try await access.status(.parent)!
    try await access.confirmBiometrics(identity: status.identity, state: state)
    try await expect(.changed) { try await access.confirmBiometrics(identity: status.identity, state: Data([3])) }
    try await expect(.changed) { try await access.confirmBiometrics(identity: status.identity, state: nil) }
    store.writesUntilFailure = 0
    try await expect(.unavailable) { try await access.verify(.parent, code: "123456") }
    store.writesUntilFailure = 1
    try await expect(.unavailable) { try await access.verify(.parent, code: "123456") }
    store.writesUntilFailure = nil
    try await expect(.incorrect(remaining: 3)) { try await access.replace(.parent, code: "6789", currentParentPIN: "2222") }
    try await access.replace(.parent, code: "6789", currentParentPIN: "123456")
    try await expect(.incorrect(remaining: 4)) { try await access.verify(.parent, code: "123456") }
    try await access.verify(.parent, code: "6789", enableBiometrics: state)
    try await expect(.changed) { try await access.confirmBiometrics(identity: status.identity, state: state) }
    let newStatus = try await access.status(.parent)!
    try await access.confirmBiometrics(identity: newStatus.identity, state: state)
    try await access.disableBiometrics(parentPIN: "6789")
    try await expect(.changed) { try await access.confirmBiometrics(identity: newStatus.identity, state: state) }
    print("Passed: storage errors, initial enrollment, PIN replacement, biometric state changes")
}

func testMigrationAndLockout() async throws {
    let store = TestStore()
    let parent = GuardianCode.parent
    let quick = GuardianCode.quick
    store.records[parent.rawValue] = try oldRecord("1234")
    store.records[quick.rawValue] = try oldRecord("3456")
    store.records[parent.legacyCounter] = Data(#"{"failedAttempts":4}"#.utf8)
    store.unreadable = parent.legacyCounter
    try await expect(.unavailable) { try await store.service().verify(.parent, code: "1234") }
    store.unreadable = nil
    try await expect(.locked(seconds: 60)) { try await store.service().verify(.parent, code: "5555") }
    store.offset = 86400
    try await expect(.locked(seconds: 60)) { try await store.service().verify(.parent, code: "1234") }
    store.offset = -86400
    store.date.addTimeInterval(10)
    try await expect(.locked(seconds: 50)) { try await store.service().verify(.parent, code: "1234") }
    try await store.service().verify(.quick, code: "3456")
    store.offset = 0
    store.date.addTimeInterval(50)
    try await store.service().verify(.parent, code: "1234")
    for kind in [parent, quick] {
        let json = try JSONSerialization.jsonObject(with: store.records[kind.rawValue]!) as! [String: Any]
        precondition(json["version"] as? Int == 2)
    }
    let auth = store.service()
    let state = Data([1])
    try await auth.verify(.parent, code: "1234", enableBiometrics: state)
    let identity = try await auth.status(.parent)!.identity
    for delay in [60, 300] {
        for n in 1...5 {
            let denied: PINFailure = n == 5 ? .locked(seconds: delay) : .incorrect(remaining: 5 - n)
            try await expect(denied) { try await auth.verify(.parent, code: "2222") }
        }
        try await expect(.changed) { try await auth.confirmBiometrics(identity: identity, state: state) }
        try await expect(.locked(seconds: delay)) { try await auth.verify(.parent, code: "1234") }
        store.date.addTimeInterval(TimeInterval(delay))
    }
    try await auth.replace(.quick, code: "4000", currentParentPIN: "1234")
    try await expect(.incorrect(remaining: 2)) { try await auth.verify(.quick, code: "3456") }
    try await expect(.incorrect(remaining: 1)) { try await auth.verify(.quick, code: "3456") }
    try await expect(.locked(seconds: 60)) { try await auth.verify(.quick, code: "3456") }
    try await auth.verify(.parent, code: "1234")
    try await expect(.locked(seconds: 60)) { try await store.service().verify(.quick, code: "4000") }
    store.date.addTimeInterval(60)
    try await auth.verify(.quick, code: "4000")
    print("Passed: both legacy PINs, persistent lockout, escalation, independent counters")
}

func testActions() {
    var grant = QuickAccessGrant()
    let start = ContinuousClock.now
    precondition(!grant.consume(at: start))
    grant.authorize(at: start)
    precondition(grant.consume(at: start) && !grant.consume(at: start))
    grant.authorize(at: start)
    precondition(!grant.consume(at: start.advanced(by: .seconds(30))))
    grant.authorize(at: start)
    grant.invalidate()
    precondition(!grant.consume(at: start))
    let incompatible: [UserRole?] = [.child, nil]
    for saved in incompatible {
        let conflict = RoleAccess(saved: saved, linked: .parent, linkAvailable: true)
        precondition(conflict.effective == nil && !conflict.canReset && !conflict.canLiftLocalRestrictions)
    }
    precondition(RoleAccess(saved: .parent, linked: .parent, linkAvailable: true).effective == .parent)
    let linked = RoleAccess(saved: .parent, linked: .child, linkAvailable: true)
    precondition(linked.effective == .child && !linked.canReset && !linked.canSelect(.parent))
    let child = RoleAccess(saved: .child, linked: nil, linkAvailable: true)
    precondition(!child.canReset && !child.canSelect(.parent))
    let parent = RoleAccess(saved: .parent, linked: nil, linkAvailable: true)
    precondition(parent.canReset && !parent.canSelect(.child))
    precondition(!RoleAccess(saved: .parent, linked: nil, linkAvailable: false).canReset)
    precondition(child.canLiftLocalRestrictions && !linked.canLiftLocalRestrictions)
    precondition(!RoleAccess(saved: .child, linked: .child, linkAvailable: true).canLiftLocalRestrictions)
    precondition(!RoleAccess(saved: .child, linked: nil, linkAvailable: false).canLiftLocalRestrictions)
    var session = GuardianSession()
    precondition(session.activeToken(foreground: true, saved: .parent, linked: nil) == nil)
    session.unlock()
    let first = session.activeToken(foreground: true, saved: .parent, linked: .parent)
    precondition(first != nil)
    precondition(session.activeToken(foreground: false, saved: .parent, linked: nil) == nil)
    precondition(session.activeToken(foreground: true, saved: .child, linked: nil) == nil)
    precondition(session.activeToken(foreground: true, saved: .parent, linked: .child) == nil)
    precondition(session.activeToken(foreground: true, saved: nil, linked: .parent) == nil)
    session.lock()
    precondition(session.activeToken(foreground: true, saved: .parent, linked: nil) == nil)
    session.unlock()
    precondition(session.activeToken(foreground: true, saved: .parent, linked: nil) != first)
    print("Passed: role transition guards and single-use quick actions")
}

func testDamagedAttemptState() async throws {
    let store = TestStore()
    let access = store.service()
    try await access.createParent("123456", biometrics: nil)
    let key = GuardianCode.parent.rawValue
    let original = store.records[key]!
    var record = try JSONSerialization.jsonObject(with: original) as! [String: Any]
    for attempts in [["failedAttempts": -1], ["failedAttempts": 6],
                     ["failedAttempts": 1, "level": 1, "startTicks": 1, "lockoutUntil": 1]] {
        record["attempts"] = attempts
        let bytes = try JSONSerialization.data(withJSONObject: record)
        store.records[key] = bytes
        try await expect(.unavailable) { _ = try await access.status(.parent) }
        precondition(store.records[key] == bytes)
    }
    store.records[key] = original
    let status = try await access.status(.parent)
    precondition(status?.seconds == 0)
    print("Passed: damaged PIN counters are rejected without replacement")
}

try await testDamagedAttemptState()
try await testStorageAndBiometrics()
try await testMigrationAndLockout()
testActions()
