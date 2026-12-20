#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swiftformat Sources Tests Package.swift --lint
swiftlint lint --strict --quiet
mkdir -p build/test-artifacts
swift build --configuration debug --product OpenMediaHUDGuard
debug_bin_dir="$(swift build --configuration debug --show-bin-path)"
OPENMEDIA_TEST_GUARD="$debug_bin_dir/OpenMediaHUDGuard" OPENMEDIA_TEST_ARTIFACTS="$PWD/build/test-artifacts" swift test
python3 scripts/hud-guard-probe.py "$debug_bin_dir/OpenMediaHUDGuard"
./scripts/package.sh
OPENMEDIA_TEST_APP="$PWD/build/OpenMedia.app" swift test --skip-build --filter packagedAdapterReturnsDecodableDataEvenWhenIdle
python3 - <<'PY'
import json
import plistlib
from pathlib import Path
contents = Path("build/OpenMedia.app/Contents")
info = plistlib.loads((contents / "Info.plist").read_bytes())
assert info["CFBundleIdentifier"] == "io.github.hawkff.OpenMedia"
assert (contents / "Resources/LICENSE").read_bytes() == Path("LICENSE").read_bytes()
assert (contents / "Frameworks/MediaRemoteAdapter.framework/MediaRemoteAdapter").is_file()
for name in ("mediaremote-adapter.pl", "LICENSE"):
    assert (contents / "Resources/SystemPlayer" / name).stat().st_size
assert info["CFBundleIconName"] == info["CFBundleIconFile"] == "AppIcon"
assert (contents / "Resources/AppIcon.icns").read_bytes().startswith(b"icns")
assert (contents / "Resources/Assets.car").stat().st_size > 0
catalog = contents / "Resources/Metadata.appintents/extract.actionsdata"
actions = json.loads(catalog.read_bytes())["actions"]
assert {"ConfigurePopupIntent", "OpenMediaFocus", "RevealTrackIntent"} <= actions.keys()
PY
python3 scripts/verify-imports.py --self-test
python3 scripts/verify-imports.py build/OpenMedia.app/Contents/MacOS/OpenMedia
python3 scripts/startup-probe.py .build/debug/OpenMedia build/OpenMedia.app/Contents/MacOS/OpenMedia
python3 scripts/menu-probe.py .build/debug/OpenMedia
codesign --verify --strict build/OpenMedia.app
