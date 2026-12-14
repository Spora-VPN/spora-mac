import Foundation

/// What the app asks the tunnel provider (`NETunnelProviderSession`'s
/// `sendProviderMessage`, answered in the provider's `handleAppMessage`).
/// Both ends ship together, so the format is theirs alone.
public enum TunnelMessage {
    private static let activityPrefix = "activity "

    /// Asks for the tunnel's activity strip: its last `bars` bars
    /// (spora-core's `traffic_activity`). The answer is one byte a bar,
    /// oldest first; none while no tunnel runs.
    public static func activityRequest(bars: Int) -> Data {
        Data((activityPrefix + String(bars)).utf8)
    }

    /// The bars an activity request asks for; nil for any other message.
    public static func activityBars(_ message: Data) -> UInt32? {
        guard let text = String(data: message, encoding: .utf8), text.hasPrefix(activityPrefix) else {
            return nil
        }
        return UInt32(text.dropFirst(activityPrefix.count))
    }
}
