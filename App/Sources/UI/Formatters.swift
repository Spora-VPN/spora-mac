import Foundation

enum Fmt {
    /// Session duration as HH:MM:SS (mono/tabular in the UI).
    static func elapsed(since start: Date, now: Date = Date()) -> String {
        let total = max(0, Int(now.timeIntervalSince(start)))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    private static let mediumDate: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .long
        f.timeStyle = .none
        return f
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    /// A moment the core reports (Unix milliseconds), date and time.
    static func dateTime(unixMs: UInt64) -> String {
        dateTimeFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(unixMs) / 1000))
    }

    static func date(_ date: Date) -> String {
        guard date != .distantPast else { return "—" }
        return mediumDate.string(from: date)
    }

    /// A stable 32-bit hash of a string (FNV-1a), e.g. for an id derived
    /// from a link.
    static func seed(_ id: String) -> UInt32 {
        var h: UInt32 = 2166136261
        for b in id.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return h
    }
}
