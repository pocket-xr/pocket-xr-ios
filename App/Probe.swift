import Darwin
import Foundation
import PocketXRCore

/// What the probe has found so far. Read by the phone screen, the glasses picture and the self-test.
struct ProbeState: Codable, Equatable {
    enum Link: String, Codable { case looking, connecting, streaming, lost }

    var link: Link = .looking
    var via = ""
    var lastError = ""
    var tries = 0
    var interfaces = ""
    var routes = [String]()
    var reports = 0
    var imuReports = 0
    var imuRateHz = 0.0
    /// IMU reports a second since this sensor stream opened. imuRateHz is the last second only, which swings widely
    /// on a busy machine (the CI simulator read 61 to 3098 in one-second windows of the same steady stream).
    var imuAvgHz = 0.0
    var yawDeg = 0.0
    var pitchDeg = 0.0
    var yawMinDeg = 0.0
    var yawMaxDeg = 0.0
    var biasReady = false
    /// 0.1.1: the sensor axes in use are the One family's.
    var axesOne = false
    /// 0.2.1: no glasses link after a few tries (LinkSearch): these glasses give no head tracking on iPhone and iPad
    /// (only the XREAL One family's do), so the Space stays still. The probe keeps trying, slowly.
    var noLink = false
    /// The glasses' link is up but iOS keeps Pocket XR off it: Local Network is off for the app, or not answered yet.
    var localNetworkBlocked = false
}

/// 0.1.1: the glasses kept between launches. "setup.glasses" is the setup check's pick ("aura", "one", "air", ...);
/// "setup.glasses.picked" is true once the user picked the Aura or the One there or with the axes switch, which then
/// wins over gravity. Before 0.1.1 the axes always started as the Aura's and the switch was forgotten at each launch.
enum GlassesChoice {
    static let key = "setup.glasses"
    static let pickedKey = "setup.glasses.picked"
    /// The setup check's picks that use the One family's axes. 0.2.0 (Android 1.6.24): the One Pro and One Pro+ are
    /// picks of their own, as their sensor sits tilted in the frame.
    static let oneFamily: Set<String> = ["one", "onepro", "oneproplus"]

    static var model: String { UserDefaults.standard.string(forKey: key) ?? "aura" }
    static var axes: HeadFusion.Axes { oneFamily.contains(model) ? .one : .aura }
    static var picked: Bool { UserDefaults.standard.bool(forKey: pickedKey) }

    /// Android 1.6.24's GlassesModel.defaultMountPitchDeg: the sensor's usual tilt in the frame, degrees. The One Pro's
    /// is a tester's saved level (thejoeba, issue 30), the One Pro+'s the middle of its tester's readings.
    static func mountPitchDeg(_ m: String) -> Double {
        switch m {
        case "onepro": return -30.44
        case "oneproplus": return -40
        default: return 0
        }
    }

    /// [model]: the setup check's pick; without it the One family's axes keep a One Pro or One Pro+ pick as it is.
    static func save(_ a: HeadFusion.Axes, picked: Bool, model m: String? = nil) {
        let value = m ?? (a == .one ? (oneFamily.contains(model) ? model : "one") : "aura")
        UserDefaults.standard.set(value, forKey: key)
        if picked { UserDefaults.standard.set(true, forKey: pickedKey) }
    }
}

/// The glasses' sensor stream over their USB network: TCP 52998 on 169.254.2.1 (NCM) or 169.254.1.1 (ECM), found and
/// opened the same way as on the Mac (PocketXRCore's GlassesNet). Whether iOS brings that network up for the XREAL
/// Aura and One family at all is what phase 0 is for; until it is tried on a USB-C iPhone it is unknown.
///
/// For the Simulator, `-PXRProbeHost 127.0.0.1` points the probe at Tools/FakeGlasses on the Mac instead.
final class Probe: @unchecked Sendable {
    static let shared = Probe()

    private let lock = NSLock()
    private var state = ProbeState(axesOne: GlassesChoice.axes == .one)
    private var started = false
    private var axes: HeadFusion.Axes = GlassesChoice.axes
    private var mountDeg = GlassesChoice.mountPitchDeg(GlassesChoice.model)
    private var fusion = HeadFusion(axes: GlassesChoice.axes, mountPitchDeg: GlassesChoice.mountPitchDeg(GlassesChoice.model))
    /// The drawing pose: prediction to the frame's light, draw smoothing, the Still lock, Smooth Follow (the same
    /// chain as on the Mac and Steam Deck, PocketXRCore's HeadPose).
    private lazy var pose = HeadPose(fusion: fusion)

    /// Called on the main queue whenever the state changes, at most about 30 times a second.
    var onChange: ((ProbeState) -> Void)?

