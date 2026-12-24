import SwiftUI
import CloudKit
import FamilyControls

struct LinkState: Codable {
    let identity: LinkIdentity
    var invitation: URL?
    var connected = false
    var outbox = LinkOutbox()
    var lastSent: LinkEnvelope?
    var receipt: LinkReceipt
    var reportedAt: Date?
    var dirty = false
    var installed: LinkStamp?
    var lastReceived: LinkEnvelope?

    init(_ link: LinkIdentity) {
        identity = link
        receipt = LinkReceipt(pair: link.pair)
    }

    var code: String { invitation?.dataRepresentation.base64EncodedString() ?? "" }
    var latest: LinkEnvelope? { outbox.pending ?? lastSent }
}

@MainActor
final class FamilyLink: ObservableObject {
    static let shared = FamilyLink()
    @Published private(set) var state: LinkState?
    @Published private(set) var working = false
    @Published private(set) var failure: LinkFailure?
    @Published private(set) var lastCheck: Date?
    @Published private(set) var backgroundUnavailable = false
    private var subscribed = false
    private var blocked = false
    var allowsRoleChange: Bool { !blocked && !working && state == nil }
    private var busyAgain = false
    private var permissionLossPending = false
    private var retryTask: Task<Void, Never>?
    private var retryCount = 0
    private let file = URL.applicationSupportDirectory.appendingPathComponent("FamilyLink-v1.json")

    private init() {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do { state = try JSONDecoder().decode(LinkState.self, from: Data(contentsOf: file)) }
        catch { blocked = true; failure = .storage }
    }

