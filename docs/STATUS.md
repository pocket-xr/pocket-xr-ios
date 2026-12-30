# What is proven, and what is not

## First real device (25 Nov 2026)

A tester's iPad Air M1 (iPad13,16, iPadOS 26.6.1) with an XREAL One, on TestFlight 0.1.0 (2):

| Item | State |
|---|---|
| External display scene | **Works**: the One shows as a 1920x1080 screen. iPadOS offers it only at 60 Hz (the One can do 120). |
| The One's USB network | **Works**: iPadOS brought up en5 (169.254.2.10 to the glasses at 169.254.2.1) and en4 (169.254.1.x) about 29 s after launch, around 5 s after the screen came up. |
| Head tracking | **Streams** at 1,000 reports a second. The picture was **upside down**: 0.1.0 always started with the Aura's axes. Fixed in 0.1.1 (gravity picks the axes, and a pick is kept); 0.1.1 is untried on a device. |
| Smooth head movement | Reported choppy on 0.1.0 with the wrong axes; not yet known with the right ones. |
| Control link | Started, as the Aura on 0.1.0; 0.1.1 starts it as the model gravity or the user picked. |

Second session, 26 Nov 2026, on TestFlight 0.1.1 (3): iPadOS brought up **no** USB network this time (only en0, Wi-Fi,
for over 5 minutes), so there was no head tracking and the 0.1.1 axes fix is still untried. The tester said Apps showed
an empty black view: a new window lands beside the open ones, and without head tracking 0.1.1 did not turn the view to
it. 0.1.2 turns the view to every new window when there is no head tracking. Windows past the edge of the 1920x1080
view are reached by pushing the pointer past the edge.

## First iPhone (6 Dec 2026)

A tester's iPhone (iPhone19,2, iOS 27.2.1) with an XREAL One, on TestFlight 0.2.0 (6), sent with Send logs to Mike:

| Item | State |
|---|---|
| External display scene | **Works**: 1920x1200 at 60 fps, the One offering modes up to 2560x1600. |
| The One's USB network | **Works**: en3 (169.254.2.10 to 169.254.2.1), about 2 s after the screen came up. |
| Head tracking | **Streams** at 1,000 reports a second. Gravity read the One's axes and switched to them by itself ("gravity reads like the One family, not the Aura"): the 0.1.1 axes fix works on a device. |
| Stay in place, glasses in their own Anchor mode | The windows moved the wrong way at about twice the head's turn, nodding and tilting too: the glasses hold the picture in the room and Pocket XR turns it back as well. The same as Android's issue 31. The setup check said to use Follow mode, but only if opened. 0.2.1 shows the One's steps on the phone by itself the first time a One is found. |
| Glasses in their own Follow mode | The tester saw a lag, then a jump, until they took the glasses off and put them on again; after that it worked. Cause not yet known. The glasses' Stabilizer was not reported either way. |
| Gyro bias | Not yet learnt when the report was made, after about 70 s of streaming (69,687 sensor reports) (two still seconds are needed). |
| Control link | Started for the One. Its lines went to a log Send logs leaves out; 0.2.1 puts them in the sent log, with what the glasses said on each new link. |

Before that, with no iPhone or iPad to test on (21 Nov 2026), everything is checked in CI on GitHub Actions
(macos-26 runner, Xcode 26.3, iOS 26.4.1 Simulator): builds, the core's tests, and runs in the iOS Simulator.

## Phase 0

| Item | How it is checked | State (CI run 44951769408, 21 Nov 2026) |
|---|---|---|
| Shared core compiles for iOS and its tests pass | `swift test`, core checks, device build | **Passes** |
| App builds for real iPhones and iPads (unsigned) | `xcodebuild -sdk iphoneos` | **Passes** |
| App runs in the Simulator | installs, launches, phone screenshot | **Passes**: the probe screen shows |
| Head tracking path (connect, framing, fusion, rate) | app in the Simulator reads Tools/FakeGlasses on 127.0.0.1:52998 for 12 s | **Passes**: 12,510 reports, about 1,000 a second, yaw follows the fake head turn (0 to 54.7°) |
| Glasses test picture draws at 1920x1080 and 3840x1080 | PNGs rendered by the app | **Passes**: picture, both eyes in 3840x1080, window moved by the head turn |
| External display scene | Simulator's I/O > External Displays > 1920×1080, by UI scripting | **Not proven.** The menu click works, but in two runs iOS never reported a new screen or offered the external display scene to the app (the app logs both), and `simctl io --display=external` timed out. Probably the headless runner's Simulator does not draw external displays. Needs a Simulator on a Mac with a screen, or a real device. |
| Signing and TestFlight upload | TestFlight workflow, after Mike's App Store Connect setup (docs/APPSTORE-SETUP.md) | Not yet run |

