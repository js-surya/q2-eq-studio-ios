<p align="center">
  <img src="docs/screenshots/icon.png" width="128" height="128" alt="Q2 Studio app icon">
</p>

<h1 align="center">Q2 Studio</h1>

<p align="center"><strong>Playback &amp; EQ for Q2</strong></p>

<p align="center">
  Control your Shanling Q2 from iPhone and iPad. Tune its sound with
  <a href="https://github.com/DiamondBond/q2-eq-studio">EQ Studio</a>, or use
  <a href="https://github.com/DiamondBond/q2-deck">Deck</a> to browse your library and control playback.
</p>

<p align="center">
  <img alt="Platforms" src="https://img.shields.io/badge/platforms-iOS%20%7C%20iPadOS-blue">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6-orange">
  <img alt="SwiftUI" src="https://img.shields.io/badge/UI-SwiftUI-informational">
  <img alt="Data collected" src="https://img.shields.io/badge/data%20collected-none-brightgreen">
  <a href="LICENSE"><img alt="License: GPL-3.0" src="https://img.shields.io/badge/license-GPL--3.0-lightgrey"></a>
</p>

<p align="center">
  <a href="https://testflight.apple.com/join/FEpafpXF"><img alt="Join the beta on TestFlight" src="https://img.shields.io/badge/TestFlight-join%20the%20beta-0D96F6?logo=apple&logoColor=white"></a>
</p>

<p align="center">
  <img src="docs/screenshots/eq.png" width="180" alt="The EQ: a measurement under the curve, the bands below">
  <img src="docs/screenshots/presets.png" width="180" alt="Presets: recent and popular, filtered by kind">
  <img src="docs/screenshots/preset.png" width="180" alt="A preset's curve, read only, before Apply">
  <img src="docs/screenshots/response.png" width="180" alt="Response: a reviewer, a target and their measurements">
  <img src="docs/screenshots/about.png" width="180" alt="About: the developer and credits">
</p>

> This app talks to EQ Studio on the Q2 and does what EQ Studio's page does. Its EQ logic is EQ Studio's,
> ported to Swift with its tests, with the blessing of EQ Studio's and Q2 Theme Studio's authors. It's not
> affiliated with Shanling.

## Features

**Shape**
- The curve: drag a dot or the curve itself, double-tap to add a band, touch and hold to read it; a band's width (Q) in its card or the table
- Up to 30 bands (peak, low or high shelf, on both sides or one), Auto or fixed preamp, balance
- Bass and Treble as Poweramp's knobs, each band's own curve, bypass, undo and redo
- Haptics at each dB, at 0 dB and at the limits

**Find**
- AutoEq's presets for thousands of headphones and IEMs, searched by name and filtered by kind
- Each preset on its own page, its curve over yours, before **Apply** plays it
- **Response:** a reviewer's measurement from [squig.link](https://squig.link) under your EQ, a target, and **AutoEQ** to fit the bands to it

**Keep and share**
- The card's EQ folder: open, save, replace, delete
- Open a file, paste a preset's text or a Poweramp export
- For other apps: Wavelet, miniDSP biquads, impulse responses (.wav), a picture of the graph

**Yours**
- Hear it live, EQ on or off on the Q2, and what went wrong with a retry
- No Q2 at hand? **Try Without a Q2** edits the EQ on the phone, with Presets and Response
- Sign in by scanning the Q2's code or with its PIN; on your Wi-Fi or over [Tailscale](https://github.com/js-surya/q2-tailscale), whichever answers
- Light or dark, in EQ Studio's own colours: its blue, orange for a band on the right side alone, grey for a band off

## Deck and Mixtape

Tap the workspace name at the top to switch between **EQ Studio** and **Deck**. Choose the startup workspace in Settings.

<p align="center">
  <img src="docs/screenshots/deck.png" width="180" alt="Deck Now Playing: artwork, synced lyrics, lossless metadata, and transport controls">
  <img src="docs/screenshots/up-next.png" width="180" alt="Up Next queue: live search and drag-and-drop track reordering">
  <img src="docs/screenshots/mixes.png" width="268" alt="Mixes: Mixtape generators, start from library, and recent mixes">
</p>

<p align="center">
  <img src="docs/screenshots/deck-duo.png" width="420" alt="iPhone Duo adaptive split layout showing Library and Now Playing side by side">
  <img src="docs/screenshots/deck-ipad.png" width="428" alt="iPad Pro adaptive split layout with album artwork grid and Now Playing">
</p>

