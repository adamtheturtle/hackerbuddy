# Releasing HackerBuddy

Direct-download releases are built only from `vMAJOR.MINOR.PATCH` tags.
The release workflow stamps the marketing version from the tag and uses the full Git commit count as its monotonically increasing build number.

## Required GitHub secrets

- `DEVELOPER_ID_APP_CERT_P12_BASE64`: base64 encoding of the PKCS#12 export containing the private key and the certificate for Developer ID Application.
- `DEVELOPER_ID_APP_CERT_PASSWORD`: password protecting that PKCS#12 file.
- `HACKERBUDDY_DEVELOPER_ID_PROVISIONING_PROFILE_BASE64`: base64 encoding of the profile for Developer ID distribution of `com.adamdangoor.hackerbuddy`, with iCloud key-value store access and the selected signing certificate.
  A registered-Mac development profile cannot be used for this release.
- `ASC_KEY`: base64-encoded App Store Connect API `.p8` key.
- `ASC_KEY_ID`: the API key ID.
- `ASC_ISSUER_ID`: the App Store Connect issuer UUID.
- `SPARKLE_PRIVATE_ED_KEY`: private EdDSA key exported by Sparkle's `generate_keys -x`; used only to sign update enclosures.
- `SPARKLE_PUBLIC_ED_KEY`: matching public EdDSA key.
  The workflow injects it into the tagged Release build as `SUPublicEDKey`.

The workflow deliberately supports only API-key notarization.
Do not add Apple ID/app-specific-password fallback credentials.

## Local release check

Never place credentials in the repository.
Import the Developer ID identity into a local keychain and either store notarization credentials with `notarytool store-credentials`, or export the same `ASC_*` variables used by CI.

```sh
version=1.0.0
build="$(git rev-list --count HEAD)"
scripts/validate-release-version.sh "$version" "$build" "v$version"

scripts/run-xcodebuild.sh ReleaseBuild.log build \
  -quiet \
  -showBuildTimingSummary \
  -project hackerbuddy-macos.xcodeproj \
  -scheme hackerbuddy-macos \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath DerivedData-Release \
  -resultBundlePath ReleaseBuild.xcresult \
  -onlyUsePackageVersionsFromResolvedFile \
  MARKETING_VERSION="$version" \
  CURRENT_PROJECT_VERSION="$build" \
  CODE_SIGN_IDENTITY=- \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO

SIGNING_IDENTITY='Developer ID Application: Name (TEAMID)' \
PROVISIONING_PROFILE=/path/to/HackerBuddy-DeveloperID.provisionprofile \
NOTARY_KEYCHAIN_PROFILE=hackerbuddy-notary \
scripts/package-and-notarize.sh \
  DerivedData-Release/Build/Products/Release/hackerbuddy-macos.app \
  "hackerbuddy-v$version.dmg"
```

The packaging script expands Xcode entitlement placeholders and validates the profile's distribution type, expiry, team, application identifier, certificate and restricted entitlements.
It embeds that profile before signing the app, including its team and application identifiers.
It signs nested Sparkle code before the app, signs the DMG, requires accepted notarization, staples the DMG, and checks both the app and DMG with Gatekeeper.
Before publication, `scripts/check-dmg-launch.sh` verifies both signatures and asks Launch Services to open the read-only image’s copy in demo mode.
The check verifies the new process and its bundle path before it stops the app.
It requires a logged-in macOS GUI session and fails if the app exits early or fails to finish launching within 30 seconds.

After notarization, `scripts/generate-appcast.sh` selects the resolved Sparkle version and verifies its tool archive against a pinned official SHA-256 before extracting it or writing the signing key.
It validates the tag, archive name, and download destination, signs the DMG enclosure, and publishes `hackerbuddy-appcast.xml` beside the DMG.
Preflight and CI check that the resolved tool version is supported and that signing accepts only validated input and trusted archives.
The direct-download workflow enables Sparkle’s installer service and grants access to its two bundle-specific Mach services during signing.
Tagged Release builds read the stable `releases/latest/download/hackerbuddy-appcast.xml` URL; ordinary Debug builds remain updater-free.
Before publication, the release workflow verifies the enclosure URL, byte count and Ed25519 signature against the DMG and the public key embedded in the app.
Set `HACKERBUDDY_APP_PATH` when signing a local build outside the release build directory.

## RankBuddy migration

The release workflow also publishes the original signed RankBuddy 1.1.3 feed as `appcast.xml`.
GitHub redirects the old repository URL to this repository.
Keeping that feed frozen prevents Sparkle from offering an app with a different bundle ID.
Users must install HackerBuddy manually and set up their accounts again.
