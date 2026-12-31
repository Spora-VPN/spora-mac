import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SporaDesign

/// What Spora collects and what it is for, said once before the user first
/// shares or connects (App Review's rule for VPN apps), and kept in Settings ›
/// Privacy with the link to the privacy policy. It restates spora.to's
/// privacy policy, which is the source of truth: change the two together,
/// and never promise here more than the policy does.
enum PrivacyNotice {
    /// The notice the user last went past. Raise `version` when the notice
    /// says something materially new, and everyone sees it once more.
    private static let seenKey = "spora.privacyNotice.seen"
    static let version = 1

    static var seen: Bool { UserDefaults.standard.integer(forKey: seenKey) >= version }

    static func markSeen() { UserDefaults.standard.set(version, forKey: seenKey) }

    /// The harness: the notice is owed again, as on a first run.
    static func forget() { UserDefaults.standard.removeObject(forKey: seenKey) }

    /// spora.to's privacy policy in the language the app is shown in.
    static var policyURL: URL {
        let shown = Bundle.main.preferredLocalizations.first ?? "en"
        let lang = ["ru", "be", "es", "ar"].first { shown.hasPrefix($0) } ?? "en"
        return URL(string: "https://spora.to/\(lang)/privacy/")!
    }

    /// Opens the policy in the browser.
    static func openPolicy() {
#if os(macOS)
        NSWorkspace.shared.open(policyURL)
#else
        UIApplication.shared.open(policyURL)
#endif
    }

    /// Each point: its name, then what it says.
    static let points: [(title: String, body: String)] = [
        ("privacy_registration_title", "privacy_registration_body"),
        ("privacy_relay_logs_title", "privacy_relay_logs_body"),
        ("privacy_telemetry_title", "privacy_telemetry_body"),
        ("privacy_local_title", "privacy_local_body"),
        ("privacy_never_title", "privacy_never_body"),
    ]
}

/// The points of the notice, each a paragraph led by its name in bold (as the
/// policy's own paragraphs are).
struct PrivacyNoticePoints: View {
    /// Body size (the settings page) rather than the sheet's small type.
    var large = false

    var body: some View {
        // The faces by name, as SporaFont addresses them: a weight asked of
        // the regular face is not reliably the semibold one
        let size: CGFloat = large ? 13.5 : 12
        VStack(alignment: .leading, spacing: large ? 12 : 8) {
            ForEach(PrivacyNotice.points, id: \.title) { point in
                (Text(L(point.title)).font(SporaFont.sans(size, .semibold)).foregroundColor(SporaColor.textPrimary)
                    + Text(" " + L(point.body)).font(SporaFont.sans(size)).foregroundColor(SporaColor.textMuted))
                    .lineSpacing(SporaScript.isArabic ? 0.5 : large ? 3.5 : 2.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The notice before the first share or connect (and at the first launch).
/// CONTINUE goes on with whatever the user set out to do.
struct PrivacyNoticeSheet: View {
    @EnvironmentObject var controller: AppController

    var body: some View {
        // Wide enough that the longest language fits the window unscrolled
        SheetBody(width: 560) {
            MicroLabel(L("privacy_notice_header"))
            Text(L("privacy_notice_title")).sporaType(.display).foregroundStyle(SporaColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            PrivacyNoticePoints()
                .padding(.top, 12)
            VStack(spacing: 2) {
                SporaButton(L("privacy_notice_continue"), variant: .primary) {
                    controller.acknowledgePrivacyNotice()
                }
                SporaButton(L("privacy_policy_read"), variant: .text) {
                    PrivacyNotice.openPolicy()
                }
            }
            .padding(.top, 18)
        }
    }
}

/// Settings › Privacy: the notice, and the way to the whole policy.
struct PrivacySettingsPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PrivacyNoticePoints(large: true)
            Button(action: PrivacyNotice.openPolicy) {
                HStack(spacing: 14) {
                    SporaIcon(.document, size: 20).foregroundStyle(SporaColor.textPrimary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("privacy_policy_label")).font(SporaFont.sans(13.5, .semibold))
                            .foregroundStyle(SporaColor.textPrimary)
                        Text(PrivacyNotice.policyURL.absoluteString.replacingOccurrences(of: "https://", with: ""))
                            .sporaType(.data).foregroundStyle(SporaColor.textMuted)
                            .leftToRightValue()
                    }
                    Spacer(minLength: 0)
                    SporaIcon(.external, size: 16).foregroundStyle(SporaColor.textMuted)
                }
                .padding(.leading, 16).padding(.trailing, 12).padding(.vertical, 13)
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                .sporaCard()
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityHint(L("privacy_policy_hint"))
            .padding(.top, 22)
        }
    }
}