- **Now Playing & Queue:** Open [Deck](https://github.com/DiamondBond/q2-deck) on the Q2 under Library → Apps and connect with its QR code or address and PIN (on Wi-Fi or Tailscale). View synchronized or static lyrics below the artwork (tap a timed line to seek), drag tracks to reorder **Up Next** when Repeat All is active, and open **Live Q2** to mirror the player's screen and click wheel with haptics.
- **Library & Mixes:** Browse and search Songs, Albums, Artists, Genres, Folders, Playlists, and [Mixtape](https://github.com/DiamondBond/q2-mixtape) mixes across iPhone, iPhone Duo, and iPad layouts, with optional **Follow Q2 Accent** theming in Settings.
- **SyncLink Bluetooth:** Pair over BLE (**Settings → Find Nearby Q2** or **Library → Deck Connection**) to control Q2 playback and browse your cached offline library when away from Wi-Fi.
- **Dynamic Island, Lock Screen & Control Center:** Control Play/Pause, Next/Previous, and Favourites from the Lock Screen platter, compact/expanded Dynamic Island, and Control Center controls.
- **Siri & Shortcuts:** "Play or pause Q2 Studio", "Next track on Q2 Studio", "Previous track on Q2 Studio", and the same three as actions in the Shortcuts app.

With EQ Studio installed on the Q2's card, the native EQ Studio workspace can use the same Deck pairing
for live EQ and card presets. Open EQ Studio after pairing Deck. If the app already has a standalone EQ
pairing under a different address, choose **Settings → Use Deck for EQ** to switch. **Use Standalone EQ**
switches back to your saved standalone pairing whenever you want to open EQ Studio directly on the Q2.

The **Tone Generator** in EQ plays on this device or prepares a tone for **Library → Apps → EQ Studio → Tone
Generator** on the Q2. Q2 output needs EQ Studio 1.5 or later and firmware with screen support.

## Download

Join the **[TestFlight beta](https://testflight.apple.com/join/FEpafpXF)** on your iPhone or iPad: open the link on the
device and follow the steps. Q2 Studio is distributed through TestFlight (and later the App Store), or build it
yourself (below); [Releases](../../releases) list what changed in each version.

## Requirements

- A Shanling Q2 with [Q2 Pod](https://github.com/DiamondBond/q2-pod), plus [EQ Studio](https://github.com/DiamondBond/q2-eq-studio) and/or [Deck](https://github.com/DiamondBond/q2-deck) ([Mixtape](https://github.com/DiamondBond/q2-mixtape) optional for mixes)
- iOS / iPadOS 26 or later

## Build

You need Xcode 27 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
git clone https://github.com/js-surya/q2-eq-studio-ios.git
cd q2-eq-studio-ios
cp Config/Signing.xcconfig.example Config/Signing.xcconfig   # put your Apple Team ID in it
xcodegen generate
open EQStudio.xcodeproj
```

No Q2 at hand? Tap **Try Without a Q2** on the first screen. To test talking to a Q2, EQ Studio runs on a computer
too (its README, Building): start the app in the simulator with `EQS_LINK=<the link EQ Studio prints>` and it signs in.

Run the tests and the build before a pull request:

```sh
scripts/test.sh
```

## Project layout

| Path | What's there |
|---|---|
| `Packages/EQCore` | The EQ logic, as a Swift package: EQ Studio's `web/eq.js` (a preset's text, the Q2's limits, the curve), `formats.js`, `poweramp.js`, `squig.js` and `fit.js`, each with its tests, which also read back every AutoEq preset |
| `App/` | The app: EQ Studio, Deck player/library, Mixtape, SyncLink Bluetooth, Live Q2 remote, and Settings |
| `AppTests/` | The app's tests: Deck's client and library against Deck's documented API, through a local stand-in for Deck (`StubDeck`) |
| `Widgets/` | WidgetKit extension for Dynamic Island, Lock Screen Live Activities, and Control Center controls |
| `Shared/` | Shared `DeckActivityAttributes` and `AppIntents` (`DeckPlaybackIntent`, `OpenDeckIntent`) |
| `Config/` | Build settings; your signing team goes in `Signing.xcconfig` (gitignored) |
| `docs/` | Screenshots, the [privacy policy](docs/PRIVACY.md) and the [App Store notes](docs/APP_STORE.md) |

## Privacy

The app collects no data: no analytics, tracking or ads, and no server of its own. It talks only to:

- **EQ Studio and Deck on your Q2**, at the addresses you scan or type
- **squig.link**, for the measurements and targets you pick
- **GitHub**, for AutoEq's preset list while you try the app without a Q2

Details are in the [privacy policy](docs/PRIVACY.md).

## Contributing

Bug reports and ideas are welcome. Please use the [issue forms](../../issues/new/choose), and see
[CONTRIBUTING.md](.github/CONTRIBUTING.md) before opening a pull request.

## Credits

Made with ❤️ by [Surya JS](https://github.com/js-surya).

- **[EQ Studio](https://github.com/DiamondBond/q2-eq-studio)** & **[Deck](https://github.com/DiamondBond/q2-deck)** by [DiamondBond](https://github.com/DiamondBond), GPL-3.0: EQ/Deck/Mixtape integration, APIs, and app icon
- **[Q2 Pod](https://github.com/DiamondBond/q2-pod)** by DiamondBond and its contributors: the firmware powering EQ Studio, Deck, and SyncLink
- **Q2 Theme Studio** by [tyleree](https://github.com/tyleree), GPL-3.0: EQ Studio's EQ, whose logic `EQCore` ports
- **[AutoEq](https://github.com/jaakkopasanen/AutoEq)** by Jaakko Pasanen, MIT: the presets ([licence](Packages/EQCore/Tests/EQCoreTests/AUTOEQ-LICENSE.txt))
- **[squig.link](https://squig.link)** and its reviewers: the measurements and targets
- **PEQdB Studio** and **[File Browser](https://github.com/group-a-study/q2-filebrowser)**, as EQ Studio credits them

## Licence

GPL-3.0-only ([LICENSE](LICENSE)), as EQ Studio is. Its authors allow it to be distributed through TestFlight and the
App Store. The icon is EQ Studio's: if you publish your own build, please use a different name and icon.

Report security problems privately; see [SECURITY.md](.github/SECURITY.md). Everyone taking part follows the
[code of conduct](.github/CODE_OF_CONDUCT.md).
