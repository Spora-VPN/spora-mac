import NetworkExtension
import SporaKit
import SystemConfiguration
import Darwin

// From <netinet/in.h> — not always surfaced in the Darwin overlay.
private let IP_BOUND_IF_OPT: Int32 = 25
private let IPV6_BOUND_IF_OPT: Int32 = 125

/// The extension's log lines: the unified log (subsystem `to.spora`,
/// category `PacketTunnel`) and the core's diagnostic log file in the app
/// group container, which the app's bug reports and uploads include.
func tlog(_ msg: String) {
    SporaLog.i("PacketTunnel", msg)
}

/// Tells the core which network is under this process's tunnel, for its
/// connection record. One per process; never stopped.
private let networkReporter = NetworkReporter()

/// The packet-tunnel provider (connect/use side). Stays a thin, sandboxed shim:
/// it configures the tunnel, locates the utun fd, `dup()`s it, and hands the dup
/// to Rust's `connect_utun()`, which owns it and pumps packets (4-byte AF
/// framing) in the core's tokio runtime. All tunnel logic lives in Rust.
///
/// macOS does NOT auto-bypass provider-originated sockets, so `connect_utun` is
/// given a protector that binds each relay/direct socket to the physical
/// interface (`IP_BOUND_IF`) — otherwise the relay dial loops back into the
/// tunnel it is establishing (ADR D2, corrected during bring-up).
final class PacketTunnelProvider: NEPacketTunnelProvider {
    /// The running tunnel's handle and the start it belongs to, under `lock`:
    /// `connect_utun` returns on a dispatch thread while NE calls stop, sleep,
    /// wake and app messages on its own.
    private let lock = NSLock()
    private var handle: Int32?
    /// The start whose tunnel this provider serves, from `startTunnel` until
    /// `stopTunnel`. `connect_utun` blocks through the whole relay dial
    /// (several seconds when a relay address answers nothing), so a stop can
    /// come while it is still dialing. The stop cancels the dial (the
    /// attempt's `canceller`); a dial that came back with a tunnel all the
    /// same (the cancel came as it finished) finds this no longer its start
    /// and ends the tunnel it made. Nothing else would: kept, it runs for as
    /// long as the process does and holds the share, which serves one session
    /// at a time, against every later connect, the two pushing each other off
    /// every few seconds.
    private var current: StartAttempt?
    private var mtuCallback: TunnelMtuCallback?
    private var eventCallback: TunnelEventCallback?
    private var protector: TunnelProtector?

    private let tunnelAddress = "10.11.0.2"
    private var currentMTU = 1280            // starts conservative; raised by PMTUD
    private var relayHosts: [String] = []    // excluded-route hosts, kept for re-apply
    /// The process's memory in the log, start to stop: an iOS packet tunnel
    /// is ended past about 50 MB.
    private let memory = MemoryWatch(tag: "PacketTunnel")

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        SporaKit.initLogging()
        networkReporter.start()
        tlog("startTunnel")
        memory.start()

        guard let url = resolveURL(options: options), !url.isEmpty else {
            completionHandler(TunnelError.missingURL); return
        }
        let attempt = StartAttempt()
        locked { current = attempt }

        // Capture the physical interface NOW — before the tunnel becomes the
        // primary interface — so the protector can bind relay sockets to it.
        let physIfIndex = Self.primaryInterfaceIndex()
        tlog("physical interface index: \(physIfIndex.map(String.init(describing:)) ?? "nil")")
        relayHosts = Self.relayHosts(from: url)

