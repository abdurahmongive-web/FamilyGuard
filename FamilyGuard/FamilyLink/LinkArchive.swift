import Foundation

struct LinkIdentity: Codable, Equatable {
    let pair: UUID
    let role: UserRole
    let account: String
    let peer: String
}

struct LinkState: Codable, Equatable {
    let identity: LinkIdentity
    var profileID: UUID?
    var invitation: URL?
    var connected = false
    var outbox = LinkOutbox()
    var lastSent: LinkEnvelope?
    var receipt: LinkReceipt
    var reportedAt: Date?
    var dirty = false
    var installed: LinkStamp?
    var lastReceived: LinkEnvelope?

    init(_ link: LinkIdentity, profileID: UUID? = nil) {
        self.profileID = profileID
        identity = link
        receipt = LinkReceipt(pair: link.pair)
    }

    var code: String { invitation?.dataRepresentation.base64EncodedString() ?? "" }
    var latest: LinkEnvelope? { outbox.pending ?? lastSent }

    // Capture the recipient and the displayed request before leaving the editor.
    mutating func queue(_ payload: Data, from displayed: LinkState, disconnect: Bool, answer: Bool) throws {
        guard identity.role == .parent, connected, identity == displayed.identity,
              profileID != nil, profileID == displayed.profileID,
              latest?.stamp == displayed.latest?.stamp, latest?.disconnect != true,
              !answer || (receipt.request != nil && receipt.request == displayed.receipt.request &&
                          receipt.request != lastSent?.handledRequest) else { throw LinkFailure.conflict }
        try outbox.enqueue(pair: identity.pair, rules: payload, disconnect: disconnect,
                           request: answer ? receipt.request : lastSent?.handledRequest)
    }
}

// Only this local archive contains profile IDs. CloudKit records keep their
// original pair IDs, including when a legacy connection is assigned a name.
struct LinkArchive: Codable {
    private(set) var entries: [LinkState] = []
    private let version: Int
    private enum CodingKeys: String, CodingKey { case version, entries }

    init() { version = 2 }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        version = 2
        if fields.contains(.version) || fields.contains(.entries) {
            guard try fields.decode(Int.self, forKey: .version) == version else { throw LinkFailure.storage }
            entries = try fields.decode([LinkState].self, forKey: .entries)
        } else {
            var legacy = try LinkState(from: decoder)
            legacy.profileID = nil
            entries = [legacy]
        }
        try validate()
    }

    func entry(for profileID: UUID?) -> LinkState? {
        entries.first { $0.profileID == profileID }
    }

    private func validate() throws {
        guard let first = entries.first?.identity else { return }
        var pairs = Set<UUID>()
        var profiles = Set<UUID?>()
        var peers = Set<String>()
        for value in entries {
            let id = value.identity
            let stamps = [value.installed, value.receipt.stamp, value.lastReceived?.stamp,
                          value.outbox.previous, value.outbox.pending?.stamp, value.lastSent?.stamp]
            guard id.account == first.account, id.role == first.role, id.account != id.peer,
                  !id.account.isEmpty, !id.peer.isEmpty,
                  id.role == .parent || (entries.count == 1 && value.profileID == nil),
                  pairs.insert(id.pair).inserted, profiles.insert(value.profileID).inserted,
                  peers.insert(id.peer).inserted, value.receipt.pair == id.pair,
                  value.outbox.previous == value.lastSent?.stamp,
                  stamps.compactMap({ $0 }).allSatisfy({ $0.pair == id.pair })
            else { throw LinkFailure.conflict }
        }
    }

    // Merge with the latest archive after each await. A stale worker can
    // neither revive a deleted connection nor overwrite another child's data.
    func replacing(_ old: LinkState?, with next: LinkState?) throws -> Self {
        var result = self
        if let old {
            guard let index = entries.firstIndex(of: old) else { throw LinkFailure.conflict }
            if let next {
                guard old.identity == next.identity, old.profileID == next.profileID else { throw LinkFailure.conflict }
                result.entries[index] = next
            } else {
                result.entries.remove(at: index)
            }
        } else {
            guard let next, next.identity.role == .child || next.profileID != nil else { throw LinkFailure.conflict }
            result.entries.append(next)
        }
        try result.validate()
        return result
    }

    func assigning(pair: UUID, to profile: UUID, profiles: Set<UUID>) throws -> Self {
        guard profiles.contains(profile), let index = entries.firstIndex(where: { $0.identity.pair == pair }),
              entries[index].identity.role == .parent,
              entries[index].profileID.map({ !profiles.contains($0) }) ?? true else { throw LinkFailure.conflict }
        var result = self
        result.entries[index].profileID = profile
        try result.validate()
        return result
    }
}
