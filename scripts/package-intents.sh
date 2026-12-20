#!/bin/bash
set -euo pipefail

resources="$1"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
source="$PWD/Sources/OpenMedia/PopupIntents.swift"
sdk=$(xcrun --sdk macosx --show-sdk-path)
compiler=$(xcrun --find swiftc)
target="$(uname -m)-apple-macosx13.0"
printf '%s\n' '["AppIntent","AppEnum","SetFocusFilterIntent"]' >"$work/protocols.json"
printf '%s\n' "$source" >"$work/sources"
printf '%s\n' "$work/intents.swiftconstvalues" >"$work/values"

# Package builds do not embed the system's action catalog in the app bundle.
xcrun swiftc -c -parse-as-library -whole-module-optimization -module-name OpenMedia \
    -o "$work/intents.o" -swift-version 6 -target "$target" -sdk "$sdk" \
    -Xfrontend -const-gather-protocols-file -Xfrontend "$work/protocols.json" \
    -Xfrontend -emit-const-values-path -Xfrontend "$work/intents.swiftconstvalues" "$source"
mkdir -p "$resources" "$work/export"
xcrun appintentsmetadataprocessor --toolchain-dir "${compiler%/usr/bin/swiftc}" \
    --sdk-root "$sdk" --xcode-version "$(xcodebuild -version | awk '/Build version/{print $3}')" \
    --module-name OpenMedia --platform-family macOS --deployment-target 13.0 \
    --target-triple "$target" --source-file-list "$work/sources" \
    --swift-const-vals-list "$work/values" --output "$work/export"
test -s "$work/export/Metadata.appintents/extract.actionsdata"
ditto "$work/export/Metadata.appintents" "$resources/Metadata.appintents"
