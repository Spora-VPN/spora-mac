import SwiftUI
import SporaKit
import SporaDesign

@main
struct SporaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model: AppModel
    @StateObject private var service: ServiceController
    @StateObject private var controller: AppController

    init() {
        LayoutDirection.followAppLanguage()
        // Before anything logs: the diagnostic log file, and crash capture
        SporaKit.initLogging()
        CrashCapture.install()
        // The connection logs of shares that no longer run, swept by
        // retention (after initLogging, so its lines reach the log file)
        DispatchQueue.global(qos: .utility).async { SporaPaths.sweepConnectionLogs() }
        let model = AppModel()
        let service = ServiceController()
        _model = StateObject(wrappedValue: model)
        _service = StateObject(wrappedValue: service)
        _controller = StateObject(wrappedValue: AppController(model: model, service: service))
        // Off the main thread: the device identity, relay access, uploads
        service.start()
        AppDelegate.networkReporter.start()
        // The direct build: what the tunnel's system extension recorded
        // while the app was not running
        Task.detached(priority: .utility) { await TunnelDiagnostics.fetch() }
    }

    var body: some Scene {
        Window("Spora", id: "main") {
            ContentView()
                .environmentObject(model)
                .environmentObject(controller)
                .environmentObject(service)
                .onOpenURL { handleURL($0) }
                // A share link clicked outside a browser's page is a
                // universal link: macOS hands it over as a web browsing
                // activity, which never reaches onOpenURL
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { handleURL(url) }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    service.onForeground()
                    Task { await TunnelDiagnostics.fetch() }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands {
            SporaCommands(controller: controller)
#if SPORA_DIRECT
            UpdateCommands()
#endif
        }

        MenuBarExtra {
            MenuBarPopover()
                .environmentObject(model)
                .environmentObject(controller)
        } label: {
            MenuBarItemLabel(state: model.menuBarState, controller: controller)
        }
        .menuBarExtraStyle(.window)
    }

    private func handleURL(_ url: URL) {
        switch url.scheme {
        case "spora-debug":
            #if DEBUG
            DebugController.handle(url, model: model, controller: controller)
            #endif
        case "spora", "https":
            NSApp.activate(ignoringOtherApps: true)
            controller.handleDeepLink(url)
        default:
            break
        }
    }
}

/// macOS lays an app out right to left only when the system's own language is
/// written so. Spora in Arabic on a Mac in another language (System Settings ›
/// Language & Region › Applications) gets Arabic text in a left-to-right
/// window, so the direction is set here, for this launch only.
enum LayoutDirection {
    /// Takes effect before anything asks AppKit for the direction.
    static func followAppLanguage() {
        guard SporaScript.isArabic else { return }
        let defaults = UserDefaults.standard
        var launch = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        launch["AppleTextDirection"] = true
        defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain(launch, forName: UserDefaults.argumentDomain)
    }
}

/// The menu-bar item's label. It is there for as long as the app runs, while
/// the window comes and goes, so it is what lends the controller the way to
/// open the window (`openWindow` exists only in a view).
struct MenuBarItemLabel: View {
    let state: MenuBarState
    let controller: AppController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MenuBarLabel(state: state)
            .onAppear {
                controller.openMainWindow = { openWindow(id: "main") }
            }
    }
}

/// Settings… (⌘,) opens the settings in the window, as the design's menu
/// has it; Send Feedback… and the privacy policy (in the browser) sit in
/// Help.
struct SporaCommands: Commands {
    let controller: AppController
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button(L("menu_settings")) {
                openMain()
                controller.openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
        }
        CommandGroup(replacing: .help) {
            Button(L("menu_feedback")) {
                openMain()
                controller.openFeedback()
            }
            Button(L("menu_privacy_policy")) {
                PrivacyNotice.openPolicy()
            }
        }
    }

    private func openMain() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "main")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Tells the core which network is under the app's shares.
    static let networkReporter = NetworkReporter()

    func applicationDidFinishLaunching(_ notification: Notification) {
        SporaDesign.registerFonts()
#if SPORA_DIRECT
        _ = Updater.shared // starts the daily update check (ADR-002 D4)
#endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false // menu-bar presence persists after the window closes
    }
}

/// Uncaught Objective-C exceptions (AppKit's) go to a crash file before the
/// process dies, for the next bug report and upload. The core's own panics
/// have their hook; Swift traps leave a system crash report only.
enum CrashCapture {
    static func install() {
        NSSetUncaughtExceptionHandler { exception in
            let stack = exception.callStackSymbols.joined(separator: "\n")
            writeCrash(source: "objc",
                       text: "Uncaught exception \(exception.name.rawValue): \(exception.reason ?? "")\n\(stack)")
        }
    }
}
