import AVFoundation
import CoreMedia
import PocketXRCore
import ReplayKit
import UIKit

// This iPhone's or iPad's own screen as a window in the Space: what "This Mac's screen in the glasses" is on the Mac.
//
// iOS lets an app record the screen once the user allows it (ReplayKit's RPScreenRecorder.startCapture: iOS asks each
// time, and remembers the answer only for a few minutes). The recording is of the device's screen while Pocket XR is in
// front, which is Pocket XR's own phone side: the trackpad, its keys, Settings. That is what the glasses' lenses hide
// from someone looking down at the phone. Other apps are never in it: iOS gives the glasses back to plain mirroring
// the moment another app is in front (docs/PLAN.md), and an app's own recording never holds another app's picture.
//
// Nothing is saved or sent: each picture goes into the window's video layer and is gone with the next one.
//
// Not tried on an iPhone or iPad yet. In particular, whether the recording holds only the phone's screen and not the
// glasses' (a window showing itself), and which way round its pictures arrive on a turned iPad, are from Apple's
// documentation, not seen.

/// The pictures of this device's screen from ReplayKit, put straight into a video layer. ReplayKit calls back on a
/// queue of its own, so this part is not on the main actor (as PcStream is not).
final class PhoneScreenFeed: @unchecked Sendable {
    let videoLayer = AVSampleBufferDisplayLayer()
    /// Called on the main queue when the picture's shape changes (the first picture, the device turned): its size as
    /// it stands, pixels, and the quarter turns clockwise the layer needs to show it upright.
    var onShape: ((_ width: Int, _ height: Int, _ quarterTurns: Int) -> Void)?
    /// Called on the main queue, once, when iOS ends the recording by itself: why, in its words.
    var onStopped: ((String) -> Void)?

    // Written on ReplayKit's queue; read roughly, for the log and the self-test.
    private(set) var framesShown = 0
    private var shape = (width: 0, height: 0, turns: -1)
    private var stoppedSaid = false

    init() {
        videoLayer.videoGravity = .resizeAspect
        videoLayer.backgroundColor = UIColor.black.cgColor
    }

    /// A new recording starts: its first picture tells its shape again, and its end is told once.
    func begin() {
        shape = (width: 0, height: 0, turns: -1)
        stoppedSaid = false
    }

    /// One picture from ReplayKit.
    func video(_ sample: CMSampleBuffer) {
        guard CMSampleBufferIsValid(sample), let image = CMSampleBufferGetImageBuffer(sample) else { return }
        let w = CVPixelBufferGetWidth(image), h = CVPixelBufferGetHeight(image)
        // ReplayKit says how the picture is turned (a CGImagePropertyOrientation number); with none, it is upright.
        let orientation = (CMGetAttachment(sample, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber)?.intValue ?? 1
        let turns = OwnScreenWindow.quarterTurns(orientation: orientation)
        if w != shape.width || h != shape.height || turns != shape.turns {
            shape = (width: w, height: h, turns: turns)
            let shown = OwnScreenWindow.shown(width: w, height: h, quarterTurns: turns)
            DispatchQueue.main.async { [weak self] in self?.onShape?(shown.width, shown.height, turns) }
        }
        // Shown as it arrives, not at the time it was recorded.
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        let renderer = videoLayer.sampleBufferRenderer
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(sample)
        framesShown += 1
    }

    /// ReplayKit gave an error in place of a picture: iOS has ended the recording.
    func stopped(_ why: String) {
        guard !stoppedSaid else { return }
        stoppedSaid = true
        DispatchQueue.main.async { [weak self] in self?.onStopped?(why) }
    }
}

/// Holds the video layer turned upright: ReplayKit may hand pictures as the screen is built, with how they are turned.
private final class TurnedVideoView: UIView {
    let inner = LayerFillView()

