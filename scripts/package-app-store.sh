#!/usr/bin/env bash
# Sign the archived Store target without applying its profile to SwiftPM targets.
set -euo pipefail
app="${1:?supply the unsigned App Store app}"
profile="${2:?supply the Mac App Store profile}"
package="${3:?supply the destination .pkg}"
team=6L9H6Q8CUF
bundle=com.adamdangoor.hackerbuddy
scripts="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

test -f "$app/Contents/MacOS/HackerBuddy"
test ! -e "$app/Contents/Frameworks/Sparkle.framework"
nm -gj "$app/Contents/MacOS/HackerBuddy" > "$tmp/symbols"
if grep -Eq 'SPU|HackerBuddyUpdates|UpdateCheckModel' "$tmp/symbols"; then
  echo "Unexpected updater symbols in App Store executable" >&2
  exit 1
fi

# Xcode-managed profiles cannot be selected with CODE_SIGN_STYLE=Manual.
# Bind the signing identity to the supplied profile before signing anything.
security cms -D -i "$profile" > "$tmp/profile.plist"
security find-identity -v > "$tmp/identities"
python3 - "$tmp" "$team" "$bundle" "$scripts/../hackerbuddy-macos/HackerBuddy-AppStore.entitlements" <<'PY'
import hashlib
import os
import pathlib
import plistlib
import re
import sys

directory, team, bundle, entitlements = sys.argv[1:]
root = pathlib.Path(directory)
profile = plistlib.loads((root / "profile.plist").read_bytes())
if profile["Name"] != os.environ["APP_STORE_PROVISIONING_PROFILE_NAME"]:
    sys.exit("Unexpected App Store profile name")
app_id = profile["Entitlements"]["com.apple.application-identifier"]
if team not in profile["TeamIdentifier"] or app_id != f"{team}.{bundle}":
    sys.exit("Unexpected team or bundle in the App Store profile")
certs = {hashlib.sha1(cert).hexdigest().upper() for cert in profile["DeveloperCertificates"]}
identities = re.findall(r'([A-F0-9]{40}) "([^"]+)"', (root / "identities").read_text())
for role, prefix in [("app", "Apple Distribution:"), ("installer", "3rd Party Mac Developer Installer:")]:
    matches = [digest for digest, name in identities
               if name.startswith(prefix) and name.endswith(f"({team})")
               and (role == "installer" or digest in certs)]
    if len(matches) != 1:
        sys.exit(f"Expected one matching {role} identity, found {len(matches)}")
    (root / role).write_text(matches[0])
text = pathlib.Path(entitlements).read_text()
values = plistlib.loads(text.replace("$(TeamIdentifierPrefix)", team + ".")
                         .replace("$(CFBundleIdentifier)", bundle).encode())
values["com.apple.application-identifier"] = app_id
values["com.apple.developer.team-identifier"] = team
(root / "entitlements.plist").write_bytes(plistlib.dumps(values))
PY

# The workflow creates secrets with umask 077. The installed profile and
# code signature must also be readable by users other than the installer.
umask 022
install -m 0644 "$profile" "$app/Contents/embedded.provisionprofile"
identity="$(cat "$tmp/app")"
for dylib in "$app"/Contents/Frameworks/*.dylib; do
  [[ -f "$dylib" ]] || continue
  codesign --force --sign "$identity" "$dylib"
done
codesign --force --sign "$identity" --entitlements "$tmp/entitlements.plist" "$app"
# Check the actual signed bundle before sending it to App Store Connect.
iconutil -c iconset "$app/Contents/Resources/AppIcon.icns" -o "$tmp/AppIcon.iconset"
test -s "$tmp/AppIcon.iconset/icon_512x512@2x.png"
if [[ -n "$(find "$app" \( -type f ! -perm -004 -o -type d ! -perm -005 \) -print)" ]]; then
  echo "App bundle includes files inaccessible to non-root users" >&2
  exit 1
fi
productbuild --component "$app" /Applications --sign "$(cat "$tmp/installer")" "$package"
pkgutil --check-signature "$package"
python3 "$scripts/check_appstore_provisioning.py" "$package" --team "$team" --bundle "$bundle"
