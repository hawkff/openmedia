<p align="center">
  <img src="docs/icon.png" width="96" height="96" alt="">
</p>

<h1 align="center">OpenMedia</h1>

<p align="center">
  Control playback and customize the volume and brightness pop-ups on your Mac.
</p>

<p align="center">
  <a href="https://github.com/hawkff/openmedia/releases/latest">Download</a>
  · Apple silicon · macOS 13 or later
</p>

<p align="center">
  <img src="docs/screenshots/player.png" width="640"
       alt="Track artwork, playback controls and a timeline below the notch">
</p>

Keep album art beside your MacBook's notch. Click the cover to pause or
resume, or click the animated bars to open the player. On a screen without a
notch, the Notch style puts the player below the menu bar.

<p align="center">
  <img src="docs/screenshots/volume.png" width="640"
       alt="Volume meter on either side of the notch">
</p>

<details>
<summary>More screenshots</summary>

<p align="center">
  <img src="docs/screenshots/widgets.png" width="640"
       alt="Album art and animated bars beside the notch">
  <img src="docs/screenshots/banner.png" width="640"
       alt="New track banner">
  <img src="docs/screenshots/brightness.png" width="640"
       alt="Brightness meter below the notch">
  <img src="docs/screenshots/headphones.png" width="640"
       alt="Battery levels for each AirPod and the case">
  <img src="docs/screenshots/battery.png" width="640"
       alt="Mac battery level when you plug in">
</p>

<p align="center">
  <img src="docs/screenshots/settings-popups.png" width="48%"
       alt="Pop-up styles and preview">
  <img src="docs/screenshots/settings-keys.png" width="48%"
       alt="Volume and brightness key settings">
  <img src="docs/screenshots/settings-now-playing.png" width="48%"
       alt="Now Playing controls and notch widgets">
  <img src="docs/screenshots/settings-alerts.png" width="48%"
       alt="Headphone alerts and battery preview">
</p>

</details>

## Get started

Unzip `OpenMedia-arm64.zip` and drag OpenMedia to Applications. Apple hasn't
notarized this build. If macOS blocks it and you trust the download, open
**System Settings → Privacy & Security** and click **Open Anyway**.

On first launch, you'll see **Settings**. To get back there, click the
waveform in the menu bar and choose **Settings**.

- **Keys:** macOS handles the keys by default. For custom volume pop-ups,
  choose **OpenMedia** for the volume and mute keys and allow Accessibility
  access. Pick a style in **Pop-ups**.
- **Now Playing:** choose **Automatic** to follow the active player in macOS,
  including music in your browser.
- **Alerts:** turn on low battery warnings for your Mac or headphones.

Direct brightness and keyboard backlight controls require macOS 27.2.x.
For external displays, OpenMedia can show changes from BetterDisplay or Lunar.

## Build from source

With Xcode 26.6 or later and CMake installed, run `./scripts/package.sh` in
this repository. Open `build/OpenMedia.app`.

## License

Copyright © 2026 OpenMedia contributors. You can use, modify and distribute
OpenMedia under the [GNU GPL version 3 or later](LICENSE).

OpenMedia includes [MediaRemote Adapter][adapter] under its BSD 3-Clause
license.

[adapter]: https://github.com/ungive/mediaremote-adapter
