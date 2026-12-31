import SwiftUI
import SporaKit
import SporaDesign

/// Making a share: the wait, then the link to send, with the one thing that
/// is different on iPhone said before the link leaves: sharing works while
/// Spora is open.
struct NewShareScreen: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var controller: AppController
    let stage: AppController.CreateStage
    @State private var name = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                switch stage {
                case .making: busy(error: nil)
                case .failed(let error): busy(error: error)
                case .ready(let draft): ready(draft)
                }
            }
            .padding(EdgeInsets(top: 24, leading: 20, bottom: 28, trailing: 20))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(SporaColor.surfaceBg.ignoresSafeArea())
    }

    private func busy(error: SporaError?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MicroLabel(L(controller.isRemaking ? "new_link_busy_eyebrow" : "busy_eyebrow"))
            if let error {
                DetailStatus(dot: .error, text: L(error.messageKey), color: SporaColor.error, mono: false)
                    .padding(.top, 20)
            } else {
                DetailStatus(dot: .pending, text: "↑ " + L("busy_status"), color: SporaColor.pendingText)
                    .padding(.top, 20)
            }
            Text(L(error == nil ? "busy_title" : "make_failed_title"))
                .sporaType(.display).foregroundStyle(SporaColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            if error == nil {
                Text(L("busy_body")).sporaType(.body).foregroundStyle(SporaColor.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
            linkCard("spora.to/s/··········").opacity(0.55).padding(.top, 22)
            VStack(spacing: 2) {
                if let error {
                    SporaButton(L("retry"), variant: .primary) { controller.retryCreateShare() }
                    if error.opensRelaySettings {
                        SporaButton(L("action_open_settings"), variant: .text) {
                            controller.dismissFlow()
                            controller.openRelaySettings()
                        }
                    }
                }
                SporaButton(L("cancel"), variant: .text) { controller.cancelCreateShare() }
            }
            .padding(.top, 20)
        }
    }

    private func ready(_ draft: AppController.ShareDraft) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MicroLabel(L(draft.isNew ? "new_share_eyebrow" : "new_link_eyebrow"))
            DetailStatus(dot: .active, text: "↑ " + L("st_sharing"), color: SporaColor.successText,
                         since: model.activeShares[draft.id]?.startedAt)
                .padding(.top, 20)
            Text(model.label(draft.id) ?? "").sporaType(.displayLarge)
                .foregroundStyle(SporaColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            Button { controller.copy(draft.url) } label: { linkCard(draft.url) }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel(L("copy_link"))
                .padding(.top, 20)
            if draft.isNew {
                InputField(label: L("name_label"), placeholder: L("name_placeholder"),
                           text: $name, helper: L("name_helper"))
                    .padding(.top, 24)
                    .onChange(of: name) { new in
                        if !new.trimmingCharacters(in: .whitespaces).isEmpty {
                            controller.rename(shareId: draft.id, to: new)
                        }
                    }
            }
            ForegroundNote(title: L("ios_share_foreground_title"), message: L("ios_share_foreground_body"))
                .padding(.top, 24)
            VStack(spacing: 2) {
                if let link = URL(string: draft.url) {
                    // The system's share sheet: Messages, a messenger, AirDrop
                    ShareLink(item: link) { ActionLabel(title: L("send_link")) }
                        .buttonStyle(PressableButtonStyle())
                }
                SporaButton(L("copy_link"), variant: .text) { controller.copy(draft.url) }
                SporaButton(L("done"), variant: .text) { controller.dismissFlow() }
            }
            .padding(.top, 22)
        }
    }

    private func linkCard(_ url: String) -> some View {
        HStack {
            Text(url.replacingOccurrences(of: "https://", with: ""))
                .font(SporaFont.mono(15, .medium)).foregroundStyle(SporaColor.textPrimary)
                .lineLimit(1).truncationMode(.middle)
                .leftToRightValue()
            Spacer()
            SporaIcon(.copy, size: 16).foregroundStyle(SporaColor.textMuted)
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .sporaCard()
    }
}

/// `SporaButton`'s action look, for a control that is not a `Button`
/// (`ShareLink`).
struct ActionLabel: View {
    let title: String

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(SporaFont.sans(15, .semibold)).tracking(SporaScript.tracking(0.8))
            Spacer(minLength: 0)
            SporaIcon(.arrowRight, size: 18)
        }
        .foregroundStyle(SporaColor.onActionTitle)
        .padding(.vertical, 17).padding(.horizontal, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SporaColor.action, in: RoundedRectangle(cornerRadius: SporaMetrics.radiusHero))
        .contentShape(RoundedRectangle(cornerRadius: SporaMetrics.radiusHero))
    }
}

