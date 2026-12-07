import Foundation

/// 0.2.1: how often the probe looks for the glasses' USB link (TCP 52998), and when it stops saying "connecting".
/// On iPhone and iPad only the XREAL One family's network link gives head tracking; other glasses (a VITURE, an Air)
/// never bring it up, and before 0.2.1 the probe tried every 2 s for ever and the phone said "connecting" all along
/// (a VITURE Pro on an iPad Pro, 7 Dec 2026). After [quickTries] failed tries it says no link was found and tries
/// every [slowGapS] seconds instead, or at once when a glasses link (a 169.254 interface) shows up, so a One plugged
/// in later still connects quickly.
public struct LinkSearch: Sendable {
    public static let quickTries = 5
    public static let quickGapS = 2.0
    public static let slowGapS = 15.0

    public private(set) var failures = 0
    private var lastTry = -Double.infinity

    public init() {}

    /// No link after the quick tries: the glasses are not a One, or iOS has not brought their link up.
    public var noLink: Bool { failures >= Self.quickTries }

    /// Whether to try now. [now]: seconds on any steady clock; [haveRoute]: a 169.254 interface is up.
    public func shouldTry(now: Double, haveRoute: Bool) -> Bool {
        if !noLink || haveRoute { return now - lastTry >= Self.quickGapS }
        return now - lastTry >= Self.slowGapS
    }

    public mutating func tried(now: Double) { lastTry = now }
    public mutating func failed() { failures += 1 }
    /// The stream opened: back to quick tries if it is lost later.
    public mutating func connected() { failures = 0 }
}
