import SwiftUI
import SporaKit
import SporaDesign

/// The home screen: one list, no tabs. The status of what runs now, the
/// connections (what a phone is mostly for), the shares, and the two ways
/// to add one. Empty, it is the two actions alone.
struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var controller: AppController
    @EnvironmentObject var sharing: ForegroundSharing
    let open: (Route) -> Void

    private var isEmpty: Bool { model.shares.isEmpty && model.uses.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                if let seconds = sharing.resumedAfter {
                    ResumedBanner(seconds: seconds) { sharing.resumedAfter = nil }
                        .padding(.top, 14)
                }
                if let error = model.unattributedUseError {
                    UnattributedErrorBanner(error: error).padding(.top, 14)
                }
                if isEmpty { emptyContent } else { lists }
            }
            .padding(EdgeInsets(top: 10, leading: 20, bottom: 28, trailing: 20))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(SporaColor.surfaceBg.ignoresSafeArea())
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                SporaLockup(markHeight: 22)
                Spacer()
                Button { controller.openSettings() } label: {
                    SporaIcon(.settings, size: 20).foregroundStyle(SporaColor.textPrimary)
                        .frame(width: 44, height: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("settings_title_page"))
            }
            HomeStatus().padding(.top, 6)
        }
    }

    // MARK: - Empty

    private var emptyContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("empty_title"))
                .sporaType(.display).foregroundStyle(SporaColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 44)
            Text(L("empty_body"))
                .sporaType(.body).foregroundStyle(SporaColor.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            ActionCard(eyebrow: L("card_use_eyebrow"), title: L("card_use_title"),
                       subtitle: L("card_use_subtitle"), action: controller.beginConnect)
                .padding(.top, 28)
            ActionCard(eyebrow: L("card_share_eyebrow"), title: L("card_share_title"),
                       subtitle: L("ios_card_share_subtitle"), variant: .secondary,
                       action: controller.beginCreateShare)
                .padding(.top, 14)
        }
    }

    // MARK: - Lists

    private var lists: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !model.uses.isEmpty {
                MicroLabel(L("section_connections")).padding(.top, 26).padding(.bottom, 10)
                VStack(spacing: 9) {
                    ForEach(model.uses) { use in
                        ConnectionRow(name: use.label, role: .use, state: model.useState(use.id),
                                      since: model.useActiveId == use.id ? model.useConnectedAt : nil,
                                      open: { controller.select(use.id); open(.use(use.id)) },
                                      toggle: { controller.toggleUse(use.id) })
                    }
                }
            }
            if !model.shares.isEmpty {
                MicroLabel(L("section_my_shares")).padding(.top, 26).padding(.bottom, 10)
                VStack(spacing: 9) {
                    ForEach(model.shares) { share in
                        ConnectionRow(name: share.label, role: .share, state: model.shareState(share.id),
                                      since: model.activeShares[share.id]?.startedAt,
                                      open: { openShare(share.id) },
                                      toggle: { controller.toggleShare(share.id) })
                    }
                }
            }
            VStack(spacing: 10) {
                ActionCard(eyebrow: L("card_use_eyebrow"), title: L("card_use_title"),
                           variant: .secondary, action: controller.beginConnect)
                ActionCard(eyebrow: L("card_share_eyebrow"), title: L("card_share_title"),
                           variant: .secondary, action: controller.beginCreateShare)
            }
            .padding(.top, 28)
        }
    }

    /// A share that runs opens on the sharing screen, any other on its page.
    private func openShare(_ id: String) {
        controller.select(id)
        if model.activeShares[id] != nil { sharing.liveShown = true } else { open(.share(id)) }
    }
}

/// What runs now, under the wordmark: the connection, then the sharing (both
/// lines when both run), or OFFLINE.
struct HomeStatus: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let status = model.aggregateStatus
        VStack(alignment: .leading, spacing: 5) {
            switch status.down {
            case .connected(let label):
                StatusLine(dot: .active, text: "↓ " + Lf("st_connected_to", isolated(upper(label))),
                           color: SporaColor.successText)
            case .connecting(let label):
                StatusLine(dot: .pending, text: "↓ " + Lf("st_connecting_via", quoted(upper(label))),
                           color: SporaColor.pendingText)
            case .none: EmptyView()
            }
            switch status.up {
            case .sharing:
                StatusLine(dot: .active, text: "↑ " + L("st_sharing_keep_open"), color: SporaColor.successText)
            case .starting:
                StatusLine(dot: .pending, text: "↑ " + L("st_starting"), color: SporaColor.pendingText)
            case .none: EmptyView()
            }
            if status.down == nil && status.up == nil {
                StatusLine(dot: nil, text: L("status_offline"), color: SporaColor.textMuted)
            }
        }
    }
}

/// One connection or share in the home list: its name and state, the switch
/// that turns it on, and the row itself opening its page.
struct ConnectionRow: View {
    let name: String
    let role: Role
    let state: DisplayState
    let since: Date?
    let open: () -> Void
    let toggle: () -> Void

    private var isOn: Bool { state == .active || state == .pending }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(name).sporaType(.name).foregroundStyle(SporaColor.textPrimary)
                        .lineLimit(1)
                    statusLine
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            SporaToggle(on: isOn, accessibilityLabel: name, action: toggle)
        }
        .padding(.leading, 16).padding(.trailing, 14).padding(.vertical, 14)
        .frame(minHeight: 64)
        .sporaCard()
    }

    @ViewBuilder private var statusLine: some View {
        switch state {
        case .active:
            HStack(spacing: 8) {
                StatusLine(dot: .active, text: role.arrow + " " + L(role == .share ? "st_sharing" : "st_connected"),
                           color: SporaColor.successText)
                if let since {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(Fmt.elapsed(since: since, now: ctx.date))
                            .sporaType(.data).foregroundStyle(SporaColor.textMuted)
                    }
                }
            }
        case .pending:
            StatusLine(dot: .pending, text: role.arrow + " " + L(role == .share ? "st_starting" : "st_connecting"),
                       color: SporaColor.pendingText)
        case .error(let error):
            StatusLine(dot: .error, text: L(error.messageKey), color: SporaColor.error, mono: false)
        default:
            StatusLine(dot: nil, text: L("st_inactive"), color: SporaColor.textMuted)
        }
    }
}

/// Back from the background with shares that were paused: said once, on the
/// home screen.
struct ResumedBanner: View {
    let seconds: TimeInterval
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                StatusLine(dot: .active, text: "↑ " + L("ios_resumed_title"), color: SporaColor.successText)
                Text(Lf("ios_resumed_body", Self.duration(seconds)))
                    .sporaType(.bodySmall).foregroundStyle(SporaColor.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(action: close) { MicroLabel(L("banner_dismiss")) }
                .buttonStyle(.plain)
                .frame(minWidth: 44, minHeight: 32, alignment: .topTrailing)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .sporaCard()
    }

    /// "7 minutes", "1 hour, 5 minutes": in the app's language.
    static func duration(_ seconds: TimeInterval) -> String {
        let f = DateComponentsFormatter()
        f.unitsStyle = .full
        f.maximumUnitCount = 2
        f.allowedUnits = seconds < 60 ? [.second] : [.hour, .minute]
        var calendar = Calendar.current
        calendar.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        f.calendar = calendar
        return f.string(from: seconds) ?? ""
    }
}
