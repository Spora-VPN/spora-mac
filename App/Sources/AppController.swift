import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import NetworkExtension
import SporaKit

/// Owns the app-level actions and UI-flow state that sit above the pure
/// `AppModel` store. Share mode runs **in-process** (ADR D3): shares are the
/// core's (a blob per link, made by `ShareMaker` on the relays the settings
/// name, under the device identity the core's service keeps) and run through
/// `startShare`; connections are persisted (`ConnectionStore`). Connect mode
/// runs in the tunnel appex and is reconciled from `NEVPNStatus`.
@MainActor
final class AppController: ObservableObject {
    private static let tag = "AppController"

    let model: AppModel
    let service: ServiceController
    private let store: ConnectionStore

    /// The create-share flow, shown in the detail region.
    @Published var flow: Flow?
    /// The modal sheet over the window (one at a time).
    @Published var sheet: Sheet?
    /// The open settings pages, shown in the detail region; the last is
    /// shown, and back drops it. Empty: closed.
    @Published var settingsPages: [SettingsPage] = []

    /// The share the create flow is making and starting (`replacing`: a new
    /// link for a saved share), for cancel and for results that arrive after.
    private var creating: (token: UUID, shareId: String?, replacing: Bool)?

    /// The pending start of each share: a stop while `startShare` is still
    /// blocked drops it, and the session it then returns is stopped.
    private var startTokens: [String: UUID] = [:]

    /// When the harness seeds fake state, suppress persistence so debug data
    /// never reaches disk (real data reloads on `reset`).
    var persistenceSuppressed = false

    private let tunnel = TunnelManager()
    private let notifications = NotificationManager()
    /// The use connection whose tunnel is being (dis)connected — for status
    /// attribution back into the model.
    private var connectingUseId: String?
    /// Connects under way, from the click until the start has been sent.
    /// An end macOS reports meanwhile is not their outcome: saving the VPN
    /// configuration can (re)attach the app to the tunnel's session, which
    /// then reports "disconnected" as it stands (after the "add VPN
    /// configurations" prompt it always does), and a switch to another link
    /// sees the previous tunnel end. What the start left is read once it is
    /// sent.
    private var tunnelStarts = 0
    /// Counts the statuses handled: an end, which waits for the provider's
    /// error first, is dropped when a newer status came meanwhile.
    private var tunnelStatusSeq = 0
#if os(iOS)
    /// The VPN configuration is saved, or the guide to iOS's prompt for it
    /// has been shown in this run.
    private var vpnConfigurationKnown = false
#endif

    enum Flow: Equatable {
        case createShare(CreateStage)   // busy 3a → handoff 2c
    }

    enum CreateStage: Equatable {
        case making
        /// No link could be made (no relays, Spora unreachable, …).
        case failed(SporaError)
        case ready(ShareDraft)
    }

    /// A freshly made share awaiting copy (+ naming, when new) (design 2c).
    struct ShareDraft: Equatable {
        var id: String
        var url: String
        /// A new share (offer to name it), not a new link for a saved one.
        var isNew: Bool
    }

    enum Sheet: Identifiable, Equatable {
        case saveConnection(prefillURL: String?)   // sheet 1g
        case relayEditor(index: Int?)               // nil: add a relay
        case removeRelay(index: Int)
        case feedback
        case telemetryRequired
        /// The direct build's first connect: allow the system extension.
        case approveExtension
        /// What Spora collects, before the first share or connect.
        case privacyNotice
#if os(macOS)
        /// The direct build, opened from outside Applications: move it first.
        case moveToApplications(AppLocation)
#else
        /// iPhone, before the first connect: what iOS is about to ask.
        case vpnPermission(useId: String)
#endif

        var id: String {
            switch self {
            case .saveConnection: return "save"
            case .relayEditor(let i): return "relay-\(i ?? -1)"
            case .removeRelay(let i): return "remove-\(i)"
            case .feedback: return "feedback"
            case .telemetryRequired: return "telemetry-required"
            case .approveExtension: return "approve-extension"
            case .privacyNotice: return "privacy-notice"
#if os(macOS)
            case .moveToApplications: return "move-to-applications"
#else
            case .vpnPermission: return "vpn-permission"
#endif
            }
        }
    }

