#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --configuration release
bin_dir="$(swift build --configuration release --show-bin-path)"
app="build/OpenMedia.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers"
install -m 755 "$bin_dir/OpenMedia" "$app/Contents/MacOS/OpenMedia"
install -m 755 "$bin_dir/OpenMediaHUDGuard" "$app/Contents/Helpers/OpenMediaHUDGuard"
install -m 644 Support/Info.plist "$app/Contents/Info.plist"
bash scripts/package-intents.sh "$app/Contents/Resources"
install -m 644 LICENSE "$app/Contents/Resources/LICENSE"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
bash scripts/package-player.sh "$app" "$work"
xcrun actool "$PWD/Support/AppIcon.icon" --compile "$work" \
    --app-icon AppIcon --standalone-icon-behavior all \
    --output-partial-info-plist "$work/icon.plist" \
    --platform macosx --minimum-deployment-target 13.0 --target-device mac \
    --output-format human-readable-text --warnings --notices
for resource in Assets.car AppIcon.icns; do
    if [[ ! -s "$work/$resource" ]]; then
        echo "Missing $resource from actool. Use Xcode 26.6 or newer." >&2
        exit 1
    fi
    install -m 644 "$work/$resource" "$app/Contents/Resources/$resource"
done

# Remove build paths from the debug maps before signing.
strip -S "$app/Contents/MacOS/OpenMedia" "$app/Contents/Helpers/OpenMediaHUDGuard"
codesign --force --sign - "$app/Contents/Helpers/OpenMediaHUDGuard"
codesign --verify --strict "$app/Contents/Helpers/OpenMediaHUDGuard"
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
printf '%s\n' "$app"
