#if DEBUG && targetEnvironment(simulator)
import SwiftUI

struct SimulatorLinkView: View {
    let role: String
    @State private var status = "Waiting"
    @State private var minutes = 30
    @State private var received = false
    private var directory: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    private var command: URL { directory.appendingPathComponent("link-command.json") }
    private var receipt: URL { directory.appendingPathComponent("link-receipt.json") }

    var body: some View {
        NavigationStack {
            Form {
                Text("GitHub Simulator • Test mode")
                Text(role == "parent" ? "Parent" : "Child").font(.title)
                if role == "parent" {
                    Stepper("Daily limit: \(minutes) min", value: $minutes, in: 5...720, step: 5)
                    Button("Send limit") { send() }
                }
                Text(status).accessibilityIdentifier("linkStatus")
            }
            .navigationTitle("FamilyGuard")
        }
        .task {
            if role == "parent" { send() }
            while !Task.isCancelled {
                if role == "child", let data = try? Data(contentsOf: command),
                   let envelope = try? JSONDecoder().decode(LinkEnvelope.self, from: data) {
                    do {
                        var installed: LinkStamp? = nil
                        var reply = LinkReceipt(pair: envelope.stamp.pair)
                        try reply.receive(envelope, installed: &installed, authorized: true) {
                            guard let value = try JSONSerialization.jsonObject(with: envelope.rules) as? [String: Int],
                                  let minutes = value["minutes"], (1...1440).contains(minutes) else { throw LinkFailure.invalidRules }
                            self.minutes = minutes
                        }
                        try JSONEncoder().encode(reply).write(to: receipt, options: .atomic)
                        status = "Received \(minutes) min • installed (simulated)"
                        received = true
                    } catch { status = "Delivery failed" }
                } else if role == "parent", let data = try? Data(contentsOf: receipt),
                          let reply = try? JSONDecoder().decode(LinkReceipt.self, from: data),
                          let sent = try? JSONDecoder().decode(LinkEnvelope.self, from: Data(contentsOf: command)),
                          reply.confirms(sent.stamp) {
                    status = "Child confirmed \(minutes) min"
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private func send() {
        let stamp = LinkStamp(pair: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, revision: 1, change: UUID())
        let envelope = LinkEnvelope(stamp: stamp, rules: (try? JSONSerialization.data(withJSONObject: ["minutes": minutes])) ?? Data(),
                                    disconnect: false, handledRequest: nil)
        do {
            try JSONEncoder().encode(envelope).write(to: command, options: .atomic)
            status = "Sent, waiting for child"
        } catch { status = "Send failed" }
    }
}
#endif