## Phase 1: the Space (22 Nov 2026)

Checked in CI on the iOS 26.4.1 Simulator with no glasses, last in run 44974545976: the Space draws on the phone as
a preview, the fake glasses turn the head, and a self-test (App/SpaceSelfTest.swift) drives the Space the way the
trackpad does and reads every result back from the pages and the Space itself. Screenshot: phase1-simulator.png
(the self-test leaves side by side on, so it shows both eyes).

| Item | State |
|---|---|
| Window model: open beside others, move, resize, push and pull, snap, arrange, make room, Adjust all, Lock screens, shapes, focus order, save and load | **Passes** the core checks (Checks/WindowChecks.swift; over 1,100 checks in all) |
| Windows drawn in 3D from the head pose (Core Animation, live views) | **Seen** in the Simulator preview, following the fake glasses' head turn |
| Head tracking through HeadPose (prediction, draw smoothing, Still lock, Smooth Follow), as on the Mac and Deck | Built; runs against the fake glasses in CI. **Untested** on real glasses. |
| Click on a web page through the pointer | **Passes**: the page's button reports "clicked 1" |
| Click into a web text field, type, Backspace | **Passes**: "hellp", Backspace, "o" leaves "hello" |
| The phone's keyboard comes up only with the Keyboard button (Mike's choice, 22 Nov 2026) | **Passes**: after the click into the field no keyboard is up |
| Two-finger scroll of a scrollable box | **Passes**: the list scrolled 800 points |
| Launcher: a tile opens a web window | **Passes** |
| Arrange keeps web windows apart and moves the launcher aside | **Passes** |
| Lock screens stops a move | **Passes** |
| Control Center: Lock screens switch, a shape (9:16) for the last web window | **Passes**: locked, and the window's content became 9:16 with its view resized to match |
| Window controls floating round each window, as on Android (Move pill, Back, Reload, Reset and Close above; Immersive, Wide view and Fit video under a web window): a click on the Move pill picks the window up, a finger carries it, two fingers push it, a pinch resizes it, a tap drops it; then Close | **Passes** in the Simulator self-test (driven through the controller, not real touches); layout in Checks/WindowControlChecks.swift. **Not seen** on glasses. |
| Side by side when the display is 3840x1080 (glasses in 3D): the one eye's picture in both halves | **Passes** in the Simulator (forced on): both halves show the same live windows |
| Trackpad gestures, Spatial Mouse, a hardware mouse and keyboard, the other window keys, Smooth Follow, saved layouts in the Control Center | Written; **not driven** by the self-test. Need a person (Simulator or device). |
| On the glasses | **Untested**: needs a USB-C iPhone or iPad. |

Limits found while building, for Mike to decide on:
- **Per-window depth in 3D (18 Dec 2026, build 25, not yet seen on glasses):** each window, the pointer and the
  wallpaper are shown twice by their own replicator, the right eye's copy moved sideways by its distance (a shift, not
  a second eye's view). The Space asks the glasses for 3D side by side; Desktop and Steady ask for 2D. Before:
- **No per-window depth for web windows in 3D.** A live web page can be drawn from one eye position only, so in
  side by side both eyes get the same picture: every window sits at the glasses' own focus distance. PC screens
  (phase 2) are decoded frames and could get depth.
- **Curve is not drawn.** Core Animation cannot bend a live view, and iOS has no public way to show a live view
  more than once in pieces. The model keeps each window's curve for later; windows are flat. The closest match
  would be drawing a curved window from snapshots of the page, a few times a second instead of live.
