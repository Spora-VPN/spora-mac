import SwiftUI
import SporaKit
import SporaDesign

/// Before the first connect: iOS is about to ask whether Spora may add a VPN
/// configuration, a system prompt that says nothing of why. This says it
/// first, so the prompt is expected.
struct VPNPermissionSheet: View {
    @EnvironmentObject var controller: AppController
    let useId: String

    private let steps = ["vpn_guide_step_allow", "vpn_guide_step_confirm", "vpn_guide_step_connect"]

    var body: some View {
        SheetBody {
            MicroLabel(L("extension_approve_header"))
            Text(L("vpn_guide_title")).sporaType(.display).foregroundStyle(SporaColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            Text(L("vpn_guide_message")).sporaType(.body).foregroundStyle(SporaColor.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, key in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1)").font(SporaFont.mono(12, .medium))
                            .foregroundStyle(SporaColor.textMuted)
                        Text(L(key)).sporaType(.body).foregroundStyle(SporaColor.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.top, 18)
            VStack(spacing: 2) {
                SporaButton(L("privacy_notice_continue"), variant: .primary) {
                    controller.continueVPNPermission(useId: useId)
                }
                SporaButton(L("not_now"), variant: .text) { controller.sheet = nil }
            }
            .padding(.top, 22)
        }
    }
}
