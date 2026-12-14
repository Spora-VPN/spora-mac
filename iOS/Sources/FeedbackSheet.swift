import SwiftUI
import MessageUI
import SporaKit
import SporaDesign

/// Send feedback (the Mac's `FeedbackSheet`, Android's `FeedbackModal`): a
/// subject and a message, sent with a diagnostic report. With a mail account
/// on the phone it opens as a message to support, the report attached;
/// without one, or by choice, it goes to the share sheet, and the hand-off
/// gives the address. Nothing reaches Spora until the user sends it.
struct FeedbackSheet: View {
    @EnvironmentObject var controller: AppController
    @State private var subject = ""
    @State private var message = ""
    @State private var preparing = false
    /// The report written for this message, reused for a second send.
    @State private var report: URL?
    /// Once the share sheet has been shown: whether the report went with it.
    @State private var handedOff: Bool?
    @State private var presenting: Channel?

    private enum Channel: String, Identifiable {
        case mail, share
        var id: String { rawValue }
    }

    private var canMail: Bool { MFMailComposeViewController.canSendMail() }

    var body: some View {
        SheetBody {
            if let handedOff {
                handoff(reportAttached: handedOff)
            } else {
                form
            }
        }
        .sheet(item: $presenting) { channel in
            switch channel {
            case .mail:
                MailComposer(subject: trimmedSubject, message: trimmedMessage, report: report) { sent in
                    presenting = nil
                    // Sent or left in the outbox: Mail has it now
                    if sent { controller.sheet = nil }
                }
                .ignoresSafeArea()
            case .share:
                ShareSheet(subject: trimmedSubject, message: trimmedMessage, report: report) {
                    presenting = nil
                    handedOff = report != nil
                }
                .ignoresSafeArea()
            }
        }
    }

    private var trimmedSubject: String { subject.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedMessage: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            MicroLabel(L("feedback_modal_header"))
            Text(L("feedback_modal_title")).sporaType(.display).foregroundStyle(SporaColor.textPrimary)
                .padding(.top, 8)
            Text(L("feedback_modal_hint")).sporaType(.body).foregroundStyle(SporaColor.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            Text(L("feedback_modal_report_note")).sporaType(.bodySmall).foregroundStyle(SporaColor.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            InputField(label: L("feedback_subject_label"), placeholder: L("feedback_subject_placeholder"),
                       text: $subject)
                .padding(.top, 20)
            InputField(label: L("feedback_message_label"), placeholder: L("feedback_message_placeholder"),
                       text: $message, multiline: true)
                .padding(.top, 20)
            VStack(spacing: 2) {
                SporaButton(L(preparing ? "feedback_preparing" : "feedback_send"), variant: .primary) {
                    send(canMail ? .mail : .share)
                }
                .disabled(preparing)
                if canMail {
                    SporaButton(L("feedback_send_other"), variant: .text) { send(.share) }
                        .disabled(preparing)
                }
                SporaButton(L("cancel"), variant: .text) { controller.sheet = nil }
            }
            .padding(.top, 24)
        }
    }

    // After the share sheet: nothing has reached us yet, and the copy says so.
    private func handoff(reportAttached: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MicroLabel(L("feedback_modal_header"))
            Text(L("feedback_handoff_title")).sporaType(.display).foregroundStyle(SporaColor.textPrimary)
                .padding(.top, 8)
            Text(L("feedback_handoff_message")).sporaType(.body).foregroundStyle(SporaColor.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            if !reportAttached {
                StatusLine(dot: .error, text: L("feedback_no_report"), color: SporaColor.error, mono: false)
                    .padding(.top, 10)
            }
            DataField(label: L("feedback_support_address_label"), value: BugReport.supportAddress)
                .padding(.top, 20)
            VStack(spacing: 2) {
                SporaButton(L("done"), variant: .primary) { controller.sheet = nil }
                SporaButton(L("feedback_send_again"), variant: .text) { send(.share) }
            }
            .padding(.top, 24)
        }
    }

    // Also from the hand-off: a user who closed the share sheet can pick an
    // app again without retyping anything.
    private func send(_ channel: Channel) {
        guard !preparing else { return }
        preparing = true
        let note = "\(trimmedSubject)\n\n\(trimmedMessage)"
        Task {
            let existing = report.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
            if let existing {
                report = existing
            } else {
                report = await BugReport.prepare(note: note)
            }
            preparing = false
            presenting = channel
        }
    }
}

/// Mail's compose sheet, addressed to support, the report attached.
private struct MailComposer: UIViewControllerRepresentable {
    let subject: String
    let message: String
    let report: URL?
    /// Whether the message was sent or saved (not cancelled or failed).
    let onClose: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onClose: onClose) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = context.coordinator
        mail.setToRecipients([BugReport.supportAddress])
        mail.setSubject(subject)
        mail.setMessageBody(message, isHTML: false)
        if let report, let data = try? Data(contentsOf: report) {
            mail.addAttachmentData(data, mimeType: "application/zip", fileName: report.lastPathComponent)
        }
        return mail
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let onClose: (Bool) -> Void
        init(onClose: @escaping (Bool) -> Void) { self.onClose = onClose }

        func mailComposeController(_ controller: MFMailComposeViewController,
                                   didFinishWith result: MFMailComposeResult, error: Error?) {
            onClose(result == .sent || result == .saved)
        }
    }
}

/// The share sheet for the message and the report: any app may take them (a
/// messenger when mail is blocked).
private struct ShareSheet: UIViewControllerRepresentable {
    let subject: String
    let message: String
    let report: URL?
    let onClose: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        var items: [Any] = [SubjectedText(text: message.isEmpty ? subject : message, subject: subject)]
        if let report { items.append(report) }
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, _, _, _ in onClose() }
        return sheet
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Text that carries a subject for the apps that take one (Mail).
private final class SubjectedText: NSObject, UIActivityItemSource {
    let text: String
    let subject: String
    init(text: String, subject: String) {
        self.text = text
        self.subject = subject
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { text }
    func activityViewController(_ controller: UIActivityViewController,
                                itemForActivityType type: UIActivity.ActivityType?) -> Any? { text }
    func activityViewController(_ controller: UIActivityViewController,
                                subjectForActivityType type: UIActivity.ActivityType?) -> String { subject }
}
