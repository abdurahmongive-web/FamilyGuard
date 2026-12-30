import SwiftUI
import CloudKit
import FamilyControls
import Network

@MainActor
final class FamilyLink: ObservableObject {
    static let shared = FamilyLink()
    @Published private(set) var archive = LinkArchive()
    private(set) var blocked = false
    private var devices: [UUID?: DeviceLink] = [:]
    fileprivate var inviting = false
    private let file: URL
    fileprivate private(set) var guardianAccess = GuardianAccess.shared
    #if DEBUG && targetEnvironment(simulator)
    private var isolatedTest = false

    // Exercise the real archive and PIN logic without accessing a live family.
    init(testDirectory: UUID, screen: String, access: GuardianAccess) throws {
        isolatedTest = true
        guardianAccess = access
        file = FileManager.default.temporaryDirectory.appendingPathComponent(testDirectory.uuidString)
            .appendingPathComponent("recovery-test.json")
        if screen == "recovery-parent" {
            var parent = LinkState(LinkIdentity(pair: UUID(), role: .parent, account: "test-parent", peer: "test-child"),
                                   profileID: UUID())
            parent.connected = true
            archive = try LinkArchive().replacing(nil, with: parent)
        } else {
            let saved = try JSONDecoder().decode(LinkArchive.self, from: Data(contentsOf: file))
            if screen == "recovery-child" {
                guard let message = saved.entries.first?.outbox.pending else { throw LinkFailure.storage }
                let child = LinkState(LinkIdentity(pair: message.stamp.pair, role: .child, account: "test-child", peer: "test-parent"))
                let installed = try child.receiving(message, authorized: true, checkpoint: { _ in }) { _ in }
                try persist(LinkArchive().replacing(nil, with: installed))
            } else {
                archive = saved
            }
        }
    }
    #endif
    private let pathMonitor = NWPathMonitor()
    private var connectivity = LinkConnectivity()