    init(model: AppModel, service: ServiceController, store: ConnectionStore = ConnectionStore()) {
        self.model = model
        self.service = service
        self.store = store
        loadPersisted()
        notifications.configure(controller: self)
        tunnel.onStatus = { [weak self] status in self?.handleTunnelStatus(status) }
#if SPORA_DIRECT
        tunnel.onAwaitingApproval = { [weak self] waiting in self?.awaitingApproval(waiting) }
#endif
        // Reconcile an already-running tunnel (app relaunched while connected).
        Task { [weak self] in
#if SPORA_DIRECT
            // Right after an update: the new extension, then the tunnel
            await self?.tunnel.replaceOutdatedExtension()
#endif
            guard let self,
                  let (status, url) = await self.tunnel.syncExisting(),
                  let use = self.model.uses.first(where: { $0.url == url }) else { return }
            self.connectingUseId = use.id
            self.handleTunnelStatus(status)
        }
    }

    // MARK: - Persistence

    /// Reload persisted connections into the store (also the harness `reset`,
    /// Android parity: reset drops in-memory/seeded state back to real data).
    func loadPersisted() {
        persistenceSuppressed = false
        let loaded = store.load()
        model.reset()
        model.setConnections(shares: loaded.shares, uses: loaded.uses)
        for s in loaded.shares {
            if let url = s.url { model.registerShareURL(s.id, url) }
        }
        model.selectedId = loaded.shares.first?.id ?? loaded.uses.first?.id
    }

    private func persist(writeBlobs: Bool = false) {
        guard !persistenceSuppressed else { return }
        store.save(shares: model.shares, uses: model.uses, writeBlobs: writeBlobs)
    }

    // MARK: - Share toggles (real, in-process)

    func toggleShare(_ id: String) {
        switch model.shareState(id) {
        case .active, .pending:
            stopShareSession(id)
            refreshSharingNotification()
        default:
            guard let conn = model.shares.first(where: { $0.id == id }) else { return }
            afterPrivacyNotice { [weak self] in
                self?.startShareSession(conn, onStarted: { [weak self] in self?.refreshSharingNotification() })
            }
        }
    }

    func stopAllShares() {
        for id in Array(model.activeShares.keys) + Array(model.startingShares) {
            stopShareSession(id)
        }
        refreshSharingNotification()
    }

    private func stopShareSession(_ id: String) {
        startTokens[id] = nil
        if let handle = model.activeShares[id]?.handle {
            Task.detached { try? stopShare(handle: handle) }
        }
        model.shareStopped(id)
    }

#if os(iOS)
    // MARK: - Sharing in the foreground only (iPhone)

    /// iOS suspends the app in the background, and a share's sessions with
    /// it: stop every share that runs or is starting, and name them, for
    /// `resumeShares` when the app is back in front.
    func pauseShares() -> [String] {
        let ids = model.shares.map(\.id).filter {
            model.activeShares[$0] != nil || model.startingShares.contains($0)
        }
        for id in ids { stopShareSession(id) }
        return ids
    }

    /// Start again the shares `pauseShares` stopped (those still saved).
    func resumeShares(_ ids: [String]) {
        for conn in model.shares where ids.contains(conn.id) {
            guard model.activeShares[conn.id] == nil, !model.startingShares.contains(conn.id) else { continue }
            startShareSession(conn)
        }
    }

    /// The names of the shares that run, for the notification that they
    /// were paused.
    var runningShareNames: [String] {
        model.shares.filter { model.activeShares[$0.id] != nil }.map(\.label)
    }

    /// The notification that sharing was paused (`ForegroundSharing`).
    func notifySharingPaused(names: [String]) { notifications.sharingPaused(names: names) }
    /// A share runs: iOS may now ask to allow notifications.
    func askNotificationPermission() { notifications.askPermission() }
    func clearSharingPaused() { notifications.clearSharingPaused() }