- **Clicks reach web pages as DOM events** (pointer, mouse, click, focus), because iOS lets no app send touches to
  a view. Most sites respond; sites that check for trusted events (some players, fullscreen, pop-ups) may not.
- **Not done in phase 1:** switching the Aura into 3D and Steady mode (need the glasses' USB network, phase 0's
  open question; planned for phase 3), hand tracking (no camera path on iPhone), Readability (phase 2, with PC
  screens).

## Phase 2: PC screens and Readability (22 Nov 2026)

How it is built: Moonlight's stream core (moonlight-common-c 874ac95, the copy Pocket XR for Android and Windows use,
GPLv3) is built three times with prefixed names (scripts/gen-moonlight.sh), so up to three PC screens can stream in
one iOS process, where Android and Windows use one process per screen. Its crypto runs on CommonCrypto and CryptoKit
(no OpenSSL). Pairing, the client identity (kept in the keychain), the Pocket XR helper words, video into an
AVSampleBufferDisplayLayer (hardware decoding) and Opus sound (AVAudioConverter) are ported from Pocket XR for Windows.

Checked in CI runs 44976618853 and 44978208181 against a stand-in computer (screenshot: phase2-simulator.png, the stand-in's screen in a PC screen, both eye halves): Pocket XR for Mac's computer side, built from its public
repo on the runner and run with its test mode (PXR_HOST_TEST=1, it captured the runner's own screen), on
127.0.0.1:50989, with the PIN given by its `--host-pin`.

| Item | State |
|---|---|
| Moonlight's core built three times for iPhone, iPad and the Simulator | **Passes** |
| Client identity: RSA key and certificate in the keychain, TLS client certificate | **Passes** in the Simulator (ad hoc signed for the keychain) |
| Pairing with a Pocket XR host (PIN), HTTPS with the pinned certificate, app list, launch | **Passes**: "paired", launch at 1920x1080@60 |
| RTSP, control, video and sound streams | **Passes**: H.264 1920x1080, 95 of 95 frames into the video layer, layer not failed |
| Sound (Opus, 48 kHz stereo, 5 ms packets) | **Passes**: 3,396 of 3,396 packets decoded and queued to the speaker (first try with AudioConverter decoded none; AVAudioConverter does) |
| A click in the PC screen reaches the computer | **Seen** in the host's log ("3 input events") |
| PC screen in the Space as a window; launcher tile; Close ends the host's session | Built; window and tile used by the self-test |
| Pocket XR helper words (find, allow, PIN, status, screen-prepare) | Built; the stand-in host answered "say Yes" (allow) during pairing; not checked further |
| Readability: web pages at 4/3 zoom, PC screens at 3/4 of the pixels each way, in the Control Center | **Passes**: web zoom 1.33; PC screens started again at 1440x808 and streamed (808, not 810: sizes are kept to multiples of 8, as on Windows) |
| Two PC screens at once (copies 1 and 2 of the core) | **Passes** (run 44978208181): the stand-in's first and second instances, 118 and 93 frames shown, sound from PC screen 1 only (2,872 of 2,872 packets). Three at once: built, not tried. |
| Finding computers by mDNS (_nvstream._tcp) as well as the helper; typing an address with the Keyboard key when none is found; the PIN page named for Apollo and Sunshine | Built; **not driven** by the self-test (CI gives the address). On the runner the stand-in could not announce itself by mDNS (error -72004), so mDNS is untested. |
| Real PC over Wi-Fi, latency, a sleeping PC, reconnects, keyboard keys into the PC, a phone keyboard and mouse into the PC | **Untested** |
| HEVC | Offered when the device decodes it in hardware; the Simulator's run used H.264 |

## Phase 3: Steady mode, Record, files, tour, languages (22 Nov 2026)

Checked in CI runs 44979305340 and 44980123316 on the Simulator.

| Item | State |
|---|---|
| Steady mode: windows in a row, one picture across the display (never side by side), head held still; remembered | **Passes** in the Simulator (drawing only) |
| Steady mode in the glasses: Ultrawide and Spatial Anchor through PocketXRCore's SettingsControl (the Deck's and Mac's code), started when the glasses' USB link is up | Built; **untested**: needs the USB link on a real device (phase 0's open question). With no link, Steady mode is drawing only, for glasses that hold the picture themselves. |
| Record: the glasses' view to an H.264 video, saved to Photos | **Passes**: 3 s recorded, 63 to 77 frames, 3.2 s long; a frame taken from the video shows the PC screen in it. Photos itself not tried (the test keeps the file). |
| Save settings to a file and restore it; Share layouts and Import layouts | **Passes**: 3 windows before and after a restore, layouts imported |
| Tour (nine pages, first start and from Settings), glasses setup check (steps for each model; iOS cannot tell the model, so the user picks it) | Built; **not driven** by the self-test |
| 11 languages, as on Android: English, Korean, Japanese, Chinese (simplified and traditional), Spanish, Portuguese (Brazil), French, German, Italian, Russian | **In the app**: all 11 compiled (CI checks German and Japanese). The translations are new and unchecked by a native reader. The glasses and head tracking details screen and some error lines stay in English. |

## Phase 4: PC VR (22 Nov 2026)

ALVR 21.0.0-dev14 (commit e8ca92b with Android's one patch), the version Pocket XR for Android and the PC helper's
streamer use. Its client core (Rust, MIT) is built for iPhone and the Simulator by scripts/build-alvr.sh in its own
workflow (2.5 minutes) and kept in the Actions cache; CI's app build links it from there.

| Item | State |
|---|---|
| ALVR's client core built for iOS (device and Simulator) and linked into the app | **Passes** (ALVR run 44981814833, CI run 44982251775) |
| ALVR starts and stops inside the app on the Simulator | **Passes**: it named this phone "5425.client.local." and its mDNS service "_alvr._tcp.local." |
| SteamVR started through the Pocket XR PC helper (start, status, idr, as on Android); PC VR from the launcher; Back to your Space on the phone, or hold the controller's Home for 2 s | Built; **untested** (no SteamVR on the runner) |
| Video: iOS has no ALVR decoder, so ALVR's frames go to an AVSampleBufferDisplayLayer (hardware decoding), full screen on the glasses, one half per eye; ALVR told each frame was decoded and shown | Built; **untested** |
| Head pose from the Space's head tracking; the two eyes' views (the glasses' field, 6 % wider); predicted as far as ALVR's pipeline | Built; **untested**. Without the glasses' head tracking on iOS, PC VR has none. |
| A game controller or two Joy-Cons as two Oculus Touch hands (buttons, triggers, sticks, touches), held in front of the body | Built; **untested** |
| The glasses switched to 3D while PC VR runs (through their control link) | Built; **untested** (needs the USB link) |
| Sound: ALVR plays it itself | **Untested** |

Not done, compared with Android: the late rotation warp (Android re-turns each frame to the newest head pose), hands
as controllers (no camera path on iPhone), haptics (Android does not send them either), the loading scene and the
tile's live SteamVR state.

## Phase 5: release preparation (22 Nov 2026)

| Item | State |
|---|---|
| Privacy manifest (App/PrivacyInfo.xcprivacy): no tracking, no data collected; UserDefaults and system boot time reasons | In the app; CI run 44983349799 passed with it |
| Privacy policy for iOS (PRIVACY.md) | Written; needs a public URL (this repo is private) |
| App Store listing, keywords, review notes, release checks (docs/APPSTORE-LISTING.md) | Drafted for Mike; nothing entered anywhere |
| Screenshots: iPhone 6.9" (1320x2868) and iPad 13" (2064x2752): the Space, the tour, Settings (docs/appstore-screenshots, Screenshots workflow run 44983360335) | Made in the Simulator. The Space picture crops the two windows at its edges and shows Hacker News and Wikipedia; photos through real glasses would show the app better. |
| GPL question for the App Store (moonlight-common-c) | Draft note to Moonlight's developers in docs/APPSTORE-LISTING.md; not sent, Mike's call |
| App Store Connect: bundle id, app record, API key, repo secrets (docs/APPSTORE-SETUP.md) | **Done by Mike**, 22 Nov 2026. The first try failed (401): the Issuer ID secret held 200 characters, not 36; the App Store Connect check workflow found it, and Mike set it again. |
| TestFlight upload (the TestFlight workflow) | **Uploaded**: Pocket XR 0.1.0 build 2, run 44985413995 (22 Nov 2026, 04:33 UTC), signed by Apple's cloud signing with the API key. Apple's processing and TestFlight itself not yet seen. Apple warned that from April 2027 uploads need the iOS 27 SDK. |

## 0.2.0: Android 1.6.6 to 1.6.63 (4 Dec 2026)

What came over, item by item, is in docs/ANDROID-SYNC.md. In CI the core checks cover the wallpaper painter (sizes,
cache version, brightness and picture width limits, the panorama test, a level horizon after a tilted recenter), Fit
video and Immersive (sizes, fade, the movie screen at 5 m in 90 % of the view, the way back), six PC screens (their
ports, sizes, Its own, a used host refused, the Tailscale tip) and the head pitch rules of 1.6.28 to 1.6.41. The app
builds for devices and runs in the Simulator (CI run 47390915675). Uploaded to App Store Connect as 0.2.0 build 5
(TestFlight run 47394558502, 4 Dec 2026, from feature/android-1663 at 7988b79); Apple's processing not yet seen.
**Nothing of 0.2.0 has been tried on a device.** Not yet known there:

- The wallpaper's speed on the glasses (it is drawn with Metal each frame the head moves).
- Whether the glasses' picture stays with Pocket mode's black screen at the lowest brightness.
- Six PC screens at once: iOS runs all six in one process, so memory and decoder limits are untested.
- Fit video on real sites.

## 0.2.1: the first iPhone report (6 Dec 2026)

- The One family's setup steps (Follow mode, not Anchor; Stabilizer off; the "twice as far" check) show as a card on
  the phone the first time head tracking finds a One, until closed. From Android 1.1.9 (issue 31). Android's duty
  based Anchor card is not ported: this repo refuses the duty read (10065).
- Send logs to Mike carries the control link and glasses settings lines, and on each new link what the glasses said
  (3D, Spatial Anchor, Ultrawide; on the One also the space mode, 10421, read only).

Checked in CI only. Not yet tried on a device.

## 0.2.2: phone screens in Android's look (8 Dec 2026)

- The phone screens use Android's theme: navy page, cards, tiles and pills. The trackpad has a dot grid and glow,
  quick actions open in a sheet, and Settings is themed with Wallpaper first.
- A launcher tile explains that iPhone apps cannot show on the glasses.
- Wide screens get two panes. Quick actions fill their row (8 columns from 900 pt, else 4). The Settings and Wallpaper
  titles are inline and the key labels line up.
- The iPhone Duo layouts keep clear of the fold, but no Duo simulator was available, so they have not been seen.

Checked in CI and Simulator screenshots only. Not yet tried on a device.

## 0.2.3: My files, PC screen first (8 Dec 2026)

- iOS lets no app show other apps' windows (research in the Android repo, reports/iOS other app windows on glasses.md), so
  the Space gets the phone's own things instead. My files is a window listing Documents (On My iPhone, Pocket XR):
  videos and music play in it with its own play, pause, seek and -10/+10 buttons, photos show in it, PDFs open as
  themselves and scroll. The phone's menu has My files, which adds from Photos (PhotosPicker, no permission) and Files.
- The launcher puts PC screen first, then PC VR and My files.
- The iPhone apps page also points to My files and PC screens, and on an iPad to Stage Manager.
Checked in CI (PR #11, merged 0a44208; the Space self-test failed once on its button click and passed on a rerun of the same commit). Not tried on a device.

## 0.2.4: window controls as on Android (13 Dec 2026)

- A window is only its picture, with rounded corners and no bar. Its controls float apart from it, as on Android since
  0.5.20: Back, the Move pill, Reload, Reset and Close above it, and Immersive, Wide view and Fit video under a web
  window (Immersive under a PC screen). They show while the pointer is on the window and fade 1.8 s after.
- A click on the Move pill picks the window up. A finger carries it, two fingers up or down push it away or pull it
  closer, a pinch resizes it, and a tap drops it. Reset puts the window in front, a little below the eyes.
Checked in CI (PR #13, merged 3371b11; its first run fell short on the fake glasses' sensor rate, 363 Hz on a busy
runner, and a rerun of the same commit passed). Not tried on a device.

## 0.2.5: VITURE glasses as a fixed screen (14 Dec 2026)

- VITURE's SDK team confirmed they have no iOS SDK and no plan for one, and they don't share the Bluetooth protocol of the XR
  Charging Adapter Pro or Ultra. They agreed VITURE glasses should be a fixed screen on iOS, with no head tracking.
- The glasses setup check has a new choice, Other VITURE glasses, that says so. The App Store and TestFlight texts say so too.

## 0.2.5: Desktop mode and the dock (17 Dec 2026)

Mike asked for the iPhone to become a full desktop on a screen, as PXS External Screen Desktop does (plan in the project
files, ios-desktop/pxs-comparison-and-plan-2026-12-17.md). This is step 1 of 5.

- **Desktop mode** (Settings > Desktop, and the Control Center): the Space drawn flat, as a computer's desktop, for a
  monitor, a TV, AirPlay or glasses that hold the picture still. The head is held still and nothing turns the view.
  Windows keep their places in degrees, turned into points by one scale (FlatDesktop), so moving, snapping and the
  window controls work as before. Turning it on tiles the web windows and PC screens over the screen above the dock;
  new windows are kept on the screen. It turns Steady mode off, and Steady mode turns it off. It is remembered.
- **The dock** along the bottom: Apps, pinned sites (at first PC screen, My files, Google, YouTube, Gmail), a button
  for each open web window and PC screen (a press brings it to the front), and the time. Always shown in Desktop mode;
  in the Space only with Settings > Dock in the Space (off at first, because it then stays at the bottom of the
  view wherever you look). The Control Center's This window row has Pin to dock and Take off the dock.
- **Screen size** (Settings > Desktop): the sizes the glasses or monitor offer, or Automatic (iOS's choice). Kept and
  used again whenever that screen offers the size.
- The new words are in English only for now.

Checked in CI (PR #16, merged a7ccdd4: core checks for the flat desktop's maths, tiling and the dock; the Simulator
self-test turns Desktop mode on, clicks the test page's button on the flat desktop and opens the launcher from the dock). Not tried on a
device, a monitor, AirPlay or glasses. Whether iOS lets the app change an external screen's mode while the scene is
up is not yet known.

## VITURE Beast: clearer setup steps (0.2.6, 26 Dec 2026)

- The Glasses setup check now names the Beast's own buttons: R1 for Anchor, hold R1 to recenter, hold L+ for UltraWide.
  They come from VITURE's Beast page (viture.com/academy/xr-glasses/the-beast). It also says to stay in Steady or
  Desktop mode in UltraWide, because the Space draws a 32:9 screen as two pictures (GlassesOptics.isSideBySide).
- Head tracking stays impossible on an iPhone. The Beast's sensor is USB HID (interface 5, read by the Android, Windows,
  Mac and Deck apps), and Apple's engineers say an iOS app can't open a custom HID device
  (developer.apple.com/forums/thread/756692). VITURE's SpaceWalker page says head tracking is off when
  the glasses are plugged straight into an iPhone too. On an iPad, Apple's engineers say a USB driver (DriverKit) can
  reach such a device (developer.apple.com/forums/thread/789712). That is a driver of its own and is not started.
- Tried by a tester with a Phantom Beast (iPhone 15 Pro, iOS 27.3, Pocket XR 0.2.5, 27 and 28 Dec 2026). In Anchor with
  Steady mode the screen stays put. In UltraWide the glasses give the iPhone 3840x1080 at 60 Hz, and Steady mode draws it
  as one picture. The switch takes the screen away for about a quarter of a second and the Space comes back by itself,
  both ways. The tester says UltraWide and Side mode work as intended. Whether Anchor was on in UltraWide is not known,
  nor is UltraWide in Desktop mode.
- The Phantom Beast has no cameras, the tester says. Nothing on iPhone uses the glasses' cameras.

## Web windows stay in the Space (0.2.6, 26 Dec 2026)

- First logs from a VITURE Beast (iPhone 15 Pro, iOS 27.3, 0.2.5): the Space opened on it at 1920x1200, 60 Hz. No screen
  size of 32:9 was ever offered; whether UltraWide was tried is not known. No Steady mode in either log.
- Accept all on Google's cookie page opened the Google app. WebKit tries an allowed address as an app link when the click
  counts as the user's, and the pointer's clicks do. Web windows now answer allow without app links
  (WebContent.allowInWindow). Not tried on a phone: the Simulator has no such apps.

## Head tracking blocked by Local Network (0.2.7, 27 Dec 2026)

- An iPad mini (iPad19,2, iPadOS 27.2.1) with an XREAL 1S on 0.2.5: the Space opened, both of the glasses' links were up
  (en3 169.254.2.10, en4 169.254.1.10), and every try at TCP 52998 got "No route to host", in both runs sent. The tester
  then turned on Local Network for Pocket XR and head tracking worked. The logs do not show whether iOS had asked.
- Until then the phone said head tracking "needs XREAL One glasses", which a 1S is, and nothing named Local Network.
- Now, when the link is up and five tries in a row are turned away, the phone shows a card with a button to Settings, and
  so does the Glasses setup check. The app also asks iOS for its reason, Apple's TN3179 way, and logs the answer.
- Not tried on a device: the Simulator has no Local Network setting.

## Frames inside web pages (for 0.2.8, 28 Dec 2026)

- A tester (iPhone 15 Pro, 0.2.6) opened Google's account panel from the profile picture, and none of its buttons did
  anything, Close included. The pointer's script ran in the page only, and an event sent to an <iframe> element never
  gets into the frame. Every version up to 0.2.7 has this, for any frame: sign-in boxes, embedded videos, some cookie
  notices. The link change in 0.2.6 did not touch it. That Google's panel is a frame is known from Google's pages, not
  seen in the tester's log.
- The script now runs in every frame, in a world of its own that pages can't reach. Over a frame it passes the point down
  with a one-time ticket, and the app runs the click, hover or scroll in the frame that hands the ticket back
  (WebContent.tickets). Typing goes to the frame clicked last. A frame that can't scroll further scrolls the page.
- The self-test clicks a button and types in a frame of another origin. Not tried on a phone or with Google's own panel.

## Paste (30 Dec 2026)

- A tester asked for a way to paste into a window. With Keyboard on, iOS's own Paste button shows beside it at the top. It
  puts the copied text into the focused window: the field clicked last on a web page, or the PC on a PC screen. Command V
  on a hardware keyboard does the same. Text only, and one way: copying out of a window is not in it.
- The self-test pastes into a page's field. The button itself, and a paste to a PC, are not tried on a phone.

## Only a real device can prove

- That a USB-C iPhone or iPad shows Pocket XR's own picture on the glasses (rather than mirroring), at what size
  and refresh, and whether 3840x1080 is offered after the glasses switch to 3D.
- **Whether iOS brings up the glasses' USB network** (Aura and One family, 169.254.2.x) and lets the app reach
  TCP 52998. This decides head tracking, Steady mode and PC VR on iOS. Untested.
- The Local Network prompt for that link, and the card shown when it is refused.
- Whether the picture stays on the glasses with the phone's screen blanked by the proximity sensor (Pocket mode).
- Anything about real glasses' head tracking quality, latency or stillness.

## CI minutes

The repo became public on 23 November 2026, so GitHub Actions minutes are free from then on. What follows is the history while it was private.


The repo is private, so macOS runs count against the organisation's free 2,000 Actions minutes a month at 10x.
By 22 Nov 2026 this repo had used about 138 macOS minutes in November by GitHub's count, which lags by a run or two (about 1,380 of the 2,000; charged $0). A full run takes about 5 minutes, so roughly 12 more fit this month; the allowance resets on 1 December. With no payment method on the organisation, runs stop when the minutes are
used up; nothing is charged. Making the repo public makes them free.
