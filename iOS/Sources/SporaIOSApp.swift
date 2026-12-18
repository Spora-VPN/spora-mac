import SwiftUI
import SporaKit
import SporaDesign

/// The iPhone app. One window: the home list, pushed detail screens, sheets.
/// It shares the Mac app's controller, service and tunnel manager
/// (`App/Sources`); what is the iPhone's own is here: the navigation, and
/// sharing that runs only while the app is on screen (`ForegroundSharing`).
@main
struct SporaIOSApp: App {
    @StateObject private var model: AppModel
    @StateObject private var service: ServiceController
    @StateObject private var controller: AppController
    @StateObject private var sharing: ForegroundSharing
    @StateObject private var navigator = Navigator()
    @Environment(\.scenePhase) private var scenePhase
    /// Tells the core which network is under the app's shares.
    private static let networkReporter = NetworkReporter()

    init() {
        SporaKit.initLogging()
        SporaDesign.registerFonts()
        NSSetUncaughtExceptionHandler { exception in
            writeCrash(source: "objc", text: "\(exception.name.rawValue): \(exception.reason ?? "")\n"
                + exception.callStackSymbols.joined(separator: "\n"))
        }
        Task.detached(priority: .utility) { SporaPaths.sweepConnectionLogs() }

        let model = AppModel()
        let service = ServiceController()
        let controller = AppController(model: model, service: service)
        _model = StateObject(wrappedValue: model)
        _service = StateObject(wrappedValue: service)
        _controller = StateObject(wrappedValue: controller)
        _sharing = StateObject(wrappedValue: ForegroundSharing(controller: controller))
        service.start()
        Self.networkReporter.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(service)
                .environmentObject(controller)
                .environmentObject(sharing)
                .environmentObject(navigator)
                // Text follows the system's size up to the first
                // accessibility step; the layouts are not made for more
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .environment(\.colorScheme, .light)
                .preferredColorScheme(.light)
                .onOpenURL { url in
                    #if DEBUG
                    if url.scheme == "spora-debug" {
                        DebugController.handle(url, model: model, controller: controller, sharing: sharing, navigator: navigator)
                        return
                    }
                    #endif
                    controller.handleDeepLink(url)
                }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { controller.handleDeepLink(url) }
                }
                .onChange(of: scenePhase) { phase in
                    sharing.scenePhaseChanged(phase)
                    if phase == .active {
                        service.onForeground()
                        controller.offerPrivacyNotice()
                    }
                }
                .onChange(of: service.telemetry?.requiredNoticePending) { pending in
                    if pending == true { controller.offerTelemetryNotice() }
                }
                .onAppear {
                    controller.offerPrivacyNotice()
                    controller.resumeFirstConnect()
                    sharing.launched()
                    controller.onOpenConnection = { [weak navigator, weak sharing] id in
                        sharing?.liveShown = false
                        navigator?.path = [.use(id)]
                    }
                    #if DEBUG
                    DebugController.listen(model: model, controller: controller, sharing: sharing, navigator: navigator)
                    #endif
                }
        }
    }
}
