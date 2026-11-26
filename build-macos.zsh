#!/bin/zsh
set -eu

if (( $# != 2 )); then
  print -u2 "Usage: $0 /path/to/Viewer.app /path/to/new-output-directory"
  exit 64
fi

source_dir=${0:A:h}
viewer=${1:A}
output=${2:A}
[[ -x "$viewer/Contents/MacOS/sdl-freerdp" ]]
[[ ! -e "$output" ]]
app="$output/MSI Remote.app/Contents"
mouse_app="$app/Helpers/Magic Mouse Handoff.app/Contents"

mkdir -p "$app/MacOS" "$app/Resources" "$mouse_app/MacOS" "$mouse_app/Resources"
ditto "$source_dir/macos/Resources" "$app/Resources"
ditto "$viewer" "$app/Resources/Viewer.app"
cp "$source_dir/macos/Info.plist" "$app/Info.plist"
cp "$source_dir/mouse/Info.plist" "$mouse_app/Info.plist"
cp "$source_dir/mouse/"{run-handoff,handoff,mac-mouse,ubuntu-mouse} "$mouse_app/Resources/"
chmod +x "$app/Resources/"*.zsh "$mouse_app/Resources/"*
xcrun swiftc -swift-version 5 "$source_dir/macos/MSIRemote.swift" -o "$app/MacOS/MSIRemote"
xcrun swiftc -swift-version 5 "$source_dir/mouse/Hotkey.swift" -o "$mouse_app/MacOS/MagicMouseHotkey"
codesign --force --sign "${MSI_SIGN_IDENTITY:--}" "$mouse_app/.."
codesign --force --sign "${MSI_SIGN_IDENTITY:--}" "$app/.."
"$app/MacOS/MSIRemote" --self-test