        setTunnelNetworkSettings(makeSettings()) { [weak self] error in
            guard let self else { return }
            if let error {
                tlog("setTunnelNetworkSettings failed: \(error)")
                completionHandler(error); return
            }
            guard let fd = self.tunnelFileDescriptor() else {
                tlog("could not locate utun fd")
                completionHandler(TunnelError.noUtunFD); return
            }
            guard self.isCurrent(attempt) else {
                tlog("stopped before the dial began")
                completionHandler(TunnelError.stopped); return
            }
            let dupFd = dup(fd)
            guard dupFd >= 0 else { completionHandler(TunnelError.dupFailed); return }

            let mtuCb = TunnelMtuCallback(provider: self, attempt: attempt)
            let eventCb = TunnelEventCallback(provider: self, attempt: attempt)
            let protector = physIfIndex.map { TunnelProtector(ifIndex: $0) }
            self.mtuCallback = mtuCb
            self.eventCallback = eventCb
            self.protector = protector

            // connect_utun blocks through relay negotiation, then returns a
            // handle and pumps packets in the background — run it off the NE
            // callback thread.
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let h = try connectUtun(url: url, tunFd: dupFd, protector: protector,
                                            mtuCallback: mtuCb, eventCallback: eventCb,
                                            recordDir: SporaPaths.recordDir.path,
                                            canceller: attempt.canceller)
                    let mine = self.locked { () -> Bool in
                        guard self.current === attempt else { return false }
                        self.handle = h
                        return true
                    }
                    guard mine else {
                        // Stopped while dialing: no session will ever stop
                        // this tunnel, so end it now (it owns dupFd).
                        tlog("connected, handle=\(h), after the tunnel was stopped: disconnecting")
                        try? disconnect(handle: h)
                        completionHandler(TunnelError.stopped)
                        return
                    }
                    try? setKeepalive(handle: h, intervalSecs: 20) // screen-on default
                    tlog("connected, handle=\(h)")
                    completionHandler(nil)
                } catch ConnectError.Cancelled {
                    // Stopped while dialing. On every error, this one too,
                    // the core has left dupFd to us.
                    Darwin.close(dupFd)
                    tlog("dial cancelled: the tunnel was stopped")
                    completionHandler(TunnelError.stopped)
                } catch {
                    Darwin.close(dupFd)
                    tlog("connect_utun failed: \(error)")
                    completionHandler(self.mapError(error))
                }
            }
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        tlog("stopTunnel reason=\(reason.rawValue)")
        // A dial still in progress stops where it is; one that comes back
        // with a tunnel all the same is told by `current` and ends it.
        let (h, attempt) = locked { () -> (Int32?, StartAttempt?) in
            let taken = (handle, current)
            handle = nil
            current = nil
            return taken
        }
        attempt?.canceller.cancel()
        if let h { try? disconnect(handle: h) }
        mtuCallback = nil
        eventCallback = nil
        memory.stop()
        completionHandler()
    }

    /// The app's questions (`TunnelMessage`): the activity strip's bars,
    /// read from the core (cheap: no I/O).
    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        guard let h = locked({ handle }), let bars = TunnelMessage.activityBars(messageData) else {
            completionHandler?(nil); return
        }
        completionHandler?(try? trafficActivity(handle: h, bars: bars))
    }

    // Keepalive follows machine sleep/wake (mirrors Android screen on/off).
    override func sleep(completionHandler: @escaping () -> Void) {
        if let h = locked({ handle }) { try? setKeepalive(handle: h, intervalSecs: 0) }
        completionHandler()
    }

    override func wake() {
        if let h = locked({ handle }) { try? setKeepalive(handle: h, intervalSecs: 20) }
    }

    /// Whether `attempt` is still the start this provider serves: the core's
    /// callbacks for a stopped start's dial do nothing.
    func isCurrent(_ attempt: StartAttempt) -> Bool {
        locked { current === attempt }
    }

    // MARK: - Helpers

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private func resolveURL(options: [String: NSObject]?) -> String? {
        if let u = options?["url"] as? String { return u }
        if let proto = protocolConfiguration as? NETunnelProviderProtocol,
           let u = proto.providerConfiguration?["url"] as? String { return u }
        return nil
    }

    private func makeSettings() -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "10.11.0.1")
        let ipv4 = NEIPv4Settings(addresses: [tunnelAddress], subnetMasks: ["255.255.255.0"])
        ipv4.includedRoutes = [NEIPv4Route.default()]
        // Belt-and-suspenders alongside the socket protector: keep the relay's
        // own address off the tunnel so the transport can't loop back on itself.
        ipv4.excludedRoutes = relayHosts.map {
            NEIPv4Route(destinationAddress: $0, subnetMask: "255.255.255.255")
        }
        settings.ipv4Settings = ipv4
        // The tunnel's synthetic resolver: the sharer's core answers it from
        // the sharer's own resolvers (a convention both ends are built to)
        settings.dnsSettings = NEDNSSettings(servers: [dnsForwarderAddress()])
        settings.mtu = NSNumber(value: currentMTU)
        return settings
    }

    /// Re-apply the tunnel settings with a PMTUD-discovered MTU (raised from the
    /// conservative 1280 for better throughput). The utun fd persists across a
    /// settings re-apply, so Rust's pump keeps running.
    func applyMTU(_ mtu: Int32) {
        let value = Int(mtu)
        guard value >= 576, value != currentMTU else { return }
        currentMTU = value
        tlog("applying discovered MTU \(value)")
        DispatchQueue.main.async {
            self.setTunnelNetworkSettings(self.makeSettings()) { error in
                if let error { tlog("MTU re-apply failed: \(error)") }
            }
        }
    }

    /// Relay IPv4 addresses to keep off the tunnel: the built-in default plus
    /// the share URL's IPv4 relays (`?r=` values, `host:port` after an
    /// optional protocol tag such as `nz/`; names and IPv6 literals skipped).
    static func relayHosts(from url: String) -> [String] {
        var hosts = Set(["167.71.66.250"]) // spora-core default relay
        if let comps = URLComponents(string: url) {
            for item in comps.queryItems ?? [] where item.name == "r" {
                guard var value = item.value else { continue }
                if let slash = value.firstIndex(of: "/") { value = String(value[value.index(after: slash)...]) }
                guard let colon = value.lastIndex(of: ":") else { continue }
                let host = String(value[..<colon])
                var buf = in_addr()
                if inet_pton(AF_INET, host, &buf) == 1 { hosts.insert(host) }
            }
        }
        return Array(hosts)
    }

    /// The kernel index of the primary physical interface (e.g. en0), read from
    /// SystemConfiguration before the tunnel takes over routing.
    private static func primaryInterfaceIndex() -> UInt32? {
#if os(iOS)
        // iOS has no SCDynamicStore, and needs no binding: it keeps a
        // provider's own sockets off the tunnel, and they follow the device
        // from Wi-Fi to cellular by themselves
        return nil
#else
        guard let store = SCDynamicStoreCreate(nil, "to.spora.tunnel" as CFString, nil, nil),
              let dict = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
              let name = dict["PrimaryInterface"] as? String else { return nil }
        let idx = if_nametoindex(name)
        return idx == 0 ? nil : idx
#endif
    }

    /// The utun socket fd backing `packetFlow`. Primary is the widely-used KVC
    /// path; fallback scans for the AF_SYSTEM control socket.
    private func tunnelFileDescriptor() -> Int32? {
        if let value = packetFlow.value(forKeyPath: "socket.fileDescriptor") {
            if let n = value as? Int32 { return n }
            if let n = value as? NSNumber { return n.int32Value }
        }
#if os(iOS)
        // The iOS SDK does not declare sockaddr_ctl (32 bytes: sc_len,
        // sc_family, ss_sysaddr, sc_id, sc_unit, reserved): read the peer
        // name raw, and take the socket whose family is AF_SYSTEM
        for fd in Int32(0)..<1024 {
            var raw = [UInt8](repeating: 0, count: 32)
            var len = socklen_t(raw.count)
            let matched = raw.withUnsafeMutableBytes { buf -> Bool in
                getpeername(fd, buf.baseAddress!.assumingMemoryBound(to: sockaddr.self), &len) == 0
            }
            if matched && Int32(raw[1]) == AF_SYSTEM { return fd }
        }
        return nil
#else
        for fd in Int32(0)..<1024 {
            var addr = sockaddr_ctl()
            var len = socklen_t(MemoryLayout<sockaddr_ctl>.size)
            let matched = withUnsafeMutablePointer(to: &addr) { ptr -> Bool in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { getpeername(fd, $0, &len) == 0 }
            }
            if matched && Int32(addr.sc_family) == AF_SYSTEM { return fd }
        }
        return nil
#endif
    }

    private func mapError(_ error: Error) -> NSError {
        let mapped = SporaError.from(error, defaultCase: .connectFailed)
        return NSError(domain: "to.spora.tunnel", code: 1,
                       userInfo: ["sporaError": mapped.messageKey])
    }

    func setReasserting(_ value: Bool) {
        DispatchQueue.main.async { self.reasserting = value }
    }

    func endSession() {
        DispatchQueue.main.async { self.cancelTunnelWithError(nil) }
    }
}

