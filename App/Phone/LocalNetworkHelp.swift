import SwiftUI
import UIKit

/// Shown while the glasses' link is up but iOS keeps Pocket XR off it: what to turn on, and the way there. On the
/// phone's screen as a card and in the Glasses setup check. It goes by itself once head tracking starts.
struct LocalNetworkHelp: View {
    /// The Screenshots workflow shows the card with this, as the Simulator has no Local Network setting.
    static let demo = UserDefaults.standard.bool(forKey: "PXRShowLocalNetwork")
    static let title = "Head tracking needs Local Network"

    /// Hides the card for this run; nil leaves the button out.
    var notNow: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(L(Self.title), systemImage: "network").font(.subheadline.bold()).foregroundStyle(Theme.ink)
            Text(L("Your glasses send head tracking over their cable as a small network. Open Settings and turn on Local Network for Pocket XR."))
                .font(.footnote).foregroundStyle(Theme.ink)
            Text(L("If it is already on, unplug the glasses and plug them in again."))
                .font(.footnote).foregroundStyle(Theme.ink2)
            HStack(spacing: 10) {
                PillButton(symbol: "gear", title: L("Open Settings"), prominent: true) {
                    AppLog.line("glasses: opening Settings for Local Network")
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                if let notNow { PillButton(symbol: nil, title: L("Not now"), action: notNow) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
