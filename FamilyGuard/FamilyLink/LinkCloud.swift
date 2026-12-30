import CloudKit
import UIKit

extension LinkIdentity {
    func zone(outgoing: Bool) -> CKRecordZone.ID {
        let rules = (role == .parent) == outgoing
        return CKRecordZone.ID(zoneName: (rules ? "Rules-" : "Replies-") + pair.uuidString,
                               ownerName: outgoing ? CKCurrentUserDefaultName : peer)
    }

    func root(outgoing: Bool) -> CKRecord.ID {
        CKRecord.ID(recordName: "FamilyLink", zoneID: zone(outgoing: outgoing))
    }
}

@MainActor
struct LinkCloud {
    static let identifier = "iCloud.com.familyguard.FamilyGuard"
    let container: CKContainer
    var mine: CKDatabase { container.privateCloudDatabase }
    var incoming: CKDatabase { container.sharedCloudDatabase }

    private let session: LinkAccountSession
    private let generation: UUID

    init(session: LinkAccountSession) throws {
        // Unsigned simulator builds cannot instantiate an entitled container.
        #if targetEnvironment(simulator)
        throw LinkFailure.unavailable
        #else
        self.session = session
        generation = session.generation
        container = CKContainer(identifier: Self.identifier)
        #endif
    }

    func requireCurrent() throws {
        try session.requireCurrent(generation)
    }

    func account(expected: String? = nil) async throws -> String {
        try await session.account(generation, expected: expected) {
            switch try await container.accountStatus() {
            case .available: break
            case .noAccount, .restricted: throw LinkFailure.account
            default: throw LinkFailure.unavailable
            }
            return try await container.userRecordID().recordName
        }
    }

    private func verify(_ link: LinkIdentity) async throws {
        _ = try await account(expected: link.account)
    }

    func resolve(_ email: String) async throws -> String {
        try requireCurrent()
        let participant = try await container.shareParticipant(forEmailAddress: email.trimmingCharacters(in: .whitespacesAndNewlines))
        try requireCurrent()
        guard let id = participant.userIdentity.userRecordID else { throw LinkFailure.invitation }
        return id.recordName
    }

    // One custom zone per direction. Never grant write access to the other account.
    func offer(_ link: LinkIdentity) async throws -> URL {
        let zone = link.zone(outgoing: true)
        let participant = try await container.shareParticipant(forUserRecordID: CKRecord.ID(recordName: link.peer))
        try await verify(link)
        participant.permission = .readOnly
        _ = try await mine.save(CKRecordZone(zoneID: zone))
        // Recover a reply invitation if the connection dropped after iCloud
        // committed it but before the URL was saved on this phone.
        do {
            let existing = try await mine.record(for: link.root(outgoing: true))
            guard let reference = existing.share,
                  let saved = try await mine.record(for: reference.recordID) as? CKShare,
                  saved.publicPermission == .none,
                  saved.participants.count == 2,
                  saved.participants.contains(where: {
                      $0.userIdentity.userRecordID?.recordName == link.peer && $0.permission == .readOnly
                  }), let url = saved.url, existing["payload"] == nil else { throw LinkFailure.conflict }
            try await verify(link)
            return url
        } catch let error as CKError where error.code == .unknownItem { }
        let root = CKRecord(recordType: "FamilyLink", recordID: link.root(outgoing: true))
        let share = CKShare(rootRecord: root)
        share.publicPermission = .none
        share[CKShare.SystemFieldKey.title] = "FamilyGuard" as CKRecordValue
        share.addParticipant(participant)
        try await verify(link)
        let result = try await mine.modifyRecords(saving: [root, share], deleting: [],
                                                  savePolicy: .ifServerRecordUnchanged, atomically: true)
        for item in result.saveResults.values { _ = try item.get() }
        guard let saved = try result.saveResults[share.recordID]?.get() as? CKShare,
              let url = saved.url else { throw LinkFailure.invitation }
        try await verify(link)
        return url
    }