enum TunnelError: Error { case missingURL, noUtunFD, dupFailed, stopped }

/// One `startTunnel`, told apart by identity (see `PacketTunnelProvider.current`).
/// `canceller` stops its relay dial when the start is stopped while dialing.
final class StartAttempt: Sendable {
    let canceller = ConnectCanceller()
}

/// Binds each provider-created socket to the physical interface (`IP_BOUND_IF`)
/// so its packets bypass the tunnel — the relay dial and direct-upgrade sockets
/// must not route back through the utun we're establishing. This is the ADR D2
/// fallback, now the primary path (macOS doesn't auto-bypass, and excludedRoutes
/// proved unreliable).
final class TunnelProtector: SocketProtectorCallback, @unchecked Sendable {
    private let ifIndex: UInt32
    init(ifIndex: UInt32) { self.ifIndex = ifIndex }
    func protect(fd: Int32) {
        var v4 = ifIndex
        let r4 = setsockopt(fd, IPPROTO_IP, IP_BOUND_IF_OPT, &v4, socklen_t(MemoryLayout<UInt32>.size))
        var v6 = ifIndex
        let r6 = setsockopt(fd, IPPROTO_IPV6, IPV6_BOUND_IF_OPT, &v6, socklen_t(MemoryLayout<UInt32>.size))
        SporaLog.d("PacketTunnel", "protect fd=\(fd) if=\(ifIndex) v4=\(r4) v6=\(r6)")
    }
}

