import Foundation
import CryptoKit
import Security

// Only this transient value contains the printable code. It is never Codable.
struct RecoveryCode {
    let text: String
    let verifier: RecoveryVerifier

    private static func context(pair: UUID, id: UUID) -> Data {
        Data("FamilyGuard/recovery/v1/\(pair.uuidString)/\(id.uuidString)".utf8)
    }

    init(pair: UUID) throws {
        var bytes = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess
        else { throw PINFailure.unavailable }
        let parts = bytes.map { String(format: "%02X", $0) }
        let digits = parts.joined()
        text = stride(from: 0, to: 16, by: 2).map { parts[$0] + parts[$0 + 1] }.joined(separator: "-")
        let id = UUID()
        let tag = HMAC<SHA256>.authenticationCode(for: Self.context(pair: pair, id: id),
                                                  using: SymmetricKey(data: Data(digits.utf8)))
        verifier = RecoveryVerifier(pair: pair, id: id, tag: Data(tag))
    }

    static func matches(_ input: String, verifier: RecoveryVerifier) -> Bool {
        guard input.utf8.count <= 80, input.utf8.allSatisfy({ $0 < 128 }) else { return false }
        let digits = input.uppercased().filter { $0 != "-" && !$0.isWhitespace }
        guard digits.count == 32, digits.allSatisfy(\.isHexDigit) else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(verifier.tag,
            authenticating: context(pair: verifier.pair, id: verifier.id),
            using: SymmetricKey(data: Data(digits.utf8)))
    }
}
