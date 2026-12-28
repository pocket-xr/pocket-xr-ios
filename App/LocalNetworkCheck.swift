import Foundation
import Network

/// Whether iOS keeps Pocket XR off the local network. iOS has no call that says so. Apple's way to find out
/// (TN3179, "Check for local network access") is to open a connection and read why its path is not satisfied.
enum LocalNetworkCheck {
    /// True: iOS says Local Network is denied (or its question is not answered yet). False: the connection opened.
    /// Nil: neither within [timeoutS]. Blocks, so never on the main thread.
    static func denied(host: String, interface: String, port: UInt16, timeoutS: Double = 2) -> Bool? {
        guard let ip = IPv4Address("\(host)%\(interface)") ?? IPv4Address(host), let p = NWEndpoint.Port(rawValue: port) else { return nil }
        let connection = NWConnection(host: .ipv4(ip), port: p, using: .tcp)
        let answer = Answer()
        connection.stateUpdateHandler = { [weak connection] state in
            switch state {
            case .waiting:
                if connection?.currentPath?.unsatisfiedReason == .localNetworkDenied { answer.give(true) }
            case .ready: answer.give(false)
            case .failed: answer.give(nil)
            default: break
            }
        }
        connection.start(queue: .global(qos: .userInitiated))
        let result = answer.wait(timeoutS)
        connection.stateUpdateHandler = nil
        connection.cancel()
        return result
    }

    private final class Answer: @unchecked Sendable {
        private let lock = NSLock()
        private let given = DispatchSemaphore(value: 0)
        private var value: Bool?

        func give(_ v: Bool?) {
            lock.lock(); value = v; lock.unlock()
            given.signal()
        }

        func wait(_ seconds: Double) -> Bool? {
            _ = given.wait(timeout: .now() + seconds)
            lock.lock(); defer { lock.unlock() }
            return value
        }
    }
}