    /// The VPN guide's CONTINUE: connect, and let iOS ask.
    func continueVPNPermission(useId: String) {
        vpnConfigurationKnown = true
        sheet = nil
        // iOS answers the "add VPN configurations" prompt in Settings, so the
        // app leaves the screen and may be ended while it is suspended there
        // (for memory; up to core 0.3.7, every time, for a file lock): the
        // connect is then picked up by the app it starts again
        // (`resumeFirstConnect`)
        UserDefaults.standard.set([useId, Date().timeIntervalSince1970] as [Any], forKey: Self.firstConnectKey)
        toggleUse(useId)
    }

    private static let firstConnectKey = "spora.firstConnect.pending"

    /// At launch: the connect that was waiting on iOS's VPN prompt when the
    /// app was ended, if the prompt was allowed and it was minutes ago.
    func resumeFirstConnect() {
        guard let pending = UserDefaults.standard.array(forKey: Self.firstConnectKey),
              let id = pending.first as? String, let at = pending.last as? Double else { return }
        UserDefaults.standard.removeObject(forKey: Self.firstConnectKey)
        guard Date().timeIntervalSince1970 - at < 120, model.uses.contains(where: { $0.id == id }) else { return }
        Task { [weak self] in
            guard let self, await self.tunnel.hasConfiguration(), !self.tunnel.isUp,
                  self.model.useState(id) == .inactive else { return }
            SporaLog.i(Self.tag, "connect resumed after the VPN prompt")
            self.vpnConfigurationKnown = true
            self.toggleUse(id)
        }
    }
#endif

    private func refreshSharingNotification() {
        let names = model.shares.filter { model.activeShares[$0.id] != nil }.map(\.label)
        notifications.updateSharing(names: names)
    }

    /// Start a share's session: the blocking `startShare` runs off the main
    /// thread once the service is up, and reports back here. It never touches
    /// the network itself (Spora's relays get the relay token the service has
    /// cached, and every renewal).
    private func startShareSession(_ conn: ShareConnection,
                                   onStarted: (() -> Void)? = nil,
                                   onFailed: ((SporaError) -> Void)? = nil) {
        let id = conn.id
        let token = UUID()
        startTokens[id] = token
        model.shareStarting(id)
        let blob = conn.share
        Task { [weak self] in
            do {
                guard await ServiceHost.shared.awaitReady() else { throw ShareError.NotInitialized }
                let result = try await offMain {
                    // The connection log is a liability record for the sharer,
                    // so it is always on; one directory per share (the core
                    // binds a database to the share that created it). A
                    // deleted share keeps its log, and every running share
                    // sweeps the others' by retention.
                    try startShare(shareBlob: blob, protector: nil,
                                   connLogDir: SporaPaths.connLogDir(shareId: try shareId(shareBlob: blob)).path,
                                   connLogRetentionDays: nil, connLogSessionsOnly: false,
                                   recordDir: SporaPaths.recordDir.path,
                                   connLogSweepSiblings: true)
                }
                guard let self, self.startTokens[id] == token else {
                    // Stopped (or deleted) while startShare was blocked: the
                    // session it just created must be stopped, not surfaced
                    try? await offMain { try stopShare(handle: result.handle) }
                    return
                }
                self.startTokens[id] = nil
                self.model.shareStarted(id, handle: result.handle, url: result.url)
                onStarted?()
            } catch {
                SporaLog.e(Self.tag, "share failed for \(id)", error)
                guard let self, self.startTokens[id] == token else { return }
                self.startTokens[id] = nil
                let mapped = SporaError.from(error, defaultCase: .shareFailed)
                self.model.shareFailed(id, error: mapped)
                onFailed?(mapped)
            }
        }
    }

    // MARK: - Use toggles (tunnel appex)

