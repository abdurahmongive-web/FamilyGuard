import Foundation

public final class SecurityService {
    public static let shared = SecurityService()
    private init() {}

    // The actual check (including legacy PIN migration) belongs to GuardianAccess.
    public var hasQuickPasscode: Bool {
        (try? GuardianKeychain().read(GuardianCode.quick.rawValue)) != nil
    }
}