/// Sharing, on the whole screen: who it is for, for how long, the traffic,
/// and what keeps it going. STOP SHARING ends every share that runs; DIM THE
/// SCREEN turns it dark for a long session.
struct SharingLiveScreen: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var controller: AppController
    @EnvironmentObject var sharing: ForegroundSharing

    private var running: [ShareConnection] {
        model.shares.filter { model.activeShares[$0.id] != nil || model.startingShares.contains($0.id) }
    }
    private var since: Date? { running.compactMap { model.activeShares[$0.id]?.startedAt }.min() }
    private var starting: Bool { model.activeShares.isEmpty }

    var body: some View {
        ZStack {
            lit
            if sharing.dimmed { dimmed.transition(.opacity) }
        }
        .animation(SporaMotion.easeStandard, value: sharing.dimmed)
        .statusBarHidden(sharing.dimmed)
        .persistentSystemOverlays(sharing.dimmed ? .hidden : .automatic)
    }

    private var lit: some View {
        VStack(alignment: .leading, spacing: 0) {
            BackButton { sharing.liveShown = false }
            if starting {
                StatusLine(dot: .pending, text: "↑ " + L("st_starting"), color: SporaColor.pendingText)
                    .padding(.top, 14)
            } else {
                StatusLine(dot: .active, text: "↑ " + L("st_sharing_keep_open"), color: SporaColor.successText)
                    .padding(.top, 14)
            }
            Text(listed(running.map(\.label)))
                .sporaType(.displayLarge).foregroundStyle(SporaColor.textPrimary)
                .lineLimit(3).minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
            if let since {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(Fmt.elapsed(since: since, now: ctx.date))
                        .font(SporaFont.mono(34, .medium)).monospacedDigit()
                        .foregroundStyle(SporaColor.textPrimary)
                }
                .padding(.top, 26)
                MicroLabel(L("label_sharing_for")).padding(.top, 4)
            }
            if let first = running.first(where: { model.activeShares[$0.id] != nil }) {
                LiveActivityStrip(selection: Selection(id: first.id, role: .share), bars: 84)
                    .padding(.top, 22)
            }
            Spacer(minLength: 20)
            ForegroundNote(title: L("ios_live_card_title"), message: L("ios_live_card_body"))
            VStack(spacing: 2) {
                SporaButton(L("stop_sharing"), variant: .primary, trailingArrow: false) {
                    controller.stopAllShares()
                }
                SporaButton(L("dim_screen"), variant: .text) { sharing.setDimmed(true) }
            }
            .padding(.top, 16)
        }
        .padding(EdgeInsets(top: 4, leading: 20, bottom: 12, trailing: 20))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SporaColor.surfaceBg.ignoresSafeArea())
    }

    /// Dark and nearly empty: that sharing goes on, for how long, and how
    /// to get the screen back.
    private var dimmed: some View {
        VStack(spacing: 14) {
            Spacer()
            HStack(spacing: 8) {
                Text("↑ " + L("st_sharing")).sporaType(.status)
                if let since {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        // Digits set no direction: the mark keeps the dot
                        // between the two in Arabic.
                        Text((SporaScript.isArabic ? "\u{200F}" : "") + "· "
                             + Fmt.elapsed(since: since, now: ctx.date)).sporaType(.status)
                    }
                }
            }
            .foregroundStyle(SporaColor.textOnDarkMuted)
            Spacer()
            Text(L("dim_wake")).sporaType(.micro)
                .foregroundStyle(SporaColor.textOnDarkMuted.opacity(0.7))
                .padding(.bottom, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SporaColor.pine900.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture { sharing.setDimmed(false) }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(L("dim_wake"))
    }
}