    func toggleUse(_ id: String) {
        switch model.useState(id) {
        case .active, .pending:
            tunnel.disconnect() // NEVPNStatus observer drives .disconnected
        default:
            guard let use = model.uses.first(where: { $0.id == id }) else { return }
            guard PrivacyNotice.seen else {
                afterPrivacyNotice { [weak self] in self?.toggleUse(id) }
                return
            }
#if os(iOS)
            // The first connect: iOS will ask to add a VPN configuration,
            // and the app says so first (`VPNPermissionSheet`)
            guard vpnConfigurationKnown else {
                Task { [weak self] in
                    guard let self else { return }
                    if await self.tunnel.hasConfiguration() {
                        self.vpnConfigurationKnown = true
                        self.toggleUse(id)
                    } else {
                        self.sheet = .vpnPermission(useId: id)
                    }
                }
                return
            }
#endif
            connectingUseId = id
            model.connectConnecting(id) // optimistic; the status observer confirms
            tunnelStarts += 1
            Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.tunnel.connect(url: use.url)
                    self.tunnelStarts -= 1
#if os(iOS)
                    UserDefaults.standard.removeObject(forKey: Self.firstConnectKey)
#endif
                    // An end passed over while starting, a tunnel that was up
                    // already (macOS skips the start): the status says which
                    self.handleTunnelStatus(self.tunnel.status)
                } catch {
                    self.tunnelStarts -= 1
#if os(iOS)
                    UserDefaults.standard.removeObject(forKey: Self.firstConnectKey)
#endif
                    SporaLog.w(Self.tag, "tunnel not started", error)
                    self.model.connectFailed(Self.tunnelStartError(error), id: id)
                    self.connectingUseId = nil
                }
            }
        }
    }

    /// Why the tunnel did not start. Most commonly the user declined the
    /// VPN-approval dialog; the direct build's extension adds its own.
    private static func tunnelStartError(_ error: Error) -> SporaError {
#if SPORA_DIRECT
        if let failure = error as? ExtensionActivator.Failure {
            switch failure {
            case .notAllowed: return .extensionNotAllowed
            case .notInApplications: return .notInApplications
            case .failed, .needsReboot: return .vpnUnavailable
            }
        }
#endif
        return .vpnPermissionDenied
    }

#if SPORA_DIRECT
    /// macOS holds the extension until the user allows it: the guide stays up
    /// while it waits, and goes once the request ends either way.
    private func awaitingApproval(_ waiting: Bool) {
        if waiting {
            showApprovalGuide()
        } else if sheet == .approveExtension {
            sheet = nil
        }
    }
#endif

    /// Opens the main window. The controller is no view, so one that lives
    /// as long as the app does (the menu-bar label) lends it its `openWindow`.
    var openMainWindow: (() -> Void)?

    /// The approval guide, a sheet on the window: a connect from the menu
    /// bar may find the window closed, so it is opened first.
    func showApprovalGuide() {
        bringToFront()
        sheet = .approveExtension
    }

    /// The approval guide's OPEN SYSTEM SETTINGS: where macOS lists the
    /// extension (Login Items & Extensions since macOS 15, Privacy &
    /// Security before).
    func openExtensionSettings() {
        let pane = ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0))
            ? "com.apple.LoginItems-Settings.extension"
            : "com.apple.settings.PrivacySecurity.extension"
#if os(macOS)
        if let url = URL(string: "x-apple.systempreferences:\(pane)") {
            NSWorkspace.shared.open(url)
        }
