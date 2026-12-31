import SwiftUI
import SporaKit
import SporaDesign

/// A saved connection (the use side): its state, the switch, its details,
/// and delete.
struct UseDetailScreen: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var controller: AppController
    @Environment(\.dismiss) private var dismiss
    let id: String

    private var selection: Selection { Selection(id: id, role: .use) }
    private var state: DisplayState { model.useState(id) }
    private var use: UseConnection? { model.uses.first { $0.id == id } }
    private var name: String { use?.label ?? "" }
    private var isOn: Bool { state == .active || state == .pending }

    var body: some View {
        Screen {
            header.padding(.top, 14)
            Text(name).sporaType(.displayLarge).foregroundStyle(SporaColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            if case .error = state {
                RetryRow { controller.retry(selection) }.padding(.top, 12)
            }
            VStack(alignment: .leading, spacing: 14) {
                ToggleRow(on: isOn,
                          title: L(isOn ? "use_connected_title" : "use_off_title"),
                          message: isOn ? Lf("use_connected_body", quoted(name)) : L("use_off_body")) {
                    controller.toggleUse(id)
                }
                if state == .active {
                    LiveActivityStrip(selection: selection, bars: 76)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .sporaCard()
            .padding(.top, 22)

            MicroLabel(L("label_details")).padding(.top, 26).padding(.bottom, 10)
            VStack(spacing: 0) {
                DetailRow(label: L("label_link")) {
                    LinkValue(url: use?.url ?? "")
                }
                Divider().overlay(SporaColor.borderDivider)
                DetailRow(label: L("label_created")) {
                    Text(Fmt.date(use?.createdAt ?? .distantPast)).sporaType(.date)
                        .foregroundStyle(SporaColor.textPrimary)
                }
            }
            .sporaCard()

            DeleteFooter(enabled: !isOn, label: L("use_delete"), hint: isOn ? L("use_delete_hint") : nil) {
                controller.select(id)
                controller.deleteSelected()
                dismiss()
            }
            .padding(.top, 30)
        }
        .onAppear { controller.select(id) }
    }

    @ViewBuilder private var header: some View {
        switch state {
        case .active:
            DetailStatus(dot: .active, text: "↓ " + L("st_connected"), color: SporaColor.successText,
                         since: model.useConnectedAt)
        case .pending:
            DetailStatus(dot: .pending, text: "↓ " + Lf("st_connecting_via", quoted(upper(name))),
                         color: SporaColor.pendingText)
        case .error(let e):
            DetailStatus(dot: .error, text: L(e.messageKey), color: SporaColor.error, mono: false)
        default:
            DetailStatus(dot: nil, text: L("st_inactive"), color: SporaColor.textMuted)
        }
    }
}

/// A saved share that is not running: turn it on (which opens the sharing
/// screen), send its link again, or delete it.
struct ShareDetailScreen: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var controller: AppController
    @Environment(\.dismiss) private var dismiss
    let id: String

    private var selection: Selection { Selection(id: id, role: .share) }
    private var state: DisplayState { model.shareState(id) }
    private var share: ShareConnection? { model.shares.first { $0.id == id } }
    private var name: String { share?.label ?? "" }
    private var url: String? { model.shareURL(id) }
    private var isOn: Bool { state == .active || state == .pending }

    var body: some View {
        Screen {
            header.padding(.top, 14)
            Text(name).sporaType(.displayLarge).foregroundStyle(SporaColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            if case .error(let error) = state {
                RetryRow(title: L(error == .shareLinkLost ? "share_new_link" : "retry")) {
                    controller.retry(selection)
                }
                .padding(.top, 12)
            }
            VStack(alignment: .leading, spacing: 0) {
                ToggleRow(on: isOn,
                          title: L(isOn ? "share_toggle_on_title" : "share_toggle_off_title"),
                          message: L(isOn ? "share_toggle_on_body" : "share_toggle_off_body")) {
                    controller.toggleShare(id)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .sporaCard()
            .padding(.top, 22)
            ForegroundNote(title: L("ios_share_foreground_title"), message: L("ios_share_foreground_body"))
                .padding(.top, 10)

            MicroLabel(L("label_details")).padding(.top, 26).padding(.bottom, 10)
            VStack(spacing: 0) {
                DetailRow(label: L("label_link")) { LinkValue(url: url ?? "spora.to/s/··········") }
                Divider().overlay(SporaColor.borderDivider)
                DetailRow(label: L("label_created")) {
                    Text(Fmt.date(share?.createdAt ?? .distantPast)).sporaType(.date)
                        .foregroundStyle(SporaColor.textPrimary)
                }
            }
            .sporaCard()
            if let url, let link = URL(string: url) {
                ShareLink(item: link) {
                    HStack(spacing: 8) {
                        SporaIcon(.upload, size: 14).foregroundStyle(SporaColor.textPrimary)
                        MicroLabel(L("share_share_again"), color: SporaColor.textPrimary)
                    }
                    .frame(minHeight: 44)
                }
                .padding(.top, 8)
            }

            DeleteFooter(enabled: !isOn, label: L("share_delete"), hint: isOn ? L("share_delete_hint") : nil) {
                controller.select(id)
                controller.deleteSelected()
                dismiss()
            }
            .padding(.top, 22)
        }
        .onAppear { controller.select(id) }
    }

    @ViewBuilder private var header: some View {
        switch state {
        case .active:
            DetailStatus(dot: .active, text: "↑ " + L("st_sharing"), color: SporaColor.successText,
                         since: model.activeShares[id]?.startedAt)
        case .pending:
            DetailStatus(dot: .pending, text: "↑ " + L("st_starting"), color: SporaColor.pendingText)
        case .error(let e):
            DetailStatus(dot: .error, text: L(e.messageKey), color: SporaColor.error, mono: false)
        default:
            DetailStatus(dot: nil, text: L("st_inactive"), color: SporaColor.textMuted)
        }
    }
}

// MARK: - Pieces

/// The switch with what it does beside it.
struct ToggleRow: View {
    let on: Bool
    let title: String
    let message: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(SporaFont.sans(15, .semibold)).foregroundStyle(SporaColor.textPrimary)
                Text(message).sporaType(.bodySmall).foregroundStyle(SporaColor.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            SporaToggle(on: on, accessibilityLabel: title, action: action)
        }
    }
}

struct DetailRow<Trailing: View>: View {
    let label: String
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            MicroLabel(label)
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 46)
    }
}

/// A link, shortened in the middle, with copy.
struct LinkValue: View {
    @EnvironmentObject var controller: AppController
    let url: String

    var body: some View {
        Button { controller.copy(url) } label: {
            HStack(spacing: 8) {
                Text(url.replacingOccurrences(of: "https://", with: ""))
                    .sporaType(.data).foregroundStyle(SporaColor.textPrimary)
                    .lineLimit(1).truncationMode(.middle)
                    .leftToRightValue()
                SporaIcon(.copy, size: 14).foregroundStyle(SporaColor.textMuted)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("copy_link"))
    }
}

/// What every sharing screen on iPhone says: it works while Spora is open.
struct ForegroundNote: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(SporaFont.sans(14, .semibold)).foregroundStyle(SporaColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(message).sporaType(.bodySmall).foregroundStyle(SporaColor.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SporaColor.sage100.opacity(0.45), in: RoundedRectangle(cornerRadius: SporaMetrics.radiusCard))
        .overlay(
            RoundedRectangle(cornerRadius: SporaMetrics.radiusCard)
                .strokeBorder(SporaColor.borderStrong, style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
        )
    }
}
