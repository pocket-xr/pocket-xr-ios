import Foundation
import PocketXRCore

/// The glasses' own settings over their USB network (the Aura and the One family), with PocketXRCore's
/// SettingsControl, ported from the Steam Deck and used by the Mac: for head tracking, Spatial Anchor and Ultrawide
/// off and follow mode; for Steady mode, Ultrawide on and the glasses' Spatial Anchor, so the glasses hold one wide
/// canvas themselves.
///
/// iOS cannot read which glasses are plugged in (no USB access), so the model follows the sensor axes chosen in the
/// probe screen: the Aura, or the One family. Whether iOS brings up the USB network at all is untested
/// (docs/STATUS.md); without it this never starts, and Steady mode is drawn by the app alone, for glasses that hold
/// the picture themselves (the One series in Anchor mode, the VITURE Beast).
@MainActor
final class GlassesControl {
    static let shared = GlassesControl()

    private var control: SettingsControl?
    private var one = false
    private(set) var state = SettingsControl.State()
    var onState: ((SettingsControl.State) -> Void)?

    /// Starts once the glasses' sensor stream is up over their USB network (not the Simulator's test host).
    func startIfLinked(one: Bool) {
        guard control == nil, UserDefaults.standard.string(forKey: "PXRProbeHost") == nil else { return }
        let glasses = one ? Glasses(name: "XREAL One", family: .one, vendor: Glasses.xreal, product: 0x0437)
                          : Glasses(name: "XREAL Aura", family: .aura, vendor: Glasses.xreal, product: 0x043A)
        let c = SettingsControl(glasses: glasses) { s in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let ended = s.steadyNotKept > GlassesControl.shared.state.steadyNotKept
                    GlassesControl.shared.state = s
                    GlassesControl.shared.onState?(s)
                    // Android 1.6.29: the glasses restart in Ultrawide, so Steady mode ended; the app forgets it too.
                    if ended { SpaceController.shared.steadyNotKept() }
                }
            }
        }
        // PC VR's two eyes want 3D, and so does the Space since per-window depth (18 Dec 2026, Mike: Full SBS);
        // Desktop and Steady mode draw one flat picture and stay in 2D.
        c.want3D = { PcVrSession.wants3D || SpaceStereo.wanted }
        control = c
        self.one = one
        c.start()
        AppLog.line("glasses: control link started for the \(glasses.name)")
        // 18 Dec 2026, Mike's iPhone + Aura (build 18): Steady mode came back on at start before the link was up, so
        // nothing reached the glasses, the link then put them in 3DoF, and the Space was drawn held to the head. Steady
        // mode already on is sent to the glasses as soon as the link starts.
        if SpaceController.shared.steady {
            AppLog.line("glasses: Steady mode was on before the link: asking the glasses for it now")
            c.setSteady(true)
        }
        // 0.2.1 (Android 1.1.9, issue 31; the first iPhone report): the One's own Anchor mode turns the picture back a
        // second time, so its setup steps show by themselves the first time a One family pair is found.
        if GlassesSetup.showOnPlug(family: glasses.family, seen: UserDefaults.standard.bool(forKey: GlassesSetup.seenKey)),
           !AppModel.shared.glassesSetupCard {
            AppModel.shared.glassesSetupCard = true
            AppLog.line("glasses: setup card shown on the phone (Follow mode, not Anchor; Stabilizer off)")
        }
    }

    /// 0.1.1: the glasses turned out to be the other model (the axes switch, or gravity): the link starts again as it.
    func use(one: Bool) {
        guard let c = control, self.one != one else { return }
        c.stop()
        control = nil
        state = SettingsControl.State()
        AppLog.line("glasses: control link stopped, to start again as the \(one ? "XREAL One" : "XREAL Aura")")
        startIfLinked(one: one)
    }

    /// Steady mode in the glasses (Ultrawide and their Spatial Anchor). Nothing is sent without the control link.
    func setSteady(_ on: Bool) { control?.setSteady(on) }

    var linked: Bool { control != nil && state.link }

    /// Puts the glasses' settings right again (after PC VR asks for 3D or ends).
    func apply() { control?.apply() }
}

/// Whether the Space wants the glasses in 3D side by side (read on the glasses' settings thread).
enum SpaceStereo {
    nonisolated(unsafe) static var wanted = false
}
