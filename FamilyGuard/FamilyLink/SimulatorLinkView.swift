#if DEBUG && targetEnvironment(simulator)
import SwiftUI
import FamilyControls

struct SimulatorLinkView: View {
    let role: String
    @State private var status = "Waiting"
    @State private var sent: LinkEnvelope?
    @State private var confirmed: LinkReceipt?
    private let names = ["limit", "schedule", "block", "unblock", "bonus", "request", "answer", "recovery"]
    private let pair = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private var directory: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    private var command: URL { directory.appendingPathComponent("link-command.json") }
    private var receipt: URL { directory.appendingPathComponent("link-receipt.json") }
    private var scenario: URL { directory.appendingPathComponent("scenario.json") }

    var body: some View {
        NavigationStack {
            Form {
                Text("GitHub Simulator • Test mode")
                Text(role == "parent" ? "Parent" : "Child").font(.title)
                Text(status).accessibilityIdentifier("linkStatus")
            }
            .navigationTitle("FamilyGuard")
        }
        .task {
            while !Task.isCancelled {
                tick()
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private func tick() {
        do {
            if role == "parent" { try sendOrConfirm() }
            else if let data = try? Data(contentsOf: command) {
                try receive(JSONDecoder().decode(LinkEnvelope.self, from: data))
            }
        } catch { status = "Delivery failed: \(error)" }
    }

    private func sendOrConfirm() throws {
        let decoder = JSONDecoder()
        if let sent, confirmed?.stamp != sent.stamp, let data = try? Data(contentsOf: receipt) {
            let reply = try decoder.decode(LinkReceipt.self, from: data)
            if try reply.accepts(for: pair, sent: sent.stamp, after: confirmed), reply.confirms(sent.stamp) {
                guard reply.recoveryID == sent.recovery?.id else { throw LinkFailure.conflict }
                try data.write(to: directory.appendingPathComponent("confirmed.json"), options: .atomic)
                confirmed = reply
                status = "Child confirmed revision \(sent.stamp.revision)"
            }
        }
        guard let data = try? Data(contentsOf: scenario),
              let step = try? decoder.decode(Int.self, from: data),
              (1...names.count).contains(step), step == (sent?.stamp.revision ?? 0) + 1,
              confirmed?.stamp == sent?.stamp else { return }

        // Exercise the real policy codec without issuing Screen Time writes.
        // The simulator has no authorized selection tokens.
        var policy = try sent.map { try decoder.decode(RemoteRules.self, from: $0.rules) } ?? RemoteRules()
        let empty = FamilyActivitySelection()
        switch step {
        case 1: policy.limits = [AppLimit(name: "Games", minutesPerDay: 90, selection: empty)]
        case 2: policy.schedules = [.bedtimePreset(selection: empty)]
        case 3: policy.block = empty
        case 4: policy.block = nil
        case 5: policy.bonusUntil = Date().addingTimeInterval(3600)
        case 7:
            guard confirmed?.request != nil else { throw LinkFailure.conflict }
            policy.bonusUntil = BonusWindow.extending(policy.bonusUntil, minutes: 30, now: Date())
        default: break
        }
        var queue = LinkOutbox(previous: sent?.stamp)
        try queue.enqueue(pair: pair, rules: JSONEncoder().encode(policy), disconnect: false,
                          request: step == 7 ? confirmed?.request : nil)
        if step == 8 {
            queue.pending?.recovery = try RecoveryCode(pair: pair).verifier
        }
        guard let next = queue.pending, try queue.needsWrite(over: sent) else { throw LinkFailure.conflict }
        try JSONEncoder().encode(next).write(to: command, options: .atomic)
        sent = next
        status = "Sent " + names[step - 1]
    }

    private func receive(_ message: LinkEnvelope) throws {
        let file = directory.appendingPathComponent("child-state.json")
        let hold = directory.appendingPathComponent("hold-install")
        if FileManager.default.fileExists(atPath: hold.path) { return }
        let state: LinkState
        if FileManager.default.fileExists(atPath: file.path) {
            state = try JSONDecoder().decode(LinkState.self, from: Data(contentsOf: file))
        } else {
            state = LinkState(LinkIdentity(pair: pair, role: .child, account: "child", peer: "parent"))
        }
        let step = message.stamp.revision
        guard (1...names.count).contains(step) else { throw LinkFailure.invalidRules }
        if step == 3 && state.installed?.revision == 4 {
            do {
                _ = try state.receiving(message, authorized: true, checkpoint: { _ in fatalError() }) { _ in fatalError() }
                fatalError("Accepted a stale block")
            } catch LinkFailure.conflict {
                try Data().write(to: directory.appendingPathComponent("replay-rejected"), options: .atomic)
                return
            }
        }
        var next = try state.receiving(message, authorized: true, checkpoint: { staged in
            try JSONEncoder().encode(staged).write(to: file, options: .atomic)
            if step == 3 {
                try Data().write(to: hold, options: .atomic)
                throw LinkFailure.unavailable
            }
        }) { interrupted in
            guard interrupted == (step == 3) else { throw LinkFailure.conflict }
            let policy = try JSONDecoder().decode(RemoteRules.self, from: message.rules)
            guard policy.limits.first?.minutesPerDay == 90,
                  (step < 2 || policy.schedules.first?.durationMinutes == 540),
                  (policy.block != nil) == (step == 3),
                  (policy.bonusUntil != nil) == (step >= 5) else { throw LinkFailure.invalidRules }
            status = "Simulated " + names[step - 1]
        }
        if step == 6 && next.receipt.request == nil { try next.receipt.askForTime() }
        if state != next { try JSONEncoder().encode(next).write(to: file, options: .atomic) }
        try JSONEncoder().encode(next.receipt).write(to: receipt, options: .atomic)
    }
}
#endif
