#!/bin/bash
# Keep the optional system player out of the application's startup imports.
set -euo pipefail
app="$1"
work="$2"
revision=9e9dcbe4f05e322a35e818c256b3e960c3a74f28
archive="build/mediaremote-adapter-$revision.tar.gz"
digest=cc5825008976847b899f012bab27ebc80c2107fe34f5cace71fdc8468a847a2c
if [[ ! -f "$archive" ]]; then
    curl -fsSL --proto '=https' --proto-redir '=https' --max-time 120 \
        "https://codeload.github.com/ungive/mediaremote-adapter/tar.gz/$revision" -o "$work/adapter.tar.gz"
    echo "$digest  $work/adapter.tar.gz" | shasum -a 256 -c -
    mv "$work/adapter.tar.gz" "$archive"
fi
echo "$digest  $archive" | shasum -a 256 -c -
tar -xzf "$archive" -C "$work"
source_dir="$work/mediaremote-adapter-$revision"
cmake -S "$source_dir" -B "$work/player" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 \
    -DCMAKE_OSX_SYSROOT="$(xcrun --sdk macosx --show-sdk-path)" -DCMAKE_OBJC_COMPILER="$(xcrun --find clang)"
cmake --build "$work/player" --target MediaRemoteAdapter --parallel 4
framework=MediaRemoteAdapter.framework
mkdir -p "$app/Contents/Frameworks" "$app/Contents/Resources/SystemPlayer"
ditto "$work/player/$framework" "$app/Contents/Frameworks/$framework"
install -m 644 "$source_dir/bin/mediaremote-adapter.pl" "$source_dir/LICENSE" "$app/Contents/Resources/SystemPlayer/"
codesign --verify --strict "$app/Contents/Frameworks/$framework"
