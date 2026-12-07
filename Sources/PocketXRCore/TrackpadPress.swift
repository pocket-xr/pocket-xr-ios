import Foundation

/// 0.2.1: what a one-finger press on the phone's trackpad that is held past the long-press time does when it lifts.
/// iOS gives such a press to the long-press recogniser, which makes the tap recogniser fail; before 0.2.1 a press
/// not on a window's bar then did nothing, so a slow tap (over 0.25 s) was a lost click (tester, iPad Pro, 7 Dec
/// 2026: "sometimes I can't click anything"). Now a press that did not move the pointer clicks when it lifts; one
/// that picked a window up by its bar clicks only when short, so holding a bar still never presses its keys.
public enum TrackpadPress {
    /// The long-press time: a press held this long may pick a window up by its bar.
    public static let pickUpS = 0.25
    /// A press on a bar that lifts sooner than this, without moving, was a tap on the bar's keys.
    public static let barTapMaxS = 0.5

    /// [heldS]: from touch down to lift; [moved]: the one-finger pan began (the pointer or window moved);
    /// [pickedWindow]: the press picked a window up by its bar.
    public static func clicks(heldS: Double, moved: Bool, pickedWindow: Bool) -> Bool {
        if moved { return false }
        if pickedWindow { return heldS < barTapMaxS }
        return true
    }
}
