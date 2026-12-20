<p align="center">
  <img src="docs/icon.png" width="96" height="96" alt="">
</p>

<h1 align="center">OpenMedia</h1>

<p align="center">
  Control playback and customize the volume and brightness pop-ups on your Mac.
</p>

<p align="center">
  <a href="https://github.com/hawkff/openmedia/releases/latest">Download</a>
  · <a href="#install">Install</a> · Apple silicon · macOS 13 or later
</p>

<p align="center">
  <img src="docs/screenshots/player.png" width="640"
       alt="Track artwork, playback controls and a timeline below the notch">
</p>

Keep album art beside your MacBook's notch. Click the cover to pause or
resume, or click the animated bars to open the player. On a screen without a
notch, the Notch style puts the player below the menu bar.

## Screenshots

<p align="center">
  <img src="docs/screenshots/widgets.png" width="640"
       alt="Album art and animated bars beside the notch">
</p>

<p align="center">
  <img src="docs/screenshots/banner.png" width="640"
       alt="New track banner">
</p>

<p align="center">
  <img src="docs/screenshots/volume.png" width="640"
       alt="Volume meter on either side of the notch">
</p>

<p align="center">
  <img src="docs/screenshots/brightness.png" width="640"
       alt="Brightness meter below the notch">
</p>

<p align="center">
  <img src="docs/screenshots/headphones.png" width="640"
       alt="Battery levels for each AirPod and the case">
</p>

<p align="center">
  <img src="docs/screenshots/battery.png" width="640"
       alt="Mac battery level when you plug in">
</p>

<table>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/settings-popups.png"
           alt="Pop-up styles and preview">
    </td>
    <td width="50%">
      <img src="docs/screenshots/settings-keys.png"
           alt="Volume and brightness key settings">
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/settings-now-playing.png"
           alt="Now Playing controls and notch widgets">
    </td>
    <td width="50%">
      <img src="docs/screenshots/settings-alerts.png"
           alt="Headphone alerts and battery preview">
    </td>
  </tr>
</table>

## Install

Unzip `OpenMedia-arm64.zip` and drag OpenMedia to Applications.

For a fresh install, you can also download the latest release and verify its
checksum in Terminal:

```sh
(
  set -eo pipefail
  url=https://github.com/hawkff/openmedia/releases/latest/download
  zip=OpenMedia-arm64.zip
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  cd "$tmp"
  curl -fsSL "$url/$zip" -o "$zip"
  curl -fsSL "$url/SHA256SUMS" | awk -v file="$zip" '$2 == file' |
    shasum -a 256 -c -
  ditto -x -k "$zip" .
  mv -n OpenMedia.app /Applications/
)
```

Apple hasn't notarized this build. If macOS blocks it and you trust the
source, go to **System Settings → Privacy & Security → Open Anyway**.
Alternatively, remove the quarantine flag from OpenMedia alone:

```sh
xattr -rd com.apple.quarantine /Applications/OpenMedia.app
```

## Get started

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
