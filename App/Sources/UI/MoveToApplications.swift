import SwiftUI
import AppKit
import SporaDesign

/// Where the app runs from. The direct build's tunnel is a system extension,
/// which macOS activates only for an app in /Applications: run from anywhere
/// else (most often straight from the disk image it came on) it shares but
/// never connects, and the connect's error would be the first to say so. So
/// the direct build looks at launch, and asks to be moved before anything else
/// (`AppController.offerMoveToApplications`).
enum AppLocation: Equatable {
    /// /Applications, or a folder in it.
    case applications
    /// A read-only volume under /Volumes: the disk image.
    case diskImage
    /// A copy Gatekeeper runs from a hidden place (App Translocation), which
    /// a signed disk image is spared. Where the original sits cannot be asked
    /// without private API, so there is nothing to show in Finder.
    case translocated
    /// Anywhere else: the Desktop, ~/Applications, a writable disk.
    case elsewhere

    static func of(_ app: URL) -> AppLocation {
        let path = app.standardizedFileURL.path
        if path.hasPrefix("/Applications/") { return .applications }
        if path.contains("/AppTranslocation/") { return .translocated }
        if path.hasPrefix("/Volumes/"),
           (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true {
            return .diskImage
        }
        return .elsewhere
    }

    static var current: AppLocation { of(Bundle.main.bundleURL) }

    /// For the log: never the path, which names the user's folders.
    var logName: String {
        switch self {
        case .applications: return "applications"
        case .diskImage: return "disk image"
        case .translocated: return "translocated"
        case .elsewhere: return "elsewhere"
        }
    }
}

/// The direct build, opened from anywhere but Applications: what to do, and
/// QUIT AND SHOW IN FINDER, which leaves the user at the app in Finder (on the
/// disk image, its window with the arrow to Applications). NOT NOW keeps it
/// running: sharing works from anywhere.
struct MoveToApplicationsSheet: View {
    @EnvironmentObject var controller: AppController
    let location: AppLocation

    var body: some View {
        SheetBody {
            MicroLabel(L("move_app_header"))
            Text(L("move_app_title")).sporaType(.display).foregroundStyle(SporaColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            Text(L(location == .diskImage ? "move_app_disk_image" : "move_app_elsewhere"))
                .sporaType(.body).foregroundStyle(SporaColor.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            VStack(spacing: 2) {
                SporaButton(L(location == .translocated ? "move_app_quit" : "move_app_show"), variant: .primary) {
                    controller.quitToMove(location)
                }
                SporaButton(L("not_now"), variant: .text) {
                    controller.sheet = nil
                }
            }
            .padding(.top, 24)
        }
    }
}
