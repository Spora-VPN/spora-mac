#if DEBUG
import Foundation
import SporaKit

/// What the debug harness seeds on every platform: sample connections and
/// made-up traffic (the Mac's `DebugController`, the iPhone's).
@MainActor
enum DebugStates {
    // Belarusian sample names (design canvas parity).
    static let shareNames = ["Мамін тэлефон", "Тэлефон Алесі", "Працоўны ноўтбук", "Стары планшэт", "Backup"]
    static let useNames = ["Дом Даны", "Кватэра ў Берліне"]
    // Not a share: toggling a seeded share on calls the real startShare() and
    // fails, which conveniently exercises the error path.
    static let debugShare = Data("debug".utf8)

    /// A number in [0, 1) for `x` (splitmix64), the same every time.
    static func noise(_ x: UInt64) -> Double {
        var z = x &* 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(UInt64(1) << 53)
    }

    /// Bytes a second, roughly as a person browsing, idling or downloading
    /// (the same as Android's debug receiver draws).
    static func demoBytes(kind: String, salt: UInt64, second: Int64) -> UInt64 {
        let r = { (x: Int64) in noise(UInt64(bitPattern: x) &* 1_000_003 &+ salt) }
        let chatter: UInt64 = r(second) < 0.05 ? UInt64(300 + r(second + 7) * 1_500) : 0
        switch kind {
        case "idle": return chatter
        case "download": return r(second) < 0.05 ? 2_000_000 : UInt64(9_000_000 + r(second) * 3_000_000)
        default:
            // A page every 15 s or so: a burst of 1-3 s, then its tail.
            let block = Int64((Double(second) / 15).rounded(.down))
            let start = block * 15 + Int64(r(block * 31) * 8)
            let len = 1 + Int64(r(block * 37) * 3)
            let off = second - start
            if r(block * 41) < 0.25 { return chatter }
            if (0..<len).contains(off) {
                return UInt64((200_000 + r(block * 43) * 2_800_000) * pow(0.45, Double(off)))
            }
            if (len..<(len + 3)).contains(off) { return UInt64(5_000 + r(second) * 25_000) }
            return chatter
        }
    }

    static func seed(_ model: AppModel, shares: Int, uses: Int) {
        var shareConns: [ShareConnection] = []
        for i in 0..<shares {
            let id = "debug-share-\(i + 1)"
            shareConns.append(ShareConnection(
                id: id,
                label: shareNames[i % shareNames.count],
                share: debugShare,
                createdAt: Date().addingTimeInterval(-Double(i + 1) * 30 * 86400)
            ))
        }
        var useConns: [UseConnection] = []
        for i in 0..<uses {
            useConns.append(UseConnection(
                id: "debug-use-\(i + 1)",
                label: useNames[i % useNames.count],
                url: "https://spora.to/s/debug\(i + 1)",
                createdAt: Date().addingTimeInterval(-Double(i + 1) * 20 * 86400)
            ))
        }
        model.setConnections(shares: shareConns, uses: useConns)
        for c in shareConns { model.registerShareURL(c.id, AppController.syntheticURL(c.id)) }
        model.selectedId = shareConns.first?.id ?? useConns.first?.id
    }
}
#endif