    private func save(_ value: LinkState?) throws {
        do {
            if let value {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(value).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                var url = file
                var flags = URLResourceValues()
                flags.isExcludedFromBackup = true
                try url.setResourceValues(flags)
            } else if FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.removeItem(at: file)
            }
            state = value
        } catch { throw LinkFailure.storage }
    }

    private func perform(_ role: UserRole, _ operation: (LinkCloud) async throws -> Void) async {
        guard !working, !blocked else { return }
        working = true
        failure = nil
        defer {
            working = false
            if busyAgain {
                busyAgain = false
                Task { await refresh() }
            } else if failure == .unavailable {
                scheduleRetry()
            } else {
                retryTask?.cancel()
                retryTask = nil
                retryCount = 0
            }
        }
        do {
            guard AppGroupStorage.shared.loadUserRole() == role.rawValue,
                  state == nil || state?.identity.role == role else { throw LinkFailure.authorization }
            let cloud = try LinkCloud()
            if let link = state?.identity {
                guard try await cloud.account() == link.account else { throw LinkFailure.account }
            }
            try await operation(cloud)
        } catch let error as LinkFailure { failure = error }
        catch let error as CKError {
            switch error.code {
            case .notAuthenticated: failure = .account
            case .permissionFailure, .unknownItem, .zoneNotFound, .userDeletedZone: failure = .invitation
            case .serverRecordChanged: failure = .conflict
            default: failure = .unavailable
            }
        } catch { failure = .unavailable }
    }

    func invite(email: String) async {
        guard state == nil else { return }
        await perform(.parent) { cloud in
            let owner = try await cloud.account()
            let peer = try await cloud.resolve(email)
            guard owner != peer else { throw LinkFailure.invitation }
            let link = LinkIdentity(pair: UUID(), role: .parent, account: owner, peer: peer)
            var value = LinkState(link)
            value.invitation = try await cloud.offer(link)
            try save(value)
        }
    }

    func join(email: String, code: String) async {
        guard state == nil else { return }
        await perform(.child) { cloud in
            let storage = AppGroupStorage.shared
            guard storage.isAppGroupAvailable, storage.loadLimits().isEmpty, storage.loadSchedules().isEmpty,
                  !storage.isBlockNowActive(), storage.getBonusTimeExpiration() == nil else { throw LinkFailure.conflict }
            let peer = try await cloud.resolve(email)
            try await AuthorizationCenter.shared.requestAuthorization(for: .child)
            guard AuthorizationCenter.shared.authorizationStatus == .approved else { throw LinkFailure.authorization }
            let link = try await cloud.accept(code, role: .child, peer: peer, pair: nil)
            var value = LinkState(link)
            value.invitation = try await cloud.offer(link)
            value.dirty = true
            try save(value)
            try await synchronize(cloud)
        }
    }

    func confirm(code: String) async {
        guard var value = state, !value.connected else { return }
        await perform(.parent) { cloud in
            let link = value.identity
            let accepted = try await cloud.accept(code, role: .parent, peer: link.peer, pair: link.pair)
            guard link.account == accepted.account else { throw LinkFailure.account }
            value.connected = true
            value.invitation = nil
            try save(value)
            try await synchronize(cloud)
        }
    }

    func publish(_ rules: RemoteRules, disconnect: Bool = false, answer: Bool = false) async {
        guard !working, !blocked, var value = state, value.connected,
              value.identity.role == .parent, value.lastSent?.disconnect != true,
              AppGroupStorage.shared.loadUserRole() == UserRole.parent.rawValue else { return }
        do {
            try rules.validate()
            let payload = try JSONEncoder().encode(rules)
            guard payload.count < 500_000 else { throw LinkFailure.invalidRules }
            try value.outbox.enqueue(pair: value.identity.pair, rules: payload, disconnect: disconnect,
                                     request: answer ? value.receipt.request : value.lastSent?.handledRequest)
            try save(value)
            await refresh()
        } catch { failure = (error as? LinkFailure) ?? .invalidRules }
    }

    func ask() async {
        guard !working, var value = state, value.connected, value.identity.role == .child,
              value.receipt.request == nil, value.receipt.result != .released else { return }
        do {
            try value.receipt.askForTime()
            value.dirty = true
            try save(value)
            await refresh()
        } catch { failure = (error as? LinkFailure) ?? .storage }
    }

    // Retry transient failures while the app can run. A push, foreground
    // refresh or manual refresh can always start a new series of attempts.
    private func scheduleRetry() {
        let delays: [UInt64] = [3, 10, 30, 60]
        guard let value = state, value.connected || value.identity.role == .child,
              retryTask == nil, retryCount < delays.count else { return }
        let delay = delays[retryCount]
        let pair = value.identity.pair
        retryCount += 1
        retryTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: delay * 1_000_000_000) }
            catch { return }
            guard let self, !Task.isCancelled, self.state?.identity.pair == pair else { return }
            self.retryTask = nil
            await self.refresh(automaticRetry: true)
        }
    }

    func authorizationChanged(_ status: AuthorizationStatus) async {
        guard state?.identity.role == .child else { return }
        if status == .denied { permissionLossPending = true }
        await refresh()
    }

    func refresh(automaticRetry: Bool = false) async {
        guard let link = state?.identity else { return }
        if working { busyAgain = true; return }
        guard link.role == .child || state?.connected == true else { return }
        if !automaticRetry {
            retryTask?.cancel()
            retryTask = nil
            retryCount = 0
        }
        // Save a revocation even if the account check or network read fails.
        if link.role == .child, permissionLossPending || AuthorizationCenter.shared.authorizationStatus == .denied,
           var value = state {
            do {
                try value.receipt.recordPermissionLoss()
                if value.receipt != state?.receipt {
                    value.dirty = true
                    try save(value)
                }
                permissionLossPending = false
            } catch { failure = (error as? LinkFailure) ?? .storage; return }
        }
        await perform(link.role) { cloud in try await synchronize(cloud) }
    }

    private func synchronize(_ cloud: LinkCloud) async throws {
        guard var value = state else { return }
        let link = value.identity
        if !subscribed {
            do { try await cloud.subscribe(); subscribed = true }
            catch { backgroundUnavailable = true }
            if subscribed { backgroundUnavailable = false }
        }
        if link.role == .child && value.receipt.result == .released && !value.dirty { return }
        let record = try await cloud.read(link)
        guard try await cloud.account() == link.account, state?.identity.pair == link.pair,
              AppGroupStorage.shared.loadUserRole() == link.role.rawValue else { throw LinkFailure.account }
        let data = record["payload"] as? Data
        if link.role == .parent {
            let sync = GuardianSync(outbox: value.outbox, lastSent: value.lastSent,
                                    receipt: value.receipt, reportedAt: value.reportedAt)
            let incoming = try data.map { try JSONDecoder().decode(LinkReceipt.self, from: $0) }
            let updated = try await sync.reconcile(pair: link.pair, incoming: incoming,
                                                   modifiedAt: record.modificationDate) { next, check in
                try await cloud.send(link, payload: JSONEncoder().encode(next), check: check)
            }
            if value.outbox.pending != nil || updated.receipt != value.receipt || updated.reportedAt != value.reportedAt {
                value.lastSent = updated.lastSent
                value.outbox = updated.outbox
                value.receipt = updated.receipt
                value.reportedAt = updated.reportedAt
                try save(value)
            }
        } else {
            if let data {
                let message = try JSONDecoder().decode(LinkEnvelope.self, from: data)
                try receive(message, into: &value)
                try save(value)
            }
            if value.dirty {
                let reply = value.receipt
                try await cloud.send(link, payload: JSONEncoder().encode(reply)) { data in
                    let current = try data.map { try JSONDecoder().decode(LinkReceipt.self, from: $0) }
                    return try reply.needsWrite(over: current)
                }
                value.dirty = false
                try save(value)
            }
        }
        lastCheck = Date()
    }

    private func receive(_ message: LinkEnvelope, into value: inout LinkState) throws {
        let previous = value.receipt
        guard previous.pair == value.identity.pair else { throw LinkFailure.conflict }
        try value.receipt.receive(message, installed: &value.installed,
                                  authorized: AuthorizationCenter.shared.authorizationStatus == .approved,
                                  previous: value.lastReceived) {
            let rules = try JSONDecoder().decode(RemoteRules.self, from: message.rules)
            try (message.disconnect ? RemoteRules() : rules).install()
        }
        value.lastReceived = message
        value.connected = true
        value.invitation = nil
        value.dirty = value.dirty || previous != value.receipt
    }

    // A connected guardian first sends a release snapshot and waits for the
    // child's exact receipt. Loss of connectivity never removes restrictions.
    func finish() async {
        guard let value = state else { return }
        let link = value.identity
        await perform(link.role) { cloud in
            if link.role == .parent {
                guard !value.connected || (value.lastSent?.disconnect == true &&
                      value.receipt.stamp == value.lastSent?.stamp && value.receipt.result == .released)
                else { throw LinkFailure.conflict }
            } else {
                guard (!value.connected && value.installed == nil) ||
                      (value.receipt.result == .released && !value.dirty) else { throw LinkFailure.conflict }
                // Keep the release receipt available until the guardian has read it.
                do {
                    _ = try await cloud.read(link)
                    throw LinkFailure.conflict
                } catch let error as CKError where [.zoneNotFound, .unknownItem, .userDeletedZone, .permissionFailure].contains(error.code) {}
            }
            try await cloud.revoke(link)
            try save(nil)
            permissionLossPending = false
            lastCheck = nil
        }
    }
}

final class LinkAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        guard CKNotification(fromRemoteNotificationDictionary: userInfo)?.subscriptionID == "family-link-incoming-v1"
        else { completionHandler(.noData); return }
        Task { @MainActor in
            let link = FamilyLink.shared
            await link.refresh()
            completionHandler(link.failure == nil ? .newData : .failed)
        }
    }
}