#endif
    }

    /// The approval guide's CANCEL: stop waiting (the connect fails with
    /// `extensionNotAllowed`).
    func cancelExtensionApproval() {
#if SPORA_DIRECT
        tunnel.cancelApproval()
#endif
        if sheet == .approveExtension { sheet = nil }
    }

    /// Reconcile the authoritative NEVPNStatus into the model (ADR D3). A
    /// tunnel coming up is the connection its configuration's link names, so
    /// the model follows the tunnel whatever was reported before it.
    private func handleTunnelStatus(_ status: NEVPNStatus) {
        tunnelStatusSeq += 1
        let seq = tunnelStatusSeq
        switch status {
        case .connecting, .reasserting:
            SporaLog.i(Self.tag, "tunnel \(status.logName)")
            if let id = attributeTunnel() { model.connectConnecting(id) }
        case .connected:
            SporaLog.i(Self.tag, "tunnel connected")
            let id = attributeTunnel()
            let wasConnected = model.useConnected && model.useActiveId == id
            if let id, model.useActiveId != id { model.connectConnecting(id) }
            model.connectConnected()
            if !wasConnected, let id, let name = model.label(id) { notifications.connected(name: name) }
        case .disconnecting:
            SporaLog.i(Self.tag, "tunnel disconnecting")
        case .disconnected, .invalid:
            guard tunnelStarts == 0 else {
                SporaLog.i(Self.tag, "tunnel \(status.logName) while a connect starts: not its outcome")
                return
            }
            SporaLog.i(Self.tag, "tunnel \(status.logName)")
            // The run's record is finished: have it where uploads find it
            TunnelDiagnostics.fetchAfterDisconnect()
            Task { [weak self] in
                guard let self else { return }
                let key = await self.tunnel.lastErrorKey()
                // A connect began, or the tunnel came up, while the error
                // was fetched: this end is not the latest word
                guard seq == self.tunnelStatusSeq, self.tunnelStarts == 0, !self.tunnel.isUp else {
                    SporaLog.i(Self.tag, "tunnel end superseded")
                    return
                }
                if let key {
                    let attributedId = self.connectingUseId
                    self.model.connectFailed(SporaError(messageKey: key), id: attributedId)
                    if let id = attributedId, let name = self.model.label(id) {
                        self.notifications.connectionLost(useId: id, name: name)
                    }
                } else if self.model.useConnected || self.model.useConnecting || self.model.useActiveId != nil {
                    self.model.connectDisconnected()
                }
                self.connectingUseId = nil
            }
        @unknown default:
            break
        }
    }

    /// Which saved connection the tunnel is: the one whose link the VPN
    /// configuration carries (as at launch), else the one being connected.
    /// Kept as `connectingUseId`, to which the tunnel's end is attributed.
    private func attributeTunnel() -> String? {
        if let url = tunnel.configuredURL, let use = model.uses.first(where: { $0.url == url }) {
            connectingUseId = use.id
        }
        return connectingUseId
    }

    // MARK: - Making shares

    /// Create a new share: make it on the relays the settings name, persist
    /// it, and start it — the busy moment (3a) resolves into the link handoff
    /// (2c) with its URL, into the share's error state, or (no link could be
    /// made) into the reason, with the way to fix it.
    func beginCreateShare() {
        settingsPages = []
        afterPrivacyNotice { [weak self] in self?.make(replacing: nil) }
    }

    /// The share was made under a device identity this Mac no longer has:
    /// give it a new share (a new link, to send again) on the relays the
    /// settings name now. Name and place in the list stay.
    func makeNewLink(_ id: String) {
        guard model.shares.contains(where: { $0.id == id }) else { return }
        settingsPages = []
        model.selectedId = id
        afterPrivacyNotice { [weak self] in self?.make(replacing: id) }
    }

    /// The create flow is giving a saved share a new link (not a new share).
    var isRemaking: Bool { creating?.replacing == true }

    /// Try again after no link could be made.
    func retryCreateShare() {
        make(replacing: creating?.replacing == true ? creating?.shareId : nil)
    }

    private func make(replacing replaceId: String?) {
        let token = UUID()
        creating = (token, replaceId, replaceId != nil)
        flow = .createShare(.making)
        let settings = service.relaySettings
        Task { [weak self] in
            let made = await ShareMaker.make(settings: settings)
            guard let self, self.creating?.token == token else { return }
            switch made {
            case .failure(let error):
                self.flow = .createShare(.failed(error))
            case .success(let blob):
                self.made(blob, replacing: replaceId, token: token)
            }
        }
    }

    private func made(_ blob: Data, replacing replaceId: String?, token: UUID) {
        guard let url = try? shareUrl(shareBlob: blob) else {
            flow = .createShare(.failed(.shareFailed))
            return
        }
        let id: String
        if let replaceId {
            id = replaceId
            model.replaceShare(id, share: blob, url: url)
        } else {
            id = "share-\(UUID().uuidString.lowercased())"
            let n = model.shares.count + 1
            let conn = ShareConnection(id: id, label: Lf("share_default_label", n), share: blob, createdAt: Date())
            model.setConnections(shares: model.shares + [conn], uses: model.uses)
            model.registerShareURL(id, url)
        }
        model.selectedId = id
        creating = (token, id, replaceId != nil)
        persist(writeBlobs: true) // the share holds its secret: saved before it runs
        guard let conn = model.shares.first(where: { $0.id == id }) else { return }
        startShareSession(conn, onStarted: { [weak self] in
            guard let self, self.creating?.token == token else { return }
            self.flow = .createShare(.ready(ShareDraft(id: id, url: url, isNew: replaceId == nil)))
            self.refreshSharingNotification()
        }, onFailed: { [weak self] _ in
            guard let self, self.creating?.token == token else { return }
            self.creating = nil
            self.flow = nil // dismiss busy → detail shows the share in error
        })
    }

    /// Cancel share creation before the link is ready. A share being made is
    /// dropped; a new one being started is removed (it was never sent); a
    /// saved share given a new link keeps it, stopped.
    func cancelCreateShare() {
        if let creating, let id = creating.shareId, model.shares.contains(where: { $0.id == id }) {
            stopShareSession(id)
            if !creating.replacing { model.removeShare(id) }
            persist()
        }
        creating = nil
        flow = nil
    }

    func rename(shareId: String, to label: String) {
        model.rename(shareId: shareId, to: label)
        persist()
    }

    func dismissFlow() { creating = nil; flow = nil }

    // MARK: - Use connections

    func beginConnect() {
        settingsPages = []
        afterPrivacyNotice { [weak self] in self?.sheet = .saveConnection(prefillURL: nil) }
    }

    /// Save (and connect) a use connection from the sheet.
    func saveConnection(url rawURL: String, label rawLabel: String) {
        let url = Self.normalizeURL(rawURL)
        let id = "use-\(Int(Fmt.seed(url)))"
        let label = rawLabel.trimmingCharacters(in: .whitespaces)
        let name = label.isEmpty ? L("use_default_label") : label
        let conn = UseConnection(id: id, label: name, url: url, createdAt: Date())
        if !model.uses.contains(where: { $0.id == id }) {
            model.setConnections(shares: model.shares, uses: model.uses + [conn])
        }
        model.selectedId = id
        sheet = nil
        persist()
        toggleUse(id)
    }

    private var lastDeepLink: (url: String, at: Date)?

    /// Handle an incoming share link (universal link `https://spora.to/s/…` or
    /// the `spora://s/…` custom scheme). Android dispatch parity: known+active →
    /// no-op; known → switch/connect; unknown → prefilled save sheet. Repeated
    /// open-URL events for the same link are deduped.
    /// A link opened a connection the app has saved: the iPhone app shows
    /// its screen (the Mac's window follows `selectedId`).
    var onOpenConnection: ((String) -> Void)?

    func handleDeepLink(_ url: URL) {
        guard let shareURL = Self.canonicalShareURL(from: url), Self.isValidShareURL(shareURL) else { return }
        if let last = lastDeepLink, last.url == shareURL, Date().timeIntervalSince(last.at) < 3 { return }
        lastDeepLink = (shareURL, Date())
        // The link opens on its connection, not behind the settings
        settingsPages = []
        afterPrivacyNotice { [weak self] in self?.openShareLink(shareURL) }
    }

    /// A share link, once the privacy notice has been seen: connect the
    /// saved connection it is, or offer to save it.
    private func openShareLink(_ shareURL: String) {
        if let existing = model.uses.first(where: { $0.url == shareURL }) {
            model.selectedId = existing.id
            onOpenConnection?(existing.id)
            if model.useActiveId == existing.id, model.useConnected || model.useConnecting {
                return // already connected/connecting to this exact link
            }
            if let active = model.useActiveId, active != existing.id { tunnel.disconnect() }
            toggleUse(existing.id)
        } else {
            sheet = .saveConnection(prefillURL: shareURL)
        }
    }

    /// Normalize a share link to its canonical `https://spora.to/s/<token>` form
    /// (preserving the `?r=` relay hints). Returns nil for anything else.
    static func canonicalShareURL(from url: URL) -> String? {
        switch url.scheme {
        case "https":
            return (url.host == "spora.to" && url.path.hasPrefix("/s/")) ? url.absoluteString : nil
        case "spora":
            guard url.host == "s" else { return nil }
            var c = URLComponents()
            c.scheme = "https"; c.host = "spora.to"; c.path = "/s" + url.path
            c.percentEncodedQuery = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery
            return c.url?.absoluteString
        default:
            return nil
        }
    }

    /// Connect to a URL directly (deep links + debug harness): ensure a use
    /// connection exists for it, select it, and start the tunnel.
    func connectToURL(_ rawURL: String, label: String = "Test") {
        let url = Self.normalizeURL(rawURL)
        let id = "use-\(Int(Fmt.seed(url)))"
        if !model.uses.contains(where: { $0.id == id }) {
            let conn = UseConnection(id: id, label: label, url: url, createdAt: Date())
            model.setConnections(shares: model.shares, uses: model.uses + [conn])
        }
        model.selectedId = id
        toggleUse(id)
    }

    /// URL validation (Android `isValidShareUrl`): https · spora.to · /s/ prefix.
    static func isValidShareURL(_ raw: String) -> Bool {
        guard let comps = URLComponents(string: normalizeURL(raw)) else { return false }
        return comps.scheme == "https"
            && comps.host == "spora.to"
            && comps.path.hasPrefix("/s/")
            && comps.path.count > "/s/".count
    }

    static func normalizeURL(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespaces)
        if t.lowercased().hasPrefix("http://") || t.lowercased().hasPrefix("https://") { return t }
        return "https://\(t)"
    }

    // MARK: - Activity strip

    #if DEBUG
    /// Made-up traffic for the debug harness's injected states (bytes in a
    /// Unix second of a connection id), which have no run behind them;
    /// mapped by the core like real traffic. Nil: real traffic.
    var demoTraffic: ((String, Int64) -> UInt64)?
    #endif

    /// The activity strip of a live share or connection: its last `bars`
    /// bars, oldest first (spora-core's `traffic_activity`). A share is read
    /// here, where it runs; a connection is asked of the tunnel provider.
    /// Nil when there is no run to read.
    func activity(_ selection: Selection, bars: Int) async -> [UInt8]? {
        #if DEBUG
        if let demo = demoTraffic {
            let now = Int64(Date().timeIntervalSince1970)
            let seconds = (1...max(bars, 1)).reversed().map { demo(selection.id, now - Int64($0)) }
            return [UInt8](activityLevels(perSecond: seconds))
        }
        #endif
        switch selection.role {
        case .share:
            guard let handle = model.activeShares[selection.id]?.handle else { return nil }
            return (try? trafficActivity(handle: handle, bars: UInt32(bars))).map { [UInt8]($0) }
        case .use:
            return await tunnel.activity(bars: bars)
        }
    }

    // MARK: - Navigation

    /// Show a connection's detail (closing the settings).
    func select(_ id: String) {
        settingsPages = []
        model.selectedId = id
    }

    /// The settings list (the sidebar's SETTINGS, ⌘,).
    func openSettings() {
        settingsPages = [.list]
    }

    /// The Relays page alone, from an error it fixes: back returns there.
    func openRelaySettings() {
        settingsPages = [.relays]
    }

    func pushSettings(_ page: SettingsPage) { settingsPages.append(page) }
    func popSettings() { _ = settingsPages.popLast() }

    func openFeedback() { sheet = .feedback }

    /// The force notice: the account requires uploads. One owner, so the two
    /// triggers (the flag arriving, a refused switch-off) never stack.
    func showTelemetryRequired() {
        if sheet != .telemetryRequired { sheet = .telemetryRequired }
    }

    /// The account's flag arrived: the notice is owed once, when no other
    /// sheet is up.
    func offerTelemetryNotice() {
        guard !telemetryNoticeOffered, sheet == nil else { return }
        telemetryNoticeOffered = true
        sheet = .telemetryRequired
    }
    private var telemetryNoticeOffered = false

    func dismissTelemetryRequired(contactSupport: Bool) {
        service.acknowledgeNotice()
        sheet = contactSupport ? .feedback : nil
    }

    // MARK: - Opened from outside Applications

    /// Offered once a launch.
    private var moveNoticeOffered = false
    /// QUIT AND SHOW IN FINDER was pressed: no other sheet is offered while
    /// the notice goes.
    private(set) var quitting = false

    /// At launch, before the privacy notice: the direct build, run from
    /// anywhere but Applications (most often the disk image), can never
    /// connect there, so it says so before anything else (`AppLocation`).
    func offerMoveToApplications() {
#if SPORA_DIRECT
        guard !moveNoticeOffered else { return }
        moveNoticeOffered = true
        let location = AppLocation.current
        guard location != .applications else { return }
        SporaLog.w(Self.tag, "running outside /Applications (\(location.logName))")
        if sheet == nil { sheet = .moveToApplications(location) }
#endif
    }

