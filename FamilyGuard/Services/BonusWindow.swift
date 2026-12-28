import Foundation

enum BonusWindow {
    static func activeDeadline(_ end: Date?, now: Date) -> Date? {
        end.flatMap { $0 > now ? $0 : nil }
    }

    // A request is for extra time, including when a previous reward is still active.
    // Reject a grant that would exceed the cap instead of silently reducing it.
    static func extending(_ current: Date?, minutes: Int, now: Date) -> Date? {
        guard (1...1440).contains(minutes) else { return nil }
        let end = max(now, current ?? now).addingTimeInterval(Double(minutes) * 60)
        return end.timeIntervalSince(now) <= 86400 ? end : nil
    }

    // Keep the end fixed, even for short rewards or a late delivery.
    static func monitorStart(for end: Date, now: Date) -> Date {
        min(now, end.addingTimeInterval(-16 * 60))
    }

    // DeviceActivity takes whole seconds. Rounding down could fire the only
    // background callback before the actual deadline.
    static func monitorEnd(for end: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: end.timeIntervalSinceReferenceDate.rounded(.up))
    }
}