    private init() {
        file = URL.applicationSupportDirectory.appendingPathComponent("FamilyLink-v1.json")
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self, self.connectivity.reconnected(available: available),
                      !self.archive.entries.isEmpty else { return }
                _ = await self.refresh()
            }
        }
        pathMonitor.start(queue: .main)
        do { archive = try JSONDecoder().decode(LinkArchive.self, from: Data(contentsOf: file)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return }
        catch { blocked = true }
    }

    var allowsRoleChange: Bool {
        !blocked && archive.recovery == nil && archive.entries.isEmpty && !devices.values.contains { $0.working }
    }

    // A legacy local code has no association with a remote guardian.
    // Use the same gate before presentation, after verification and at use.
    var allowsLocalQuickAccess: Bool {
        RoleAccess(saved: AppGroupStorage.shared.loadUserRole().flatMap(UserRole.init(rawValue:)),
                   linked: archive.boundRole, linkAvailable: allowsRoleChange).canLiftLocalRestrictions
    }

    func recover(code: String, pair: UUID) throws {
        guard !blocked else { throw LinkFailure.storage }
        #if DEBUG && targetEnvironment(simulator)
        if !isolatedTest { try checkChildStorage() }
        #else
        try checkChildStorage()
        #endif
        try consume(code: code, pair: pair)
    }

    private func checkChildStorage() throws {
        guard AppGroupStorage.shared.isAppGroupAvailable,
              AppGroupStorage.shared.loadUserRole() == UserRole.child.rawValue
        else { throw LinkFailure.storage }
    }

    private func consume(code: String, pair: UUID) throws {
        try archive.recover(code: code, pair: pair, now: Date()) { updated in
            try persist(updated)
            if updated.recovery != nil {
                devices.removeValue(forKey: nil)?.cancelRetry()
            } else {
                devices[nil]?.adoptAttempt(updated.entry(for: nil))
            }
        }
        try completeRecovery()
    }

    // Safe to repeat if termination interrupted cleanup after the archive commit.
    func completeRecovery() throws {
        guard !blocked, archive.recovery != nil else { return }
        #if DEBUG && targetEnvironment(simulator)
        if isolatedTest { return }
        #endif
        let storage = AppGroupStorage.shared
        guard storage.isAppGroupAvailable else { throw LinkFailure.storage }
        try RecoveryBarrier.setPaused(true)
        DeviceActivityService.shared.stopAllMonitoring()
        storage.saveLimits([])
        storage.saveSchedules([])
        storage.clearSelection()
        ManagedSettingsService.shared.removeAllRestrictions()
        guard storage.checkedLimits(required: true)?.isEmpty == true, storage.checkedSchedules(required: true)?.isEmpty == true,
              !storage.isBlockNowActive(), !storage.isChildProtectionEnabled(),
              storage.getBonusTimeExpiration() == nil else { throw LinkFailure.storage }
    }

    func canDeleteProfile(_ id: UUID) -> Bool {
        !blocked && archive.entry(for: id) == nil && devices[id]?.working != true
    }

    func device(for profileID: UUID?) -> DeviceLink {
        if let existing = devices[profileID] { return existing }
        let device = DeviceLink(family: self, profileID: profileID, state: archive.entry(for: profileID))
        devices[profileID] = device
        return device
    }

    fileprivate func current(_ device: DeviceLink) -> Bool {
        !blocked && devices[device.profileID] === device
    }

    fileprivate func save(_ value: LinkState?, from device: DeviceLink) throws {
        guard current(device), value == nil || value?.profileID == device.profileID else { throw LinkFailure.conflict }
        let updated = try archive.replacing(device.state, with: value)
        if archive.recovery != nil && updated.recovery == nil {
            // Only an empty, newly authenticated policy can cross this barrier.
            try completeRecovery()
            try RecoveryBarrier.setPaused(false)
            do { try persist(updated) }
            catch {
                if archive.recovery != nil { try? RecoveryBarrier.setPaused(true) }
                throw error
            }
        } else {
            try persist(updated)
        }
    }

    func assign(pair: UUID, to profileID: UUID) throws {
        guard GuardianActions.current != nil else { throw LinkFailure.authorization }
        guard !ChildProfileService.shared.storageError, let old = archive.entries.first(where: { $0.identity.pair == pair }),
              devices[old.profileID]?.working != true, canDeleteProfile(profileID)
        else { throw LinkFailure.conflict }
        let profiles = Set(ChildProfileService.shared.profiles.map(\.id))
        try persist(archive.assigning(pair: pair, to: profileID, profiles: profiles))
        devices.removeValue(forKey: old.profileID)?.cancelRetry()
        devices.removeValue(forKey: profileID)?.cancelRetry()
        let device = device(for: profileID)
        Task { await device.refresh() }
    }

    private func persist(_ updated: LinkArchive) throws {
        guard !blocked else { throw LinkFailure.storage }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(updated).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            archive = updated
            var url = file
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try url.setResourceValues(flags)
        } catch {
            // If the write succeeded but file protection metadata failed, stop
            // further changes until the committed archive is reloaded.
            blocked = true
            objectWillChange.send()
            throw LinkFailure.storage
        }
    }

    func authorizationChanged(_ status: AuthorizationStatus) async {
        guard archive.entries.first?.identity.role == .child else { return }
        await device(for: nil).authorizationChanged(status)
    }

    @discardableResult
    func refresh() async -> Bool {
        guard !blocked else { return false }
        let tasks = archive.entries.map { entry in
            let device = device(for: entry.profileID)
            return Task { @MainActor in
                await device.refresh()
                return device.failure == nil
            }
        }
        var success = true
        for task in tasks {
            if !(await task.value) { success = false }
        }
        return success
    }

    fileprivate let accountSession = LinkAccountSession()

    var accountGeneration: UUID { accountSession.generation }

    func accountChanged() {
        GuardianActions.lock()
        objectWillChange.send()
        accountSession.invalidate()
        subscription?.task.cancel()
        subscription = nil
        for device in devices.values { device.invalidateAccount() }
        Task { await refresh() }
    }

    // A shared-database subscription covers all pairs for one iCloud account.
    private var subscription: (account: String, task: Task<Bool, Never>)?
    fileprivate func subscribe(_ cloud: LinkCloud, account: String) async -> Bool {
        if let subscription, subscription.account == account { return await subscription.task.value }
        let generation = accountSession.generation
        let task = Task {
            do { try await cloud.subscribe(); return true }
            catch { return false }
        }
        subscription = (account, task)
        let success = await task.value
        guard generation == accountSession.generation else { return false }
        if !success && subscription?.account == account { subscription = nil }
        return success
    }
}