    var snapshot: ProbeState {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    /// The head's orientation now, for the glasses picture.
    func view() -> Quat {
        lock.lock()
        let f = fusion
        lock.unlock()
        return f.view()
    }

    /// The last recentre's tilt (Android 1.6.41): the wallpaper is drawn with it taken back off, so it stays level.
    func recentreTilt() -> Quat {
        lock.lock()
        let f = fusion
        lock.unlock()
        return f.recentreTilt
    }

    /// [picked]: the user chose them (the axes switch or the setup check), so gravity no longer decides.
    func setAxes(_ a: HeadFusion.Axes, picked: Bool, model: String? = nil) {
        GlassesChoice.save(a, picked: picked, model: model)
        let mount = GlassesChoice.mountPitchDeg(GlassesChoice.model)
        lock.lock()
        let mountChanged = mount != mountDeg
        let changed = axes != a
        axes = a
        mountDeg = mount
        if changed || mountChanged {
            fusion = HeadFusion(axes: a, mountPitchDeg: mount)
            pose = HeadPose(fusion: fusion)
            state.yawMinDeg = 0
            state.yawMaxDeg = 0
        }
        state.axesOne = a == .one
        let s = state
        lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.onChange?(s) }
        if mountChanged { AppLog.line("probe: the sensor's tilt in the frame is \(mount) deg (\(GlassesChoice.model))") }
        guard changed else { return }
        AppLog.line("probe: sensor axes set to \(a == .aura ? "Aura" : "One family")\(picked ? " (picked)" : "")")
        DispatchQueue.main.async { MainActor.assumeIsolated { GlassesControl.shared.use(one: a == .one) } }
    }

    private var currentAxes: HeadFusion.Axes {
        lock.lock(); defer { lock.unlock() }
        return axes
    }

    func recentre(followTilt: Bool = true) {
        lock.lock()
        let p = pose
        lock.unlock()
        p.recentre(yawDeg: 0, followTilt: followTilt)
    }

    /// The pose to draw the next frame with, from HeadPose.
    func drawPose(now: Double, framePeriod: Double, options: TrackingOptions) -> Quat {
        lock.lock()
        let p = pose
        lock.unlock()
        return p.drawPose(now: now, framePeriod: framePeriod, options: options)
    }

    /// Whether the Still lock holds the picture now.
    var held: Bool {
        lock.lock()
        let p = pose
        lock.unlock()
        return p.held
    }

    func start() {
        lock.lock()
        guard !started else { lock.unlock(); return }
        started = true
        lock.unlock()
        let t = Thread { [weak self] in self?.run() }
        t.name = "glasses-probe"
        t.qualityOfService = .userInteractive
        t.start()
    }