    var quarterTurns = 0 {
        didSet { if quarterTurns != oldValue { setNeedsLayout() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        inner.backgroundColor = .black
        addSubview(inner)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A quarter turn swaps the sides: the inner view is laid out as the picture is built, then turned.
        let across = quarterTurns % 2 != 0
        inner.transform = .identity
        inner.bounds = CGRect(x: 0, y: 0, width: across ? bounds.height : bounds.width, height: across ? bounds.width : bounds.height)
        inner.center = CGPoint(x: bounds.midX, y: bounds.midY)
        inner.transform = CGAffineTransform(rotationAngle: CGFloat(quarterTurns) * .pi / 2)
    }
}

/// This device's own screen in a window. It only shows: the screen itself is in the hand, so clicks, scrolls and
/// typing do nothing here, except that a click asks iOS again after a refusal or after iOS ended the recording.
@MainActor
final class PhoneScreenContent: NSObject, SpaceContent {
    /// The window's name: "This iPhone" or "This iPad".
    static var name: String { L(UIDevice.current.userInterfaceIdiom == .pad ? "This iPad" : "This iPhone") }

    private let root = UIView()
    private let video = TurnedVideoView()
    private let say = UILabel()
    private let feed = PhoneScreenFeed()
    private var closing = false
    /// starting, asking, recording, refused, stopped, unavailable, or demo (the self-test: no recording asked for).
    private(set) var state = "starting"
    private(set) var lastSay = ""
    /// The picture's size as it stands, pixels, with the first picture and when it changes (the device turned).
    var onShape: ((CGSize) -> Void)?

    var view: UIView { root }
    var title: String { Self.name }
    var framesShown: Int { feed.framesShown }

    override init() {
        super.init()
        root.backgroundColor = .black
        video.frame = root.bounds
        video.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        video.inner.layer.addSublayer(feed.videoLayer)
        root.addSubview(video)
        say.textColor = UIColor.white.withAlphaComponent(0.85)
        say.font = .systemFont(ofSize: 30, weight: .medium)
        say.numberOfLines = 0
        say.textAlignment = .center
        say.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(say)
        NSLayoutConstraint.activate([
            say.centerXAnchor.constraint(equalTo: root.centerXAnchor), say.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            say.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, multiplier: 0.86),
        ])
        feed.onShape = { [weak self] w, h, turns in
            MainActor.assumeIsolated { self?.shaped(width: w, height: h, quarterTurns: turns) }
        }
        feed.onStopped = { [weak self] why in
            MainActor.assumeIsolated { self?.stoppedByItself(why) }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(becameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        start()
    }

    private func show(_ text: String) {
        lastSay = text
        say.text = text
        say.isHidden = text.isEmpty
        if !text.isEmpty { AppLog.line("phone screen: \(text)") }
    }

    /// Asks iOS to record the screen. iOS shows its own question; the answer comes to [started].
    private func start() {
        guard !closing, state != "asking", state != "recording" else { return }
        // The self-test (CI in the Simulator) asks for no recording: iOS's question would wait there for a tap that
        // nobody makes, over every step after it.
        if UserDefaults.standard.bool(forKey: "PXRDemo") {
            state = "demo"
            AppLog.line("phone screen: the self-test asks for no recording")
            return
        }
        let recorder = RPScreenRecorder.shared()
        guard recorder.isAvailable else {
            state = "unavailable"
            show(L("Screen recording is not available on this device right now. Click here to try again."))
            return
        }
        state = "asking"
        show(L("iOS asks whether Pocket XR may record this screen. The picture is only shown here: nothing is saved or sent."))
        recorder.isMicrophoneEnabled = false
        feed.begin()
        let feed = self.feed
        // ReplayKit calls both of these on queues of its own, so neither is on the main actor.
        recorder.startCapture(handler: { @Sendable sample, type, error in
            if let error {
                feed.stopped(error.localizedDescription)
                return
            }
            if type == .video { feed.video(sample) }
        }, completionHandler: { @Sendable [weak self] error in
            let why = error?.localizedDescription
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.started(why) }
            }
        })
    }

    /// iOS's answer: recording (nil), or why not.
    private func started(_ why: String?) {
        if closing {
            // Closed while iOS was still asking: nothing is left recording.
            if why == nil { stopRecording() }
            return
        }
        if let why {
            state = "refused"
            AppLog.line("phone screen: recording not started: \(why)")
            show(L("Screen recording was not allowed. Click here to be asked again."))
        } else {
            state = "recording"
            show("")
            AppLog.line("phone screen: recording started")
        }
    }

    private func shaped(width: Int, height: Int, quarterTurns: Int) {
        guard !closing else { return }
        video.quarterTurns = quarterTurns
        AppLog.line("phone screen: picture \(width)x\(height)\(quarterTurns == 0 ? "" : ", turned upright by \(quarterTurns) quarter turn\(quarterTurns == 1 ? "" : "s")")")
        onShape?(CGSize(width: width, height: height))
    }

    /// iOS ended the recording by itself (Pocket XR went to the background, or the user stopped it in Control Centre).
    private func stoppedByItself(_ why: String) {
        guard !closing, state == "recording" else { return }
        state = "stopped"
        AppLog.line("phone screen: iOS ended the recording after \(feed.framesShown) pictures: \(why)")
        show(L("Screen recording stopped. Click here to start it again."))
    }

    /// Pocket XR is in front again: a recording iOS ended while it was away is asked for again.
    @objc private func becameActive() {
        guard !closing, state == "recording" || state == "stopped", !RPScreenRecorder.shared().isRecording else { return }
        AppLog.line("phone screen: Pocket XR is in front again and the recording has ended; asking again")
        state = "stopped"
        start()
    }

    private func stopRecording() {
        let recorder = RPScreenRecorder.shared()
        guard recorder.isRecording else { return }
        recorder.stopCapture { @Sendable error in
            if let error { AppLog.line("phone screen: recording did not stop cleanly: \(error.localizedDescription)") }
        }
    }

    /// The window closes: the recording ends with it.
    func close() {
        guard !closing else { return }
        closing = true
        NotificationCenter.default.removeObserver(self)
        stopRecording()
        feed.videoLayer.sampleBufferRenderer.flush()
        AppLog.line("phone screen: closed after \(feed.framesShown) pictures")
    }

    // The screen itself is in the hand: the window only shows it.
    func click(at p: CGPoint) {
        if state == "refused" || state == "stopped" || state == "unavailable" { start() }
    }
    func hover(at p: CGPoint) {}
    func scroll(at p: CGPoint, dx: CGFloat, dy: CGFloat) {}
    func type(_ text: String) {}
    func key(_ name: String) {}
    func goBack() {}
    func reload() {
        if state != "recording" { start() }
    }
}