#if os(macOS)
    /// QUIT AND SHOW IN FINDER: the app selected in Finder, which opens the
    /// disk image's window (the arrow to Applications) for a copy on one,
    /// then quit. A translocated copy has nothing to show.
    func quitToMove(_ location: AppLocation) {
        SporaLog.i(Self.tag, "quitting to be moved to /Applications")
        if location != .translocated {
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        }
        quitting = true
        sheet = nil
        terminateOnceSheetsAreGone()
    }

    /// AppKit refuses to quit while a sheet is up on a window: the notice's
    /// goes first, and the app quits once it has (in a few tenths of a second).
    private func terminateOnceSheetsAreGone(tries: Int = 30) {
        guard tries > 0, NSApp.windows.contains(where: { $0.attachedSheet != nil }) else {
            NSApp.terminate(nil)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.terminateOnceSheetsAreGone(tries: tries - 1)
        }
    }
#endif

    /// The app and its window in front (a toggle in the menu bar may find
    /// the window closed). On iPhone the app is in front whenever it acts.
    private func bringToFront() {
#if os(macOS)
        NSApp.activate(ignoringOtherApps: true)
        openMainWindow?()
#endif
    }

    // MARK: - The privacy notice

    /// What the user set out to do when the notice came up: done once they
    /// go past it. The latest wish replaces an earlier one.
    private var afterNotice: (() -> Void)?

    /// Run `action` (a share, a connect, a link) once the user has seen what
    /// Spora collects: now if they have, else after the notice. A toggle in
    /// the menu bar may find the window closed, so it is opened first.
    func afterPrivacyNotice(_ action: @escaping () -> Void) {
        if PrivacyNotice.seen {
            action()
            return
        }
        afterNotice = action
        bringToFront()
        sheet = .privacyNotice
    }

    /// The notice is owed at the first launch too, where nothing waits on
    /// it: offered when no other sheet is up.
    func offerPrivacyNotice() {
        guard !PrivacyNotice.seen, sheet == nil else { return }
        sheet = .privacyNotice
    }

    /// CONTINUE: the notice is seen, and what waited on it goes on.
    func acknowledgePrivacyNotice() {
        PrivacyNotice.markSeen()
        SporaLog.i(Self.tag, "privacy notice seen (version \(PrivacyNotice.version))")
        sheet = nil
        let action = afterNotice
        afterNotice = nil
        action?()
    }

    /// The harness: as on a first run, the notice is owed again.
    func forgetPrivacyNotice() {
        PrivacyNotice.forget()
        afterNotice = nil
        offerPrivacyNotice()
    }

    // MARK: - Actions

    func copy(_ text: String) {
#if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
#else
        UIPasteboard.general.string = text
#endif
    }

    /// The action an error offers: a new link for a share under a lost
    /// identity, otherwise another try.
    func retry(_ selection: Selection) {
        switch (selection.role, model.state(for: selection)) {
        case (.share, .error(.shareLinkLost)): makeNewLink(selection.id)
        case (.share, _): toggleShare(selection.id)
        case (.use, _): toggleUse(selection.id)
        }
    }

    func deleteSelected() {
        guard let sel = model.selection else { return }
        switch sel.role {
        case .share:
            stopShareSession(sel.id)
            model.removeShare(sel.id)
        case .use:
            model.removeUse(sel.id)
        }
        persist() // deletes the removed share's blob from the Keychain
    }

    // MARK: - Helpers

    /// Deterministic spora.to token from an id — used only by the debug harness
    /// to synthesize plausible URLs for seeded shares.
    static func syntheticURL(_ id: String) -> String {
        let alphabet = Array("0123456789abcdefghijkmnpqrstuvwxyz")
        var s = Fmt.seed(id)
        var token = ""
        for _ in 0..<10 {
            token.append(alphabet[Int(s % UInt32(alphabet.count))])
            s = s &* 1664525 &+ 1013904223
        }
        return "https://spora.to/s/\(token)"
    }
}