@MainActor
final class DeviceLink: ObservableObject, Identifiable {
    let id = UUID()
    let profileID: UUID?
    private unowned let family: FamilyLink
    @Published private(set) var state: LinkState?
    @Published private(set) var working = false
    @Published private(set) var journal = LinkJournal()
    private(set) var observedSince = Date()
    @Published private(set) var failure: LinkFailure? {
        didSet { if let failure { journal.record(.error(failure)) } }
    }
    @Published private(set) var lastCheck: Date? {
        didSet { if let lastCheck { journal.record(.synchronized, at: lastCheck) } }
    }
    @Published private(set) var backgroundUnavailable = false
    private var waitingForRefresh: [CheckedContinuation<Void, Never>] = []
    private var permissionLossPending = false
    private var retryTask: Task<Void, Never>?
    private var retryCount = 0

    fileprivate init(family: FamilyLink, profileID: UUID?, state: LinkState?) {
        self.family = family
        self.profileID = profileID
        self.state = state
    }

    fileprivate func adoptAttempt(_ updated: LinkState?) {
        state = updated
    }

    var accountGeneration: UUID { family.accountGeneration }

    fileprivate func invalidateAccount() {
        cancelRetry()
        lastCheck = nil
        backgroundUnavailable = true
        if state != nil { failure = .account }
    }

    fileprivate func cancelRetry() {
        retryTask?.cancel()
        retryTask = nil
        retryCount = 0
    }

    private func save(_ value: LinkState?) throws {
        var updated = value
        let now = Date()
        updated?.trackDelivery(from: state, now: now)
        try family.save(updated, from: self)
        if state?.identity != updated?.identity {
            journal = LinkJournal()
            observedSince = now
            lastCheck = nil
            backgroundUnavailable = false
        }
        if let updated, state.map(LinkDelivery.init) != LinkDelivery(updated) {
            journal.record(.delivery(LinkDelivery(updated)), at: now)
        }
        state = updated
    }

    // Account lookup only. Never subscribe, apply a policy or flush the queue
    // when the user opens diagnostics.
    func checkAccount() async -> AccountCheck? {
        let identity = state?.identity
        let generation = accountGeneration
        let result: AccountCheck
        #if targetEnvironment(simulator)
        result = .simulator
        #else
        do {
            let cloud = try LinkCloud(session: family.accountSession)
            let account = try await cloud.account()
            result = identity == nil || identity?.account == account ? .available : .wrongAccount
        } catch LinkFailure.account { result = .wrongAccount }
        catch { result = .unavailable }
        #endif
        guard !Task.isCancelled, generation == accountGeneration,
              family.current(self), identity == state?.identity else { return nil }
        journal.record(.account(result))
        return result
    }

