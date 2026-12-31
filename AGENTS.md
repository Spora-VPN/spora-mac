# Spora macOS client

Native macOS client for Spora (P2P VPN through a trusted friend). Swift + SwiftUI +
NetworkExtension over the Rust core at `../spora` (UniFFI). Functional reference:
`../spora-android`. Design source of truth: `.local/design/Spora macOS.dc.html` (committed
direction: window 1b master-detail + menu-bar popover 1d/2e; see
`.local/docs/adr-001-architecture.md`). Distribution: Mac App Store + Developer ID direct
download from spora.to (`.local/docs/adr-002-distribution.md`).

## Build & run

- `scripts/dev.sh build` — build app (xcodebuild via XcodeGen's `project.yml`).
- `scripts/dev.sh run` / `quit` / `shot [name]` / `state <cmd> [k=v…]` / `log` — the feedback
  harness; screenshots land in `artifacts/` (an open sheet as `<name>-sheet.png`). State-seeding
  vocabulary matches Android's `DebugStateReceiver` (`seed`, `share-starting|started|failed|stopped`,
  `connect-connecting|connected|failed|disconnected`, `reset`; `err=` takes `SHARE_LINK_LOST`,
  `NO_RELAYS`, …). macOS extras (full list in `DebugController.swift`): `settings?page=`,
  `relays?spora=&own=&tokens=` (in memory), `make-failed?err=`, `sheet?name=`, `feedback`,
  `telemetry-required`, `privacy-notice?do=forget|accept`, `traffic?kind=browse|download|idle|off`
  (made-up traffic for every activity strip, as Android's `traffic`),
  `move-to-applications?where=disk|elsewhere|translocated`, `close-window` (the app left in
  the menu bar), and real actions:
  `create-share`, `toggle`, `make-new-link`, `delete`, `export-report`, `telemetry?on=`,
  `updates?do=check|accept` (the direct build's Sparkle), `move-to-applications?do=quit`.
- `xcodebuild … -scheme Spora test` runs `SporaKitTests` (relay-address checks, error mapping,
  `SPORA_API` parsing, the store migration, `SecretStore`'s file fallback, the diagnostics
  hand-over, the tunnel's messages).
- Rust FFI: `../spora/build-ffi-apple.sh` builds the staticlib + Swift bindings into
  `rust-out/` here (gitignored: rebuild it after pulling the core). Rust changes are made in
  `../spora` (its own repo — commit separately).
- Core pin: `.github/core-ref` names the core commit CI builds against (sibling checkout,
  `.github/workflows/ci.yml`: unsigned Debug + Release builds and `SporaKitTests`, and in
  a job of its own the iPhone app's, below). A local
  build uses whatever `../spora` has checked out, so it can pass on core changes CI does not
  have yet. Bump the pin to a pushed core commit in the change that needs it.
- Bundle ids: `to.spora.apple` (the app) and `to.spora.apple.tunnel` (the tunnel, in both
  packagings). Not macOS's alone: a future iPhone app joins the Mac app's App Store record
  (universal purchase), which takes the same bundle id. `to.spora.mac` is registered to
  another team: don't go back to it; `to.spora.macos`, which 0.1.0 shipped with, was
  dropped before any App Store upload. They never change again: once a build is uploaded
  the App Store holds the id, and the extension's replacement, the VPN configuration and
  the Keychain items all key on them.
- Signing: the repo names no team. `scripts/dev.sh build` is unsigned unless
  `DEVELOPMENT_TEAM=<team ID>` is set (environment or argument; then automatic signing with
  `-allowProvisioningUpdates`); other arguments go to xcodebuild. An unsigned build runs all
  but the tunnel extension (the window, the menu bar, shares): its app group is empty, so
  records and the log go to Application Support/Spora (`SporaPaths.appGroup` ignores an
  unprefixed group too), and `SecretStore` keeps the secrets in 0600 files: it uses the
  data protection Keychain only in the access group a signed build carries
  (`keychain-access-groups`: `$(AppIdentifierPrefix)to.spora.apple`, in both apps'
  entitlements; the profiles allow `<team>.*`), and touches no Keychain without it. Items
  there answer that entitlement, not the signature that made them: the direct and App Store
  builds, an update and a rebuild read each other's, never prompted. Never the login
  Keychain, where builds before it kept them (left there, unread): its items answer only
  the signature that made them, and a read by another one waits on macOS's access prompt,
  `kSecUseAuthenticationUIFail` notwithstanding, so a service start hung on it. The tunnel
  extension needs a paid team (NetworkExtension). Never commit a team ID.
- **App sandbox** (ADR-002 D4): both apps run in it wherever they are signed
  (`App/Spora.entitlements`, `App/SporaDirect.entitlements`: network client and server; the
  direct app also Sparkle's Mach lookups, below), and so do both packagings of the tunnel. An
  unsigned build carries no entitlements and runs outside it. A signed build's Application
  Support, Caches and defaults are in `~/Library/Containers/to.spora.apple/Data/`, the
  harness's shots too (`dev.sh shot` moves them out); records and the diagnostic log stay in
  the app group container. A share's exit runs inside the sandbox; its DNS forwarder reads
  `/etc/resolv.conf`, which the sandbox allows. From inside it the direct app activates and
  replaces its system extension and reaches the extension's Mach service (named under the
  app group).
- **App Store build** (ADR-002): the `Spora` target, the tunnel as an app extension.
  `scripts/release.sh --app-store` (the build Mac, the GUI session) archives it in Release,
  universal, signed with the team's Apple
  Distribution certificate and the Mac App Store profiles named by `SPORA_STORE_PROFILE_APP`
  / `SPORA_STORE_PROFILE_TUNNEL` (defaults "Spora macOS App Store", "Spora macOS Tunnel App
  Store"), checks the archived app (version, both architectures, the sandbox on the app and
  its extension, the Keychain access group, no Sparkle, no system extension), and exports
  `dist/app-store/<version>/Spora.pkg`, signed with the Mac Installer Distribution
  certificate, the archive beside it. The preflight, version, build number and tag are the
  direct release's. It uploads nothing: the upload to App Store Connect (Transporter, or
  `xcrun altool --upload-package` with an API key) is its own step, asked for first, then
  TestFlight, then review. The frameworks never install themselves (`SKIP_INSTALL`): a
  framework beside the app in the archive makes a generic archive, which no App Store export
  takes (CI archives the app and checks). The store also wants `LSApplicationCategoryType`
  (both Info.plists) and the privacy manifest `App/Resources/PrivacyInfo.xcprivacy`, the
  reasons for the APIs Apple asks about (file timestamps, disk space, user defaults): a new
  use of one (the core's too) adds its reason there. What the app collects and its listing
  are entered in App Store Connect. Export compliance is answered in both Info.plists
  (`ITSAppUsesNonExemptEncryption` false): the core encrypts with standard algorithms (TLS
  1.3 over QUIC, Noise, ECDSA P-256) that are not Apple's, which needs no documents while the
  app is not on the App Store in France, and it is not. Offering it there first takes
  France's encryption declaration, uploaded in App Store Connect, then `true` with the code
  Apple issues for it (`ITSEncryptionExportComplianceCode`).
- **Direct download build** (ADR-002): the `SporaDirect` target is the same app with
  `SPORA_DIRECT` set, embedding the tunnel as a system extension (`SporaTunnelSysExt`: the
  `Tunnel/` sources plus `TunnelSystemExtension/`, its own SporaKit copy, bundle named after
  its id) instead of the appex. Before each connect it activates the extension
  (`ExtensionActivator`); the first time, macOS waits for the user to allow it, and
  `ApproveExtensionSheet` shows how. `scripts/dev.sh --direct build` signs it with Developer
  ID (manual signing: `DEVELOPMENT_TEAM`, the profiles named by `SPORA_PROFILE_APP` /
  `SPORA_PROFILE_TUNNEL`, a fresh build number so sysextd replaces the extension), then
  `--direct notarize` (sysextd refuses an extension Apple has not notarized, a local test
  build too; keychain profile `SPORA_NOTARY_PROFILE`), `--direct install` (to
  /Applications, the only place macOS activates it from), `--direct run`. Signing and
  notarizing need the login keychain: over SSH, run them in the logged-in user's session
  (`sudo launchctl asuser <uid> sudo -u <user> …`). Test with Debug only: a Release build
  talks to production.
- **Updates (direct build)**: Sparkle 2 (SPM, exact version in `project.yml`), linked into
  `SporaDirect` only: the App Store forbids self-updaters, and CI fails an App Store build
  that has it. `Updater` (started at launch) checks daily without asking and asks before
  it installs (Sparkle's window); Check for Updates… sits in the app menu. Its keys are in
  `App/SporaDirect-Info.plist`, which is `App/Info.plist` plus Sparkle's keys: change both
  (CI compares them). The feed is `SPORA_UPDATE_FEED` (`project.yml`): Release
  `https://spora.to/updates/macos/appcast.xml`; Debug an address that answers nothing, so
  a debug build never asks production. The feed is to move soon to a domain that survives
  a block of spora.to, and every shipped build keeps the URL it was built with. Updates
  carry an EdDSA signature (public half: `SUPublicEDKey`; private half: the build Mac's
  login keychain, from Sparkle's `generate_keys`), and Sparkle installs nothing that fails
  it. The "Sign Sparkle's helpers" script phase signs the executables inside
  Sparkle.framework with the app's identity, the hardened runtime and a timestamp, or
  notarization refuses them. The app is sandboxed, so Sparkle installs an update through its
  installer launcher XPC service (`SUEnableInstallerLauncherService`, and the entitlements'
  Mach-lookup exception for `to.spora.apple-spks` and `-spki`; `release.sh` refuses a build
  without the key); the app downloads the update itself (network client), so the downloader
  service stays off.
- **After an update** the relaunched app replaces the system extension at launch, before
  it reconciles the tunnel (`TunnelManager.replaceOutdatedExtension`): only when macOS has
  the extension enabled at another version than the app's copy (`ExtensionVersion`), so
  never for someone who has not allowed it. A tunnel the old extension runs is stopped and
  started again on the new one. A newer app dragged into /Applications gets the same.
- **Releases** (`scripts/release.sh`, on the build Mac, in a git checkout, in the GUI
  session): refuses a dirty tree and a `../spora` that is dirty or not at
  `.github/core-ref`. Version: `MARKETING_VERSION` in `project.yml`, bumped by hand in the
  commit the release tags; build number: `git rev-list --count HEAD` (dev builds use epoch
  seconds, far above it: a Mac that ran one is never offered a release). It builds the
  core's release library and a universal Release `SporaDirect` signed as `dev.sh --direct
  build` signs (and checks the sandbox on it and its extension, Sparkle's installer launcher
  and its Keychain access group), notarizes and staples the app, then
  a DMG (`scripts/make-dmg.sh`, below), signed, notarized and stapled, signs that
  for Sparkle, adds its entry to
  `dist/appcast.xml` (keep the published appcast there, or download it from the feed
  first), and offers the `v<version>` tag. It publishes nothing: publishing is its own step,
  on spora.to (spora-web's AGENTS.md has how), `Spora-<version>.dmg` first, then
  `appcast.xml`, which names the DMG relative to itself and is refused while a DMG it names
  is not there. Ask before publishing.
- **The DMG** (`scripts/make-dmg.sh <Spora.app> <out.dmg> [<preview dir>]`): the app beside a
  link to /Applications in a Finder window that says what to do (an arrow from one to the
  other, a caption in English: Finder shows the one background whatever the Mac's language,
  and the app says it again in the user's, below), the app's icon on the volume, lzma
  (`ULMO`: 0.2.0's app took 30 MB, not zlib's 47). Finder keeps a window's layout in the
  volume's `.DS_Store`; dmgbuild writes it without Finder, so it runs over SSH. It is pinned
  by hash (`scripts/dmg/requirements.txt`; 1.6.5 is the newest that runs on macOS's own
  Python 3.9) and installed into `build-dmg/venv`. `scripts/dmg/layout.json` holds the window
  and the icons' places, read by both `settings.py` (dmgbuild's) and `background.swift`
  (draws the background at 1x and 2x in IBM Plex, the caption in it). Finder's window bounds
  take the title bar in (32 points on macOS 26), so the window is that much taller than the
  content and the background runs on in its plain colour. `scripts/dmg/build.py` runs
  dmgbuild without the background's bookmark (`pBBk`), then checks the image for the alias
  (`icvp`'s `backgroundImageAlias`) and against a bookmark: Finder on macOS 26 draws nothing
  from the bookmark dmgbuild makes, and while there is one it ignores the alias as well, so
  0.2.3's window came up plain white (a bookmark Finder writes itself works only beside its
  `pBB0`). Never hide the app's extension (`SetFile -a E`): it leaves Finder info on the
  bundle, which `codesign --strict` refuses. A preview dir gets `preview@2x.png`, the window
  as it should look, drawn by `background.swift`, not by Finder: it says nothing of what
  Finder makes of the `.DS_Store`. Only Finder does: before a release, open the image on a
  Mac (`open <dmg>` in the GUI session) and look at the window (`screencapture -l <window
  id>`; over SSH that takes the Screen Recording permission for
  `/usr/libexec/sshd-keygen-wrapper`). The Mac needs a display: with its lid closed and none
  attached, Finder's windows stall in their opening animation and nothing can be captured.
- **Opened from outside /Applications** (the direct build): macOS activates the system
  extension only for an app in /Applications, so a copy run from anywhere else (most often
  the disk image, never dragged out of it) shares but cannot connect. At launch, before the
  privacy notice, the app says so in the user's language (`AppLocation`,
  `MoveToApplicationsSheet`): QUIT AND SHOW IN FINDER selects the app in Finder (on the disk
  image, that opens its window with the arrow) and quits; NOT NOW keeps it running. A copy
  Gatekeeper translocated gets QUIT SPORA alone (where its original sits takes private API);
  apps on a signed disk image are not translocated. AppKit refuses to quit while a sheet is
  up, so the notice goes first and the app quits once it has. To try it, mount a DMG from a
  signed build and run `/Volumes/Spora/Spora.app/Contents/MacOS/Spora` with `SPORA_API`
  pinned; a debug build run from its build folder shows the other wording.
- **Testing an update** (Debug builds, the lab Mac): build and notarize version N and N+1;
  make N+1's DMG (`scripts/make-dmg.sh`, `codesign`, `sign_update`) and an appcast item; serve them
  on the Mac's loopback (from the Mac itself, or from the dev machine with `ssh -R`: a LAN
  address meets macOS's Local Network privacy, error -1009) and point the app there, in its
  container's defaults (`defaults write
  ~/Library/Containers/to.spora.apple/Data/Library/Preferences/to.spora.apple SUFeedURL …`
  with the app not running, in the GUI session; Sparkle reads it before the Info.plist;
  delete it after). Sparkle relaunches the app through LaunchServices, so pin `SPORA_API` there first (`launchctl
  setenv` in the GUI session; unset it after). Install and run N, connect, then `state
  updates do=check` and `state updates do=accept` twice (Install Update, Install and
  Relaunch); `systemextensionsctl list` then shows N+1's extension active.
- **Share links** reach the app in two forms, each by its own handler on the window
  (`SporaApp`). `spora://s/<token>[?r=…]`, which spora.to's share page opens from a browser,
  is a URL for `onOpenURL`. The `https://spora.to/s/…` link itself, clicked anywhere but in
  a browser's page, is a universal link (`applinks:spora.to` in the entitlements): macOS
  hands it to the app with no browser in between, as a web browsing activity, which reaches
  `onContinueUserActivity` and never `onOpenURL`. Both end in
  `AppController.handleDeepLink` (a link the app has saved connects, any other opens the
  save sheet), and macOS brings a closed window back for either. To test,
  `scripts/dev.sh link <url>` opens a link as a click in another app does (`open` sends an
  https link to the browser instead) and prints the app that got it: only a build signed
  with the associated domain gets a universal link (`--direct`, in /Applications), while
  `spora:` works unsigned (`open -a <the app> 'spora://s/…'`). Try each form with the app
  not running, with its window open, and with the window closed (`state close-window`).
- For a share without production, run the core's open `relay` locally and seed it as an own
  relay (`state relays spora=0 own=<host:port>`, then `state create-share`).
- **Never contact production from development.** Spora's relays are on by default, so the
  first start registers the Mac with the core's API. Debug builds read `SPORA_API`
  (comma-separated, as the CLI reads it; set but blank is refused, never production); release
  builds always use the built-in production API. `dev.sh run` pins `SPORA_API` to
  `http://127.0.0.1:9` (answers nothing) unless it is set; a debug build launched any other way
  without it talks to production.

## Core service, relays, diagnostics

The core's `spora-service` (via the FFI) holds the device identity, the access to Spora's
relays and the diagnostics; the app wires it up. Android's AGENTS.md ("Relays and shares",
"Diagnostics") is the reference; the macOS specifics:

- **Startup** (`SporaApp.init`): `SporaKit.initLogging()` (the diagnostic log file), crash
  capture (uncaught ObjC exceptions → `writeCrash`), then `ServiceHost` starts the service off
  the main thread (`initService`: state key from the Keychain, minted and saved on the first
  run; `manageRelays` when Spora's relays are on or a saved share uses them). Every share call
  awaits it (`awaitReady`); a failed start is retried on foreground. Only the app runs the
  service.
- **Shares** are the core's: an immutable blob per link (`makeShare` via `ShareMaker`, on the
  relays the settings name), in the Keychain (`SecretStore.shares`); the URL is `shareUrl(blob)`,
  never stored. `startShare` gets a per-share connection log (`connlog/<share id>`) and the
  record dir. Deleting a share keeps its log (the sharer's record of what it was used for), but
  not past its retention: every running share sweeps the others' logs
  (`connLogSweepSiblings: true`, so `connlog/` holds nothing but one directory per share), and
  `SporaApp.init` sweeps them all after `initLogging` (`SporaPaths.sweepConnectionLogs`, the
  core's `sweepConnLogs`). A blob made under another device identity fails with `IdentityMismatch` →
  `shareLinkLost`, whose action is MAKE A NEW LINK (new blob, same id and name). Shares saved
  before this (identity-based, `spora.connections.v1`) are dropped at load.
- **Settings** open in the window's detail region as a page stack (`AppController.settingsPages`):
  the sidebar's SETTINGS / ⌘, opens the list, OPEN SETTINGS under a make error opens Relays
  alone. Relays: Spora's on/off + the user's own relays (checked as the core parses `?r=`;
  tokens sent as `RelayCredential.static`, never in the URL), stored in the Keychain. Telemetry:
  the upload switch; the force notice (`TelemetryRequiredSheet`) has one owner,
  `AppController`. Pages poll the service every 2 s while open.
- **The privacy notice** (`PrivacyNotice.swift`): what Spora collects and what for, which
  App Review wants on screen before a VPN app is used. It comes up at the first launch, and
  every share, connect or link waits on it (`AppController.afterPrivacyNotice`, which runs
  the action after CONTINUE) until it has been seen (`spora.privacyNotice.seen` in the
  defaults, the notice's `version`: raise it when the notice changes materially, and everyone
  sees it once more). Settings › Privacy shows it again with the policy; Help › Privacy Policy
  opens `spora.to/<lang>/privacy/` in the app's language. It restates spora.to's privacy
  policy, the source of truth (spora-web): change them together, and never promise here more
  than the policy does.
- **Feedback** (sidebar, Help menu, the force notice): `exportBugReport` zip into
  `~/Library/Caches/to.spora.apple/reports` (the container's, in a signed build; pruned after
  a day), handed to the share picker with support@spora.to prefilled for Mail. No Spora server involved.
- **Where things live**: records (`records/`) and the diagnostic log (`diag/`) in the app group
  container `$(DEVELOPMENT_TEAM).to.spora.apple` (`SPORA_APP_GROUP`; none without a team), because the tunnel
  extension writes them too and the app's service bundles and uploads them; the service state
  (`service/`) and connection logs (`connlog/`) in Application Support/Spora (the container's,
  in a signed build). All excluded from
  Time Machine. The direct build's system extension runs as root, so the group container it
  writes into is root's, not the user's: the app fetches its records and log into its own.
- **The hand-over (direct build)**: the system extension serves its `records/` and `diag/` to
  the app over its Mach service (`NEMachServiceName`, `<app group>.tunnel`): SporaKit's
  `DiagnosticsHandover`, started in the extension's `main.swift`. Each end takes only the other
  one, signed by the team that signed itself (a code-signing requirement on the connection, the
  team read from the process's own signature: an unsigned build hands nothing over). The app
  (`TunnelDiagnostics.fetch`) copies each file under its own name, by offset and only ever
  appending, so the core's bug report and uploader read it as if it were written there, a
  record still open and the running extension's log included. Once a file is finished (a
  record with its close entry, a log file rotated away, whatever an earlier extension process
  left) and the app holds all of it, the extension deletes its copy; what is never fetched
  falls to the core's retention. The app asks at launch, on foreground, after a disconnect and
  before a bug report: asking starts the extension's process if it is installed, and never
  installs or activates it. The extension is one per Mac, so whichever user's app asks gets
  what it has.
- **Logging: `SporaLog` (d/i/w/e), never `NSLog`/`print`.** Unified log (subsystem
  `to.spora`) plus the core's diagnostic log file. Never log a blob, a token or a URL. The
  core's flow lines (a share's client destinations) reach the unified log only from a debug
  build of the core (`build-ffi-apple.sh --debug`); a release build keeps them out, and the
  diagnostic file never takes them. Ship only a release build of the core.
- **The activity strip** (the detail pane of a live share or connection): the core's
  `trafficActivity(handle, bars)`, read once a second while it is on screen (`LiveActivityStrip`,
  `AppController.activity`): one byte a bar, 0 an idle second (a dot), 1–3 the bar's height,
  the mapping the core's. A share's run is the app's, so the app reads it; a connection runs in
  the tunnel, so the app asks the provider (`TunnelManager.activity`, a provider message,
  `TunnelMessage`; answered in `handleAppMessage`). Cheap, no I/O.
- `NetworkReporter` (NWPathMonitor, utun excluded) tells the core the underlying network, in
  each process that runs tunnels: the app (shares) and the tunnel extension.
- The tunnel extension: `initLogging` into the shared log, `connectUtun(recordDir:canceller:)`,
  and the sharer's DNS forwarder (`dnsForwarderAddress()`) as the tunnel's resolver.
  `connectUtun` blocks through the relay dial; each start (`StartAttempt`) carries a
  `ConnectCanceller` that `stopTunnel` cancels, and a dial that returns a handle after the stop
  all the same is disconnected at once, never adopted (`current`). The dup'd utun descriptor
  is the core's only once a handle comes back: on every error, a cancel included, the provider
  closes it. Two failures that only a newer Spora settles have cases of their own
  (`SporaError.from`, by the core's error type, never its text): `ConnectError.AppOutdated` →
  `.appOutdated` (the link was made by a newer Spora than this app: update the app) and
  `ConnectError.SharerOutdated` → `.sharerOutdated` (the sharing device runs an older one:
  ask them to update). The state harness takes them as `err=APP_OUTDATED|SHARER_OUTDATED`.
- **The tunnel's status in the app** (`AppController.handleTunnelStatus`): the app follows
  `NEVPNStatus`, and logs every status it gets. A tunnel coming up (`connecting`, `connected`)
  is the saved connection whose link the VPN configuration carries, whatever was reported
  before it. An end (`disconnected`, `invalid`) is not taken while a connect is being started
  (from the click until the start is sent): saving the configuration can re-attach the app
  to the tunnel's session, which then reports "disconnected" as it stands. After the "add VPN
  configurations" prompt it always does, and the app used to show the tunnel that came up as
  off. An end waits for the provider's error, and is dropped when a newer status or a connect
  came meanwhile.
- FFI calls that touch files or the network (`initService`, `refreshRelays`, `makeShare`,
  `startShare`, `setTelemetryEnabled`, `acknowledgeTelemetryNotice`, `exportBugReport`) run off
  the main thread (`offMain`); `logLine`, `telemetryStatus`, `relayAccessStatus` and the blob
  accessors are cheap.

## The iPhone app

The same repo builds the iPhone app (`SporaIOS`, bundle id `to.spora.apple`, one App Store
record with the Mac app). Design: the canvas "Spora iOS" (a Claude artifact; the workspace's
AGENTS.md has the link), tabless: one home list (CONNECTIONS, then MY SHARES), pushed detail
screens, native sheets. On TestFlight for internal testers since 0.2.6, not in the App Store. On a phone (an iPhone 13, iOS 27) it has shared and connected
through Spora's relays, and a share paused with the screen locked started again on return. Through
the tunnel, downloading about 85 MB at some 30 Mbit/s took its footprint to 4.4 MiB at the peak, of
the 50 MiB its limit allows; a share's app peaked at 42 MiB, with 2 GB left. A speed test's upload
went through the tunnel without trouble (its memory not read). A share link from another app opens
the app, and a bug report goes out through Mail and through the share sheet.

- **Targets** (`project.yml`): `SporaDesignIOS` and `SporaKitIOS` are the two frameworks
  built for iOS under their own module names (`PRODUCT_NAME`), `SporaIOS` the app,
  `SporaTunnelIOS` the tunnel as an app extension (the `Tunnel/` sources). The app compiles
  `App/Sources` minus what is the Mac's alone (the `excludes` list: the window, the sidebar,
  the menu bar, the system extension, Sparkle, the Mac's feedback sheet) plus `iOS/Sources`. Shared files
  switch on `#if os(macOS)` / `os(iOS)` where AppKit or UIKit shows; a new shared file that
  needs AppKit goes on the excludes list instead.
- **Build and run**: `../spora/build-ffi-apple.sh --ios` adds `rust-out/lib-ios` (device) and
  `rust-out/lib-ios-sim` (arm64 simulator) to the Mac's library. `scripts/dev-ios.sh build |
  run [locale] | shot [name] | state <cmd> [k=v…] | log | link <url>` drives one simulator
  (`SPORA_SIM`, default "iPhone 17"); shots land in `artifacts/ios/`. States use dev.sh's
  vocabulary plus `open id=` (a detail screen), `share-ready` (the link hand-off), `live`,
  `dim`, `resumed seconds=`, `background on=1|0`, `sheet name=vpn|connect|feedback|…`
  (`iOS/Sources/DebugController.swift`). The simulator asks before it opens a URL in an app,
  so a state is not sent as a `spora-debug:` URL: the script writes it to a file the app was
  given at launch and posts a Darwin notification.
- **CI** (`ci.yml`, job `ios`): the core's iPhone and simulator libraries, then `SporaIOS`
  unsigned, Debug for the simulator (arm64 only: the core's simulator library has no Intel
  slice, and a generic simulator destination builds both) and Release for a device, and
  checks that the device build carries the packet tunnel and the privacy manifest. Nothing
  runs: the simulator has no packet tunnel, and a test target for the iPhone does not exist.
- **Never production**: an iPhone app is started by a tap, with no environment, so a debug
  build without `SPORA_API` uses `http://127.0.0.1:9` (`ServiceController.apiBases`), not
  the built-in API as on the Mac.
- **Sharing runs in the foreground only** (`ForegroundSharing`): iOS suspends the app in the
  background, and its shares with it. While a share runs the display stays on
  (`isIdleTimerDisabled`) and the sharing screen (`SharingLiveScreen`) says to keep Spora
  open; DIM THE SCREEN turns it dark and the brightness down. When the app leaves the screen
  the shares run on for 20 seconds (a background task), then stop, with a notification that
  sharing is paused; back in front they start again and the home screen says for how long
  they were paused. The paused shares are kept in the defaults too, so an app iOS ended
  while it was suspended starts them at its next launch (`ForegroundSharing.launched`).
  Every screen that starts a share says this before the link is sent.
- **Nothing may hold a file lock in the app group** while the app is suspended: iOS ends it
  (`0xdead10cc` in the phone's log, `suspended with locked system files`, and a crash
  report). The core's diagnostic log held one for each process's life up to 0.3.7, so the
  app was ended every time it left the screen; the core takes none on iOS after it. SQLite in
  the group would do the same: the connection logs and the service state stay in the
  app's own container.
- **Before the first connect** the app says that iOS is about to ask for a VPN configuration
  (`VPNPermissionSheet`, from `AppController.toggleUse` while none is saved). iOS 27 answers
  that prompt in Settings, so the app leaves the screen and may be ended there (with core
  0.3.7 and earlier it always was, for the lock above): the connect is noted in the
  defaults before it is made and picked up at launch (`resumeFirstConnect`; two minutes,
  cleared when a connect returns). Notifications
  are asked for when the first share runs, never at launch.
- **On a phone**: `DEVELOPMENT_TEAM=<team ID> scripts/dev-ios.sh device-build`, then
  `device-run` (`SPORA_DEVICE`, else the one connected phone), in the Mac's GUI session, the
  phone unlocked with Developer Mode on. The first build registers the phone with the team;
  both App IDs need the app group assigned, not just the capability. The app's log comes
  off the phone with `sudo log collect --device-udid <id> --last 10m` and `log show` on the
  archive (subsystem `to.spora`); devicectl cannot read the app group container.
- **The tunnel** is `PacketTunnelProvider` with two iOS branches: no interface binding (iOS
  keeps a provider's sockets off the tunnel) and the utun descriptor found without
  `sockaddr_ctl`, which the iOS SDK does not declare. An iOS packet tunnel has about 50 MB
  of memory: `MemoryWatch` logs the tunnel's footprint, its peak (the kernel's) and what is
  left under the limit, from start to stop, and the app's while it shares (`memory:` lines
  in the phone's log). The simulator runs no packet tunnel: connecting is tried on a
  device, which takes a team, the `group.to.spora.apple` app group and the
  NetworkExtension entitlement on both App IDs.
- **Storage**: the app group is `group.to.spora.apple` (`SPORA_APP_GROUP`; iOS groups are
  registered and carry the prefix). `SecretStore` finds its Keychain access group from a
  probe item, there being no call on iOS that reads the process's entitlements. The device
  registers as platform `ios`.
- **Strings** are the Mac's catalog; a line that names the Mac has an `iphone` device
  variation. New iPhone-only keys start with `ios_` when they have no Mac meaning.
- **Feedback** (Settings › Feedback, the force notice): `iOS/Sources/FeedbackSheet.swift`
  over the shared `BugReport`. With a mail account on the phone SEND opens Mail's compose
  sheet, addressed to support with the report attached; without one, or by SEND WITH ANOTHER
  APP, the share sheet, and then the hand-off with the address. `state export-report` writes
  a report without the sheet.
- **A share link** that is a saved connection opens that connection's screen
  (`AppController.onOpenConnection`), then connects as on the Mac.
- **Text size**: on iPhone `SporaFont`'s sizes are the sizes at the system's default text
  size and follow its setting (`Font.custom(_:size:relativeTo: .body)`; fixed on the Mac),
  up to the first accessibility size (`dynamicTypeSize` on the root view): the layouts were
  looked at there and not beyond. Toggles, icons and the activity strip do not scale.
  `dev-ios.sh text-size <size>` sets the simulator's.
- **Release** (`scripts/release.sh --ios`, on the build Mac in its GUI session, as
  `--app-store`): the same preflight, version, build number and tag as the Mac's releases;
  it archives `SporaIOS` in Release for a device, signed with Apple Distribution and the
  iOS App Store profiles named by `SPORA_IOS_PROFILE_APP` / `SPORA_IOS_PROFILE_TUNNEL`
  (defaults "Spora iOS App Store", "Spora iOS Tunnel App Store"; the two targets take them
  through `PROVISIONING_PROFILE_SPECIFIER`), checks it (version, arm64, the signature, the
  packet tunnel, the privacy manifest, `ITSAppUsesNonExemptEncryption`, the entitlements)
  and exports `dist/ios/<version>/Spora.ipa`. It uploads nothing. The App Store record is
  the Mac's (universal purchase) and needs its iOS platform (an iOS version) before the
  first upload; then `xcrun altool --upload-package <ipa> -t ios` with the API key, then
  TestFlight. The icon (`AppIconIOS`, one 1024 image) must have no alpha channel: App
  Store Connect refuses one that has.
- **Not there yet**: iPad.

## Rules

- This repo is public. Internal notes, reviews and specs go in `.local/` (gitignored), never in
  git: nothing from the private Spora repos, their internals, hosts, IPs or credentials. The
  design docs (`.local/docs/`: the ADRs) and the designs (`.local/design/`: the canvas, the
  `_ds/` design-system sync, the logo and icon sources) live there too; a fresh clone has
  none of them. The app's own copies (`App/Resources/Assets.xcassets`) stay in git.
- Every user-facing string via String Catalogs, locales en/ru/be/es/ar, updated together.
  Micro-labels/statuses/buttons are ALREADY-UPPERCASE in source. `SPORA` literal is hardcoded,
  never localized. Guillemets « » around connection names in prose (`quoted`). No emoji. Words of
  the system (System Settings, Network Extensions, Allow) are the ones macOS and iOS show in
  that language, from their own string tables.
- Arabic is right to left and in IBM Plex Sans Arabic (`SporaScript`, `SporaFont`; Plex Mono has
  no Arabic and stays for data). Its letters join, so letter-spacing goes through
  `SporaScript.tracking`, and words in the mono face (labels, statuses, dates) through
  `SporaFont.label`, never `.mono`. Links, addresses, IDs and versions get `leftToRightValue()`
  (`InputField`: `mono` or `leftToRight`); names inside a sentence `quoted`, `isolated` or
  `listed`; a label that leads somewhere `onward`. `SporaIcon` mirrors the arrows and chevrons,
  the activity strip never mirrors. On the Mac, `LayoutDirection` turns the window right to left
  when only the app, not the system, is in Arabic.
- Design system invariants: light theme only; no shadows on cards; no gradients/blur;
  squared toggle; underline inputs; shape-coded status (● active ○ pending ◆ error, dashed =
  waiting-on-a-person); orange = act only, never errors; the activity strip (the design's
  barcode) is the only data-viz.
- Status arrows: ↑ share, ↓ use. Dual role shows both lines, no collapse.
- Errors: enum-mapped to localized strings (raw Rust messages are debug text); attributed to a
  connection at failure time; survive service teardown.
- Secrets → the data protection Keychain (`SecretStore`): share blobs, the service's state key,
  relay tokens. Share URLs are bearer credentials.
- The tunnel provider must stay tiny and sandboxed — one source set, packaged as an appex (Debug
  + App Store) and a system extension (Developer ID); app-side state reconciles from
  NEVPNStatus + provider messages. Never activate the system extension for someone who has not
  connected: the first activation is on the first connect, and at launch the app only replaces
  an extension the user already allowed whose version differs from its own (after an update).