    private func update(_ change: (inout ProbeState) -> Void) {
        lock.lock()
        change(&state)
        let s = state
        lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.onChange?(s) }
    }

    private func run() {
        let overrideHost = UserDefaults.standard.string(forKey: "PXRProbeHost")
        if let h = overrideHost { AppLog.line("probe: using test host \(h) instead of the glasses") }
        var lastLogged = ""
        var search = LinkSearch()
        // iOS's own word on Local Network access, asked once each time the glasses' link is up but out of reach.
        var deniedByIos: Bool?
        var askedIos = false
        while true {
            let interfaces = GlassesNet.describeInterfaces()
            let routes = GlassesNet.routes()
            let now = ProcessInfo.processInfo.systemUptime
            // 0.2.1: after a few failed tries, look only every 15 s, or at once when a glasses link comes up.
            guard overrideHost != nil || search.shouldTry(now: now, haveRoute: !routes.isEmpty) else {
                // Unplugged: nothing is blocked any more.
                if routes.isEmpty && snapshot.localNetworkBlocked { update { $0.localNetworkBlocked = false } }
                Thread.sleep(forTimeInterval: 2)
                continue
            }
            search.tried(now: now)
            update {
                $0.interfaces = interfaces
                $0.routes = routes.map { $0.description }
                $0.tries += 1
                $0.link = .connecting
            }
            do {
                let fd: Int32
                let via: String
                if let h = overrideHost {
                    fd = try GlassesNet.connect(host: h, port: ImuFramer.port, route: nil, timeoutS: 2)
                    via = "\(h):\(ImuFramer.port) (test host)"
                } else {
                    (fd, via) = try GlassesNet.open(port: ImuFramer.port) { _ in } // a failure is logged below, once
                }
                AppLog.line("probe: sensor stream open via \(via)")
                search.connected()
                askedIos = false
                deniedByIos = nil
                lastLogged = ""
                update { $0.link = .streaming; $0.via = via; $0.lastError = ""; $0.noLink = false; $0.localNetworkBlocked = false }
                read(fd, control: overrideHost == nil)
                close(fd)
                AppLog.line("probe: sensor stream closed")
                update { $0.link = .lost }
            } catch {
                let msg = "\(error)"
                if msg != lastLogged {
                    AppLog.line("probe: \(msg); interfaces: \(interfaces)")
                    lastLogged = msg
                }
                let wasNoLink = search.noLink
                search.failed(haveRoute: !routes.isEmpty)
                let noLink = search.noLink
                if !search.linkedButUnreachable {
                    askedIos = false
                    deniedByIos = nil
                } else if !askedIos, let r = routes.first {
                    askedIos = true
                    deniedByIos = LocalNetworkCheck.denied(host: r.glasses, interface: r.interface, port: ImuFramer.port)
                    let said = deniedByIos.map { $0 ? "Local Network is off for Pocket XR" : "Local Network is allowed" } ?? "nothing about Local Network"
                    AppLog.line("probe: the glasses' link is up (\(r)) but out of reach; iOS says: \(said)")
                }
                let blocked = search.localNetworkBlocked(deniedByIos: deniedByIos,
                                                         noRouteToHost: (error as? GlassesNet.NetError)?.noRouteToHost ?? false)
                if blocked != snapshot.localNetworkBlocked {
                    AppLog.line("probe: \(blocked ? "asking the user to allow Local Network" : "no longer asking for Local Network")")
                }
                if noLink && !wasNoLink && routes.isEmpty {
                    AppLog.line("probe: no glasses link after \(LinkSearch.quickTries) tries; head tracking on iPhone and iPad needs XREAL One glasses. Trying every \(Int(LinkSearch.slowGapS)) s")
                }
                update { $0.link = .looking; $0.lastError = msg; $0.noLink = noLink; $0.localNetworkBlocked = blocked }
            }
            Thread.sleep(forTimeInterval: 2)
        }
    }

    /// How long the sensor stream may stay silent before it is taken as gone and opened again.
    static let silentS = 2.0

    /// [control]: start the glasses' control link once the glasses are known (not with the Simulator's test host).
    private func read(_ fd: Int32, control: Bool) {
        let framer = ImuFramer()
        // 0.1.1: the first quarter second tells an Aura from a One by gravity, unless the user picked them; the
        // control link starts after it, so the glasses are set up as what they are.
        var guess = AxesGuess()
        var known = false
        let picked = GlassesChoice.picked
        var buf = [UInt8](repeating: 0, count: 16384)
        var windowStart = ProcessInfo.processInfo.systemUptime
        let opened = windowStart
        var windowImu = 0
        var lastPublish = 0.0
        var lastData = ProcessInfo.processInfo.systemUptime
        while true {
            let n = buf.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            if n == 0 { return }
            if n < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR {
                    // 18 Dec 2026, Mike's iPhone + Aura: the glasses' USB network came back on a new interface (en3 to
                    // en4) and this socket went silent without closing. It waited 8 minutes for the system to give up,
                    // with the windows stuck to the head all that time. The glasses send about 1000 reports a second,
                    // so a silence this long means the stream is gone: it is opened again.
                    let quiet = ProcessInfo.processInfo.systemUptime - lastData
                    if quiet >= Self.silentS {
                        AppLog.line(String(format: "probe: no reports for %.1f s, opening the sensor stream again", quiet))
                        return
                    }
                    continue
                }
                AppLog.line("probe: read failed: \(String(cString: strerror(errno)))")
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            lastData = now
            let samples = framer.feed(Array(buf[0..<n]))
            lock.lock()
            let f = fusion
            lock.unlock()
            for s in samples {
                f.report(s, arrived: now)
                TapReader.shared.feed(s)
                guess.add(s)
            }
            if !known && guess.done {
                known = true
                let inUse = currentAxes
                let name: (HeadFusion.Axes) -> String = { $0 == .aura ? "Aura" : "One family" }
                if let g = guess.result {
                    if g == inUse {
                        AppLog.line("probe: gravity reads like the \(name(g)) axes in use")
                    } else if picked {
                        AppLog.line("probe: gravity reads like the \(name(g)), but the \(name(inUse)) was picked; keeping it")
                    } else {
                        AppLog.line("probe: gravity reads like the \(name(g)), not the \(name(inUse))")
                        setAxes(g, picked: false)
                    }
                } else {
                    AppLog.line("probe: gravity did not tell the glasses' axes (moving or on their side); keeping the \(name(inUse))")
                }
                if control {
                    let one = currentAxes == .one
                    DispatchQueue.main.async { MainActor.assumeIsolated { GlassesControl.shared.startIfLinked(one: one) } }
                }
            }
            windowImu += samples.count
            if now - lastPublish >= 1.0 / 30 {
                lastPublish = now
                let q = f.view()
                let forward = q.rotate(SIMD3(0, 0, -1))
                let yaw = q.yaw * 180 / .pi
                let pitch = asin(max(-1, min(1, forward.y))) * 180 / .pi
                let elapsed = now - windowStart
                let rate: Double? = elapsed >= 1 ? Double(windowImu) / elapsed : nil
                if elapsed >= 1 { windowStart = now; windowImu = 0 }
                update {
                    $0.reports = framer.reports
                    $0.imuReports = framer.imu
                    if let r = rate { $0.imuRateHz = r }
                    if now - opened >= 1 { $0.imuAvgHz = Double(framer.imu) / (now - opened) }
                    $0.yawDeg = yaw
                    $0.pitchDeg = pitch
                    $0.yawMinDeg = min($0.yawMinDeg, yaw)
                    $0.yawMaxDeg = max($0.yawMaxDeg, yaw)
                    $0.biasReady = f.biasReady
                }
            }
        }
    }
}
