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
    var dirty = false
    var installed: LinkStamp?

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
    private var busyAgain = false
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
            value.receipt.request = UUID()
            value.dirty = true
            try save(value)
            await refresh()
        } catch { failure = .storage }
    }

    func refresh() async {
        guard let link = state?.identity else { return }
        if working { busyAgain = true; return }
        guard link.role == .child || state?.connected == true else { return }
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
        let record = try await cloud.read(link)
        guard try await cloud.account() == link.account, state?.identity.pair == link.pair,
              AppGroupStorage.shared.loadUserRole() == link.role.rawValue else { throw LinkFailure.account }
        let data = record["payload"] as? Data
        if link.role == .parent {
            if let data {
                let receipt = try JSONDecoder().decode(LinkReceipt.self, from: data)
                guard receipt.pair == link.pair else { throw LinkFailure.conflict }
                value.receipt = receipt
                try save(value)
            }
            if let next = value.outbox.pending {
                try await cloud.send(link, payload: JSONEncoder().encode(next)) { data in
                    let current = try data.map { try JSONDecoder().decode(LinkEnvelope.self, from: $0) }
                    return try value.outbox.needsWrite(over: current)
                }
                value.lastSent = next
                value.outbox.previous = next.stamp
                value.outbox.pending = nil
                try save(value)
            }
        } else {
            if let data {
                let message = try JSONDecoder().decode(LinkEnvelope.self, from: data)
                try receive(message, into: &value)
                try save(value)
            }
            if value.dirty {
                try await cloud.send(link, payload: JSONEncoder().encode(value.receipt)) { _ in true }
                value.dirty = false
                try save(value)
            }
        }
        lastCheck = Date()
    }

    private func receive(_ message: LinkEnvelope, into value: inout LinkState) throws {
        let link = value.identity
        let fresh = try message.stamp.delivery(for: link.pair, after: value.installed)
        if let seen = value.receipt.stamp {
            _ = try message.stamp.delivery(for: link.pair, after: seen)
        }
        let previous = value.receipt
        value.receipt.stamp = message.stamp
        value.connected = true
        value.invitation = nil
        if AuthorizationCenter.shared.authorizationStatus != .approved {
            value.receipt.result = .permissionRequired
        } else if fresh || previous.result == .permissionRequired {
            do {
                let rules = try JSONDecoder().decode(RemoteRules.self, from: message.rules)
                try (message.disconnect ? RemoteRules() : rules).install()
                value.installed = message.stamp
                value.receipt.result = message.disconnect ? .released : .installed
                if message.handledRequest == value.receipt.request || message.disconnect { value.receipt.request = nil }
            } catch LinkFailure.authorization { value.receipt.result = .permissionRequired }
            catch { value.receipt.result = .failed }
        }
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
                guard value.receipt.result == .released, !value.dirty else { throw LinkFailure.conflict }
                // Keep the release receipt available until the guardian has read it.
                do {
                    _ = try await cloud.read(link)
                    throw LinkFailure.conflict
                } catch let error as CKError where [.zoneNotFound, .unknownItem, .userDeletedZone, .permissionFailure].contains(error.code) {}
            }
            try await cloud.revoke(link)
            try save(nil)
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