/// PMTUD reports the effective MTU (once after relay connect, again after a
/// direct upgrade); re-apply it for better throughput.
final class TunnelMtuCallback: MtuCallback, @unchecked Sendable {
    private weak var provider: PacketTunnelProvider?
    private let attempt: StartAttempt
    init(provider: PacketTunnelProvider, attempt: StartAttempt) {
        self.provider = provider
        self.attempt = attempt
    }
    func onMtu(mtu: Int32) {
        tlog("MTU discovered: \(mtu)")
        guard let provider, provider.isCurrent(attempt) else { return }
        provider.applyMTU(mtu)
    }
}

/// Surfaces core lifecycle events to NE status: reconnecting → `reasserting`,
/// session ended → tear the tunnel down (app sees disconnected).
final class TunnelEventCallback: EventCallback, @unchecked Sendable {
    private weak var provider: PacketTunnelProvider?
    private let attempt: StartAttempt
    init(provider: PacketTunnelProvider, attempt: StartAttempt) {
        self.provider = provider
        self.attempt = attempt
    }
    func onEvent(event: SporaEvent) {
        guard let provider, provider.isCurrent(attempt) else { return }
        switch event {
        case .reconnecting: provider.setReasserting(true)
        case .reconnected: provider.setReasserting(false)
        case .sessionEnded: provider.endSession()
        default: break // relay established, direct upgrade, conn-log degraded
        }
    }
}