    private func perform(_ role: UserRole, _ operation: (LinkCloud) async throws -> Void) async {
        guard !working, family.current(self) else { return }
        let generation = accountGeneration
        working = true
        failure = nil
        defer {
            if generation != accountGeneration { failure = .account }
            working = false
            if !waitingForRefresh.isEmpty {
                // Push completion must wait for a read started after the push.
                let waiting = waitingForRefresh
                waitingForRefresh.removeAll()
                Task {
                    await refresh()
                    for waiter in waiting { waiter.resume() }
                }
            } else if failure == .unavailable ||
                        (failure == nil && state?.identity.role == .child &&
                         state?.installing != nil && state?.receipt.result == .failed) {
                scheduleRetry()
            } else {
                cancelRetry()
            }
        }
        do {
            guard AppGroupStorage.shared.loadUserRole() == role.rawValue,
                  state == nil || state?.identity.role == role else { throw LinkFailure.authorization }
            let cloud = try LinkCloud(session: family.accountSession)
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
        guard let session = GuardianActions.current else { failure = .authorization; return }
        guard !ChildProfileService.shared.storageError, state == nil, let profileID, ChildProfileService.shared.profiles.contains(where: { $0.id == profileID })
        else { return }
        guard !family.inviting else { failure = .conflict; return }
        family.inviting = true
        defer { family.inviting = false }
        await perform(.parent) { cloud in
            let owner = try await cloud.account()
            let peer = try await cloud.resolve(email)
            guard owner != peer else { throw LinkFailure.invitation }
            let link = LinkIdentity(pair: UUID(), role: .parent, account: owner, peer: peer)
            var value = LinkState(link, profileID: profileID)
            guard family.archive.entries.allSatisfy({ $0.identity.account == owner }) else { throw LinkFailure.account }
            guard !family.archive.entries.contains(where: { $0.identity.peer == peer }) else { throw LinkFailure.duplicatePeer }
            _ = try family.archive.replacing(nil, with: value)
            guard session == GuardianActions.current else { throw LinkFailure.authorization }
            value.invitation = try await cloud.offer(link)
            try cloud.requireCurrent()
            guard session == GuardianActions.current else { throw LinkFailure.authorization }
            try save(value)
        }
    }

    func join(email: String, code: String) async {
        guard state == nil, profileID == nil, family.archive.entries.isEmpty else { return }
        await perform(.child) { cloud in
            let storage = AppGroupStorage.shared
            try family.completeRecovery()
            guard storage.isAppGroupAvailable, storage.checkedLimits()?.isEmpty == true, storage.checkedSchedules()?.isEmpty == true,
                  !storage.isBlockNowActive(), storage.getBonusTimeExpiration() == nil else { throw LinkFailure.conflict }
            let owner = try await cloud.account()
            let peer = try await cloud.resolve(email)
            let recovery = family.archive.recovery
            if let recovery {
                guard recovery.former.peer == peer, try await cloud.account() == recovery.former.account
                else { throw LinkFailure.account }
                // Retire the old private reply zone before offering a fresh one.
                try await cloud.revoke(recovery.former)
            }
            try await AuthorizationCenter.shared.requestAuthorization(for: .child)
            guard AuthorizationCenter.shared.authorizationStatus == .approved else { throw LinkFailure.authorization }
            let link = try await cloud.accept(code, role: .child, owner: owner, peer: peer, pair: nil)
            guard family.archive.acceptsReplacement(link) else { throw LinkFailure.conflict }
            var value = LinkState(link)
            value.receipt.recoveredAt = recovery?.date
            value.invitation = try await cloud.offer(link)
            try cloud.requireCurrent()
            value.dirty = true
            try save(value)
            try await synchronize(cloud)
        }
    }

    func confirm(code: String, pair: UUID) async {
        guard let session = GuardianActions.current else { failure = .authorization; return }
        guard var value = state, value.identity.pair == pair, !value.connected else { return }
        await perform(.parent) { cloud in
            let link = value.identity
            guard session == GuardianActions.current else { throw LinkFailure.authorization }
            let accepted = try await cloud.accept(code, role: .parent, owner: link.account, peer: link.peer, pair: link.pair)
            guard link.account == accepted.account else { throw LinkFailure.account }
            // A replacement guardian must see the recovery event before being
            // allowed to send the first rules, including after a failed join.
            let record = try await cloud.read(link)
            _ = try await cloud.account(expected: link.account)
            guard let bytes = record["payload"] as? Data,
                  let initial = try? JSONDecoder().decode(LinkReceipt.self, from: bytes),
                  initial.pair == pair, initial.result == .ready, initial.stamp == nil,
                  initial.recoveryID == nil else { throw LinkFailure.conflict }
            guard session == GuardianActions.current else { throw LinkFailure.authorization }
            guard family.current(self), state == value else { throw LinkFailure.conflict }
            value.receipt = initial
            value.connected = true
            value.invitation = nil
            try save(value)
            try await synchronize(cloud)
        }
    }

    func prepareRecovery(pin: String, pair: UUID) async throws -> RecoveryCode {
        guard let session = GuardianActions.current, state?.identity.pair == pair,
              state?.identity.role == .parent, state?.connected == true else { throw PINFailure.changed }
        try await family.guardianAccess.verify(.parent, code: pin)
        guard !Task.isCancelled, session == GuardianActions.current, family.current(self),
              state?.identity.pair == pair else { throw PINFailure.changed }
        return try RecoveryCode(pair: pair)
    }

    func registerRecovery(_ draft: RecoveryCode, session: UUID) throws {
        guard session == GuardianActions.current, !working, family.current(self), var value = state
        else { throw PINFailure.changed }
        try value.queueRecovery(draft.verifier, emptyRules: JSONEncoder().encode(RemoteRules()))
        try save(value)
        Task { await refresh() }
    }

    func publish(_ rules: RemoteRules, from displayed: LinkState, disconnect: Bool = false, answer: Bool = false) async {
        guard GuardianActions.current != nil else { failure = .authorization; return }
        guard !working, family.current(self), var value = state, value.connected,
              value.identity.role == .parent, value.lastSent?.disconnect != true,
              AppGroupStorage.shared.loadUserRole() == UserRole.parent.rawValue else { return }
        do {
            try rules.validate()
            let payload = try JSONEncoder().encode(rules)
            guard payload.count < 500_000 else { throw LinkFailure.invalidRules }
            try value.queue(payload, from: displayed, disconnect: disconnect, answer: answer)
            try save(value)
            await refresh()
        } catch { failure = (error as? LinkFailure) ?? .invalidRules }
    }

    // Persist both sides of a decision (history and deadline) in one archive
    // write before attempting any network operation.
    @discardableResult
    func changeQuest(_ action: QuestAction, from displayed: LinkState) async -> Bool {
        if state?.identity.role == .parent && GuardianActions.current == nil {
            failure = .authorization
            return false
        }
        guard !working, family.current(self), var value = state,
              AppGroupStorage.shared.loadUserRole() == value.identity.role.rawValue else { return false }
        do {
            var policy: RemoteRules?
            if case .decide(_, .approved) = action {
                guard value.identity.role == .parent, let data = value.lastSent?.rules else { throw LinkFailure.conflict }
                policy = try JSONDecoder().decode(RemoteRules.self, from: data)
            }
            let currentBonus = policy?.bonusUntil
            try value.changeQuest(action, from: displayed, now: Date(), currentBonus: currentBonus) { end in
                guard var updated = policy else { throw LinkFailure.invalidRules }
                updated.bonusUntil = end
                try updated.validate()
                return try JSONEncoder().encode(updated)
            }
            try save(value)
            await refresh()
            return true
        } catch {
            failure = (error as? LinkFailure) ?? .invalidRules
            return false
        }
    }

    func ask(pair: UUID) async {
        guard !working, family.current(self), var value = state, value.identity.pair == pair, value.connected,
              value.identity.role == .child, AppGroupStorage.shared.loadUserRole() == UserRole.child.rawValue,
              value.installing == nil,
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
        guard family.current(self), let link = state?.identity else { return }
        // A revocation must survive termination even while a previous cloud
        // read or write is suspended. Older callbacks cannot clear this reply.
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
        if working {
            await withCheckedContinuation { waitingForRefresh.append($0) }
            return
        }
        guard link.role == .child || state?.connected == true else { return }
        if !automaticRetry { cancelRetry() }
        await perform(link.role) { cloud in try await synchronize(cloud) }
    }

    private func synchronize(_ cloud: LinkCloud) async throws {
        guard var value = state else { return }
        let link = value.identity
        let subscribed = await family.subscribe(cloud, account: link.account)
        try cloud.requireCurrent()
        backgroundUnavailable = !subscribed
        if try !value.needsPolicyRead() {
            if value.dirty {
                guard try await cloud.account() == link.account,
                      AppGroupStorage.shared.loadUserRole() == link.role.rawValue else { throw LinkFailure.account }
                try await sendReceipt(value, via: cloud)
                lastCheck = Date()
            }
            return
        }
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
            try cloud.requireCurrent()
            guard family.current(self), state == value else { throw LinkFailure.conflict }
            if value.outbox.pending != nil || updated.receipt != value.receipt || updated.reportedAt != value.reportedAt {
                value.lastSent = updated.lastSent
                value.outbox = updated.outbox
                value.receipt = updated.receipt
                value.reportedAt = updated.reportedAt
                try save(value)
            }
        } else {
            guard family.current(self), state == value else { return }
            if let data {
                let message = try JSONDecoder().decode(LinkEnvelope.self, from: data)
                let authorized = !permissionLossPending && AuthorizationCenter.shared.authorizationStatus == .approved
                value = try value.receiving(message, authorized: authorized, checkpoint: { try save($0) }) { interrupted in
                    let rules = try JSONDecoder().decode(RemoteRules.self, from: message.rules)
                    if family.archive.recovery != nil {
                        guard !message.disconnect, message.recovery != nil, rules.limits.isEmpty,
                              rules.schedules.isEmpty, rules.block == nil, rules.bonusUntil == nil,
                              message.quests == nil else { throw LinkFailure.conflict }
                        try family.completeRecovery()
                    } else {
                        try (message.disconnect ? RemoteRules() : rules).install(interrupted: interrupted)
                    }
                }
                if state != value { try save(value) }
            } else if value.installing != nil || value.lastReceived != nil {
                throw LinkFailure.conflict
            }
            // save() also records the local queue time. Send the committed
            // snapshot so stale callbacks cannot acknowledge a newer reply.
            if let committed = state, committed.dirty {
                try await sendReceipt(committed, via: cloud)
            }
        }
        lastCheck = Date()
    }

