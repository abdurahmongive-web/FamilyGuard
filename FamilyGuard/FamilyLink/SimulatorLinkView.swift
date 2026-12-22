#if DEBUG && targetEnvironment(simulator)
import SwiftUI

struct SimulatorLinkView: View {
    let role: String
    @State private var status = "Waiting"
    @State private var installed: LinkStamp?
    @State private var receiptState: LinkReceipt?
    @State private var revision = 0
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
        if role == "parent" {
            if let data = try? Data(contentsOf: scenario),
               let step = try? JSONDecoder().decode(Int.self, from: data), step != revision,
               (1...6).contains(step) {
                let stamp = LinkStamp(pair: pair, revision: step, change: UUID())
                let names = ["limit", "schedule", "block", "unblock", "bonus", "request"]
                let payload = try? JSONEncoder().encode(["action": names[step - 1]])
                let message = LinkEnvelope(stamp: stamp, rules: payload ?? Data(), disconnect: false, handledRequest: nil)
                if let data = try? JSONEncoder().encode(message), (try? data.write(to: command, options: .atomic)) != nil {
                    revision = step
                    status = "Sent " + names[step - 1]
                }
            }
            if let data = try? Data(contentsOf: receipt),
               let reply = try? JSONDecoder().decode(LinkReceipt.self, from: data),
               let sentData = try? Data(contentsOf: command),
               let sent = try? JSONDecoder().decode(LinkEnvelope.self, from: sentData),
               reply.confirms(sent.stamp) { status = "Child confirmed revision \(sent.stamp.revision)" }
        } else if let data = try? Data(contentsOf: command),
                  let message = try? JSONDecoder().decode(LinkEnvelope.self, from: data) {
            do {
                var reply = receiptState ?? LinkReceipt(pair: pair)
                var applied = installed
                try reply.receive(message, installed: &applied, authorized: true) {
                    let rule = try JSONDecoder().decode([String: String].self, from: message.rules)
                    guard let action = rule["action"], ["limit", "schedule", "block", "unblock", "bonus", "request"].contains(action)
                    else { throw LinkFailure.invalidRules }
                    status = "Simulated " + action
                }
                if message.stamp.revision == 6 { reply.request = pair }
                installed = applied
                receiptState = reply
                try JSONEncoder().encode(reply).write(to: receipt, options: .atomic)
            } catch { status = "Delivery failed" }
        }
    }
}
#endif