    func accept(_ code: String, role: UserRole, owner: String, peer: String, pair: UUID?) async throws -> LinkIdentity {
        guard code.utf8.count < 8192,
              let bytes = Data(base64Encoded: code.trimmingCharacters(in: .whitespacesAndNewlines)),
              let url = URL(dataRepresentation: bytes, relativeTo: nil), url.scheme == "https" else {
            throw LinkFailure.invitation
        }
        let account = try await account(expected: owner)
        let metadata = try await container.shareMetadata(for: url)
        guard metadata.containerIdentifier == Self.identifier, peer != account,
              metadata.ownerIdentity.userRecordID?.recordName == peer,
              metadata.participantPermission == .readOnly,
              metadata.share.publicPermission == .none,
              let root = metadata.hierarchicalRootRecordID,
              let id = UUID(uuidString: String(root.zoneID.zoneName.suffix(36))),
              pair == nil || id == pair else { throw LinkFailure.invitation }
        let link = LinkIdentity(pair: id, role: role, account: account, peer: peer)
        guard root.recordName == "FamilyLink", root.zoneID.zoneName == link.zone(outgoing: false).zoneName else {
            throw LinkFailure.invitation
        }
        try await verify(link)
        if metadata.participantStatus != .accepted { _ = try await container.accept(metadata) }
        let record = try await read(link)
        try await verify(link)
        if role == .child && record["payload"] != nil { throw LinkFailure.invitation }
        return link
    }

    func read(_ link: LinkIdentity) async throws -> CKRecord {
        try requireCurrent()
        let record = try await incoming.record(for: link.root(outgoing: false))
        guard record.recordType == "FamilyLink", let reference = record.share,
              let share = try await incoming.record(for: reference.recordID) as? CKShare,
              share.owner.userIdentity.userRecordID?.recordName == link.peer,
              share.currentUserParticipant?.permission == .readOnly, share.publicPermission == .none,
              record.creatorUserRecordID?.recordName == link.peer,
              record.lastModifiedUserRecordID?.recordName == link.peer else { throw LinkFailure.invitation }
        try requireCurrent()
        return record
    }

    func send(_ link: LinkIdentity, payload: Data, check: (Data?) throws -> Bool) async throws {
        try requireCurrent()
        let root = try await mine.record(for: link.root(outgoing: true))
        guard let reference = root.share,
              let share = try await mine.record(for: reference.recordID) as? CKShare,
              share.publicPermission == .none else { throw LinkFailure.invitation }
        let others = share.participants.filter { $0.role != .owner }
        guard others.count == 1, let participant = others.first,
              participant.userIdentity.userRecordID?.recordName == link.peer,
              participant.permission == .readOnly else { throw LinkFailure.invitation }
        try await verify(link)
        guard try check(root["payload"] as? Data) else { return }
        root["payload"] = payload as CKRecordValue
        do { _ = try await mine.save(root) }
        catch let error as CKError where error.code == .serverRecordChanged {
            // Re-read both streams on the bounded retry. The original check
            // will still reject a competing snapshot or a different receipt.
            throw LinkFailure.unavailable
        }
        // On an ambiguous commit leave the local outbox intact for reconciliation.
        try await verify(link)
    }

    func subscribe() async throws {
        try requireCurrent()
        UIApplication.shared.registerForRemoteNotifications()
        let subscription = CKDatabaseSubscription(subscriptionID: "family-link-incoming-v1")
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true
        subscription.notificationInfo = info
        _ = try await incoming.save(subscription)
        try requireCurrent()
    }

    func revoke(_ link: LinkIdentity) async throws {
        try await verify(link)
        do { _ = try await mine.deleteRecordZone(withID: link.zone(outgoing: true)) }
        catch let error as CKError where error.code == .zoneNotFound || error.code == .unknownItem {}
        try await verify(link)
    }
}