    private func sendReceipt(_ value: LinkState, via cloud: LinkCloud) async throws {
        let sent = try await value.sendingReceipt { bytes, check in
            try await cloud.send(value.identity, payload: bytes) { data in
                guard self.family.current(self), self.state == value else { throw LinkFailure.conflict }
                return try check(data)
            }
        }
        try cloud.requireCurrent()
        guard family.current(self), state == value else { throw LinkFailure.conflict }
        try save(sent)
    }

    // A connected guardian first sends a release snapshot and waits for the
    // child's exact receipt. Loss of connectivity never removes restrictions.
    func finish(pair: UUID) async {
        guard let value = state, value.identity.pair == pair else { return }
        let link = value.identity
        let session = GuardianActions.current
        await perform(link.role) { cloud in
            if link.role == .parent {
                guard let session, session == GuardianActions.current else { throw LinkFailure.authorization }
                guard !value.connected || (value.lastSent?.disconnect == true &&
                      value.receipt.stamp == value.lastSent?.stamp && value.receipt.result == .released)
                else { throw LinkFailure.conflict }
            } else {
                guard (!value.connected && value.installed == nil && value.installing == nil) ||
                      (value.receipt.result == .released && !value.dirty) else { throw LinkFailure.conflict }
                // Keep the release receipt available until the guardian has read it.
                do {
                    _ = try await cloud.read(link)
                    throw LinkFailure.conflict
                } catch let error as CKError where [.zoneNotFound, .unknownItem, .userDeletedZone, .permissionFailure].contains(error.code) {}
            }
            try await cloud.revoke(link)
            try cloud.requireCurrent()
            guard family.current(self), state == value else { throw LinkFailure.conflict }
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
            let response = LinkRefreshCompletion { completionHandler($0 ? .newData : .failed) }
            let watchdog = Task { await response.expire() }
            let success = await FamilyLink.shared.refresh()
            watchdog.cancel()
            response.finish(success)
        }
    }
}
