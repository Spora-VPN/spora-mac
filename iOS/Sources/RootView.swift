import SwiftUI
import UIKit
import SporaKit
import SporaDesign

/// Where a screen pushed on the home list leads.
enum Route: Hashable {
    case use(String)
    case share(String)
    case settings(SettingsPage)

    var settingsPage: SettingsPage? {
        if case .settings(let page) = self { return page }
        return nil
    }
}

/// The screens pushed on the home list, first to last.
@MainActor
final class Navigator: ObservableObject {
    @Published var path: [Route] = []
}

/// The app's one window: the home list with its pushed screens, the screens
/// that take the whole display (making a share, sharing), and the sheets.
struct RootView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var controller: AppController
    @EnvironmentObject var sharing: ForegroundSharing
    @EnvironmentObject var navigator: Navigator

    var body: some View {
        NavigationStack(path: $navigator.path) {
            HomeView(open: { navigator.path.append($0) })
                .navigationDestination(for: Route.self) { route in
                    Group {
                        switch route {
                        case .use(let id): UseDetailScreen(id: id)
                        case .share(let id): ShareDetailScreen(id: id)
                        case .settings(let page): SettingsScreen(page: page)
                        }
                    }
                    .toolbar(.hidden, for: .navigationBar)
                }
                .toolbar(.hidden, for: .navigationBar)
        }
        // The settings pages are the controller's (an error's OPEN SETTINGS
        // opens one): the stack's tail follows them, and they follow a
        // swipe back
        .onChange(of: controller.settingsPages) { pages in
            let base = navigator.path.filter { $0.settingsPage == nil }
            let wanted = base + pages.map(Route.settings)
            if wanted != navigator.path { navigator.path = wanted }
        }
        .onChange(of: navigator.path) { path in
            let pages = path.compactMap(\.settingsPage)
            if pages != controller.settingsPages { controller.settingsPages = pages }
        }
        .fullScreenCover(isPresented: makingShare) {
            if case .createShare(let stage) = controller.flow {
                NewShareScreen(stage: stage)
                    .sheet(item: $controller.sheet) { sheet in SheetContent(sheet: sheet) }
            }
        }
        .fullScreenCover(isPresented: $sharing.liveShown) {
            SharingLiveScreen()
        }
        .sheet(item: homeSheet) { sheet in SheetContent(sheet: sheet) }
        .tint(SporaColor.primary)
    }

    private var makingShare: Binding<Bool> {
        Binding(get: { controller.flow != nil }, set: { if !$0 { controller.dismissFlow() } })
    }

    /// The sheet, unless a full-screen cover is up to present it itself.
    private var homeSheet: Binding<AppController.Sheet?> {
        Binding(get: { controller.flow == nil ? controller.sheet : nil },
                set: { controller.sheet = $0 })
    }
}

/// The sheet the controller asks for, at the height of what it holds.
struct SheetContent: View {
    @EnvironmentObject var controller: AppController
    @EnvironmentObject var service: ServiceController
    let sheet: AppController.Sheet

    var body: some View {
        FittedSheet {
            switch sheet {
            case .saveConnection(let prefill): SaveConnectionSheet(prefillURL: prefill)
            case .relayEditor(let index):
                RelayEditorSheet(index: index, current: index.flatMap { service.relaySettings.own[safe: $0] })
            case .removeRelay(let index): RemoveRelaySheet(index: index)
            case .telemetryRequired: TelemetryRequiredSheet()
            case .privacyNotice: PrivacyNoticeSheet()
            case .vpnPermission(let useId): VPNPermissionSheet(useId: useId)
            case .feedback: FeedbackSheet()
            case .approveExtension: EmptyView() // the Mac's system extension
            }
        }
        // What Spora collects is read before anything else happens
        .interactiveDismissDisabled(sheet == .privacyNotice)
    }
}

/// A sheet as tall as its content (scrolling when that is taller than the
/// screen), on the card surface.
struct FittedSheet<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var height: CGFloat = 420

    var body: some View {
        ScrollView {
            content()
                .background(GeometryReader { geo in
                    Color.clear.preference(key: HeightKey.self, value: geo.size.height)
                })
        }
        .scrollBounceBehaviorBasedOnSize()
        .onPreferenceChange(HeightKey.self) { if $0 > 0 { height = $0 } }
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .background(SporaColor.surfaceCard.ignoresSafeArea())
    }
}

private struct HeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private extension View {
    /// No rubber band on a sheet that fits (iOS 16.4 and later).
    @ViewBuilder func scrollBounceBehaviorBasedOnSize() -> some View {
        if #available(iOS 16.4, *) { scrollBounceBehavior(.basedOnSize) } else { self }
    }
}

/// The back control every pushed screen starts with: the design's quiet
/// micro-label, not a navigation bar.
struct BackButton: View {
    @Environment(\.dismiss) private var dismiss
    var action: (() -> Void)? = nil

    var body: some View {
        Button { if let action { action() } else { dismiss() } } label: {
            HStack(spacing: 6) {
                SporaIcon(.chevronLeft, size: 12).foregroundStyle(SporaColor.textMuted)
                MicroLabel(L("nav_back"))
            }
            .frame(minHeight: 44, alignment: .leading)
            .padding(.trailing, 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("settings_back"))
    }
}

/// A pushed screen's frame: BACK, then the content, scrolling, on the app's
/// background.
struct Screen<Content: View>: View {
    var back: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                BackButton(action: back)
                content()
            }
            .padding(EdgeInsets(top: 4, leading: 20, bottom: 28, trailing: 20))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(SporaColor.surfaceBg.ignoresSafeArea())
    }
}

/// With the navigation bar hidden, UIKit turns the swipe back off: it is
/// turned on again for every stack deeper than its root.
extension UINavigationController: UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}
