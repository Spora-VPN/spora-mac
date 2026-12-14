#if DEBUG
import SwiftUI
import SporaKit

/// The debug harness on iPhone: `spora-debug://<cmd>?k=v` puts the app in a
/// state, as the Mac's does (`scripts/dev-ios.sh state …` sends one to the
/// simulator; the vocabulary is Android's `DebugStateReceiver`). Screenshots
/// are the simulator's (`dev-ios.sh shot`).
@MainActor
enum DebugController {
    static func handle(_ url: URL, model: AppModel, controller: AppController, sharing: ForegroundSharing, navigator: Navigator) {
        let cmd = url.host ?? ""
        let q = queryItems(url)
        SporaLog.d("DebugController", "cmd=\(cmd) args=\(q)")
        switch cmd {
        case "reset":
            controller.loadPersisted()
            controller.service.reloadRelays()
            controller.settingsPages = []
            controller.dismissFlow()
            controller.sheet = nil
            controller.demoTraffic = nil
            sharing.resumedAfter = nil
            navigator.path = []
        case "seed":
            controller.persistenceSuppressed = true
            DebugStates.seed(model, shares: Int(q["shares"] ?? "0") ?? 0, uses: Int(q["uses"] ?? "0") ?? 0)
        case "share-starting": if let id = q["id"] { model.shareStarting(id) }
        case "share-started":
            if let id = q["id"] {
                model.shareStarted(id, handle: 9000, url: q["url"] ?? AppController.syntheticURL(id))
            }
        case "share-failed": if let id = q["id"] { model.shareFailed(id, error: SporaError(token: q["err"])) }
        case "share-stopped": if let id = q["id"] { model.shareStopped(id) }
        case "connect-connecting": model.connectConnecting(q["id"])
        case "connect-connected":
            model.connectConnecting(q["id"]); model.connectConnected()
        case "connect-failed": model.connectFailed(SporaError(token: q["err"]), id: q["id"])
        case "connect-disconnected": model.connectDisconnected()
        case "traffic":
            let kind = q["kind"] ?? "browse"
            controller.demoTraffic = kind == "off" ? nil : { id, second in
                DebugStates.demoBytes(kind: kind, salt: UInt64(Fmt.seed(id)), second: second)
            }
        // Real actions
        case "create-share": controller.beginCreateShare()
        case "connect-url": if let u = q["url"] { controller.connectToURL(u) }
        case "toggle":
            if let id = q["id"] {
                if model.shares.contains(where: { $0.id == id }) { controller.toggleShare(id) } else { controller.toggleUse(id) }
            }
        case "background": sharing.scenePhaseChanged(q["on"] == "0" ? .active : .background)
        case "relays":
            let own = (q["own"] ?? "").split(separator: ",").map(String.init)
            controller.service.seedRelays(RelaySettings(
                useSpora: q["spora"] != "0", own: own.map { OwnRelay(endpoint: $0, token: nil) }))
        // Screens
        case "make-failed": controller.flow = .createShare(.failed(SporaError(token: q["err"])))
        case "share-ready":
            // The link hand-off of a seeded share, as after a real make
            if let id = q["id"] ?? model.shares.first?.id {
                model.shareStarted(id, handle: 9000, url: AppController.syntheticURL(id))
                sharing.liveShown = false
                controller.flow = .createShare(.ready(.init(id: id, url: AppController.syntheticURL(id), isNew: true)))
            }
        case "flow-close": controller.dismissFlow()
        case "live": sharing.liveShown = q["on"] != "0"
        case "dim": sharing.setDimmed(q["on"] != "0")
        case "resumed": sharing.debugResumed(after: TimeInterval(q["seconds"] ?? "420") ?? 420)
        // A connection's or a share's page; without an id, back to the list
        case "open":
            if let id = q["id"] {
                navigator.path = [model.shares.contains(where: { $0.id == id }) ? .share(id) : .use(id)]
            } else {
                navigator.path = []
            }
        case "settings":
            switch q["page"] {
            case "relays": controller.settingsPages = [.list, .relays]
            case "telemetry": controller.settingsPages = [.list, .telemetry]
            case "privacy": controller.settingsPages = [.list, .privacy]
            case "close": controller.settingsPages = []
            default: controller.openSettings()
            }
        case "sheet":
            let index = Int(q["index"] ?? "0") ?? 0
            switch q["name"] {
            case "connect": controller.sheet = .saveConnection(prefillURL: q["url"])
            case "vpn": controller.sheet = .vpnPermission(useId: q["id"] ?? "debug-use-1")
            case "relay-add": controller.sheet = .relayEditor(index: nil)
            case "relay-edit": controller.sheet = .relayEditor(index: index)
            case "relay-remove": controller.sheet = .removeRelay(index: index)
            case "telemetry-required": controller.showTelemetryRequired()
            case "feedback": controller.openFeedback()
            default: controller.sheet = nil
            }
        // A real report, written where feedback writes it; the log says
        // what went in
        case "export-report":
            Task { _ = await BugReport.prepare(note: q["note"]) }
        case "privacy-notice":
            switch q["do"] {
            case "forget": controller.forgetPrivacyNotice()
            case "accept": controller.acknowledgePrivacyNotice()
            default: controller.afterPrivacyNotice {}
            }
        default: SporaLog.w("DebugController", "unknown cmd: \(cmd)")
        }
    }

    // MARK: - From the simulator's host

    private static var listening: (() -> Void)?

    /// The simulator asks before it opens a URL in an app, so `dev-ios.sh
    /// state` does not send one: it writes the command to the file the
    /// environment names (`SPORA_DEBUG_CMD`, a path on the host, which a
    /// simulator app can read) and posts a Darwin notification.
    static func listen(model: AppModel, controller: AppController, sharing: ForegroundSharing, navigator: Navigator) {
        guard listening == nil, let path = ProcessInfo.processInfo.environment["SPORA_DEBUG_CMD"] else { return }
        listening = {
            guard let line = try? String(contentsOfFile: path, encoding: .utf8),
                  let url = URL(string: "spora-debug://" + line.trimmingCharacters(in: .whitespacesAndNewlines))
            else { return }
            handle(url, model: model, controller: controller, sharing: sharing, navigator: navigator)
        }
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), nil,
            { _, _, _, _, _ in DispatchQueue.main.async { MainActor.assumeIsolated { DebugController.listening?() } } },
            "to.spora.debug.cmd" as CFString, nil, .deliverImmediately)
    }

    private static func queryItems(_ url: URL) -> [String: String] {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = comps.queryItems else { return [:] }
        var out: [String: String] = [:]
        for it in items { out[it.name] = it.value?.removingPercentEncoding ?? it.value }
        return out
    }
}
#endif
