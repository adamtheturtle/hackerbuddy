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
# Gatekeeper can still hold the mounted app open after the demo exits.
eject_image() {
    local delay
    for delay in 1 2 4 8 16; do
        if diskutil eject "$volume"; then
            return 0
        fi
        sleep "$delay"
    done
    diskutil eject "$volume"
}
trap eject_image EXIT
apps=("$volume"/*.app)
[[ ${#apps[@]} == 1 && -d "${apps[0]}" ]] || exit 1
codesign --verify --deep --strict --verbose=2 "${apps[0]}"
buddy_kit="${BUDDY_KIT_DIR:-$(dirname "$0")/../DerivedData-Release/SourcePackages/checkouts/buddy-kit}"
swift "$buddy_kit/scripts/check-dmg-launch.swift" "${apps[0]}" HackerBuddy
