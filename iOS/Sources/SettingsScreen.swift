import SwiftUI
import SporaKit
import SporaDesign

/// A settings page, pushed: the list, or one of its pages. The pages are the
/// Mac app's (`Settings.swift`, `PrivacyNotice.swift`).
struct SettingsScreen: View {
    @EnvironmentObject var controller: AppController
    @EnvironmentObject var service: ServiceController
    let page: SettingsPage

    var body: some View {
        Screen {
            Text(L(page.titleKey)).sporaType(.displayLarge).foregroundStyle(SporaColor.textPrimary)
                .padding(.top, 10)
            Group {
                switch page {
                case .list: list
                case .relays: RelaySettingsPage()
                case .telemetry: TelemetrySettingsPage()
                case .privacy: PrivacySettingsPage()
                }
            }
            .padding(.top, 20)
        }
        // The service's background work (renewals, uploads), re-read while
        // a page is open
        .task {
            while !Task.isCancelled {
                service.refresh()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 9) {
                SectionRow(icon: .relays, title: L("settings_relays_label"),
                           summary: relaysSummary, summaryIsError: !service.relaySettings.hasRelays) {
                    controller.pushSettings(.relays)
                }
                SectionRow(icon: .pulse, title: L("settings_telemetry_label"), summary: telemetrySummary) {
                    controller.pushSettings(.telemetry)
                }
                SectionRow(icon: .document, title: L("settings_privacy_label"),
                           summary: L("settings_privacy_summary")) {
                    controller.pushSettings(.privacy)
                }
                SectionRow(icon: .feedback, title: L("settings_feedback_label"),
                           summary: L("settings_feedback_summary")) {
                    controller.openFeedback()
                }
            }
            DataField(label: L("label_version"), value: ServiceController.appVersion)
                .padding(.top, 28)
        }
    }

    private var relaysSummary: String {
        let s = service.relaySettings
        if s.useSpora && s.own.isEmpty { return L("settings_relays_summary_spora") }
        if s.useSpora { return Lf("settings_relays_summary_spora_own", s.own.count) }
        if !s.own.isEmpty { return Lf("settings_relays_summary_own", s.own.count) }
        return L("settings_relays_summary_none")
    }

    private var telemetrySummary: String? {
        if let t = service.telemetry { return L(t.uploadEnabled ? "settings_telemetry_on" : "settings_telemetry_off") }
        if service.unavailable { return L("settings_telemetry_unavailable") }
        return nil
    }
}
