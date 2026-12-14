#!/usr/bin/env bash
# Verify the actual disk image, including macOS entitlement enforcement at exec.
set -euo pipefail
dmg=${1:?supply the signed DMG}
codesign --verify --strict --verbose=2 "$dmg"
volume="$(hdiutil attach -readonly -nobrowse -plist "$dmg" | python3 -c '
import plistlib
import sys

entities = plistlib.loads(sys.stdin.buffer.read())["system-entities"]
mount, = [entry["mount-point"] for entry in entities if "mount-point" in entry]
print(mount)
')"
trap 'diskutil eject "$volume"' EXIT
apps=("$volume"/*.app)
[[ ${#apps[@]} == 1 && -d "${apps[0]}" ]] || exit 1
codesign --verify --deep --strict --verbose=2 "${apps[0]}"
swift "$(dirname "$0")/check-dmg-launch.swift" "${apps[0]}"
