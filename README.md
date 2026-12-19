# Pocket XR for iPhone and iPad

On the [App Store](https://apps.apple.com/app/pocket-xr/id6837884413) since 19 December 2026 (0.2.5). Testers have
tried it with the XREAL One on an iPad (25 November 2026) and an iPhone (6 December 2026), and Mike with the XREAL Aura
on an iPhone; other glasses are not yet tried. The plan, with every Android feature and what iOS can match, is in
[docs/PLAN.md](docs/PLAN.md). What has and has not been proven is in [docs/STATUS.md](docs/STATUS.md).

## Try it

You need an iPhone 15 or later or an iPad with USB-C, and XR glasses that plug into it.

1. Get [Pocket XR on the App Store](https://apps.apple.com/app/pocket-xr/id6837884413).
2. Open Pocket XR and plug in your glasses.

If you joined the TestFlight test, install the App Store version instead. It replaces the test build.

If something is off, tap the gear and then Send logs to Mike, or
[open an issue](https://github.com/pocket-xr/pocket-xr-ios/issues).

Pocket XR is also on Android ([Google Play](https://play.google.com/store/apps/details?id=com.hayeco.flipspaces) and
[GitHub](https://github.com/pocket-xr/pocket-xr)), [Windows](https://github.com/pocket-xr/pocket-xr-windows),
[Mac](https://github.com/pocket-xr/pocket-xr-mac) and [Steam Deck](https://github.com/pocket-xr/pocket-xr-deck).
More at [pocket-xr.com](https://pocket-xr.com).

## Layout

- `Sources/PocketXRCore`: the shared core (glasses, head tracking, control link, the Space's maths), copied from
  Pocket XR for Mac so both stay the same. `Tests/` and `Checks/` are its tests.
- `App/`: the iOS app. Phase 0 is a probe: a test picture on the glasses, and a report of what iOS lets the app reach.
- `Tools/FakeGlasses`: a stand-in for the glasses' sensor stream, for the Simulator.
- `project.yml`: the Xcode project, made with [XcodeGen](https://github.com/yonaskolb/XcodeGen).

## Building

Needs a Mac with Xcode 26 (macOS Sequoia or later). CI on GitHub Actions does this on every push.

```bash
swift test                 # core tests
brew install xcodegen
xcodegen generate          # makes PocketXR.xcodeproj
open PocketXR.xcodeproj
```

In the Simulator, run `swift run FakeGlasses` on the Mac and launch the app with the arguments
`-PXRProbeHost 127.0.0.1` to see head tracking work against the fake stream.

## Licence

GPL-3.0, as Pocket XR on other platforms.

## Credits

PC screens use [moonlight-common-c](https://github.com/moonlight-stream/moonlight-common-c) (Moonlight's stream core,
GPLv3, with its `enet` and `nanors` parts, MIT), in `Native/moonlight/moonlight-common-c`, unchanged. Pairing and the
stream's set-up follow Pocket XR for Windows, itself ported from moonlight-android's NvHTTP and PairingManager (GPLv3).

PC VR uses [ALVR](https://github.com/alvr-org/ALVR)'s client core (MIT), version 21.0.0-dev14 with Pocket XR for
Android's patch, built by `scripts/build-alvr.sh`.
