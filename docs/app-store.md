# Mac App Store release

HackerBuddy has a distinct `HackerBuddy-AppStore` target and shared scheme.
It uses the App Store sandbox entitlements and deliberately does not link Sparkle.
Direct-download builds continue to use the `hackerbuddy-macos` scheme.

## Required GitHub secrets

- `APPLE_DISTRIBUTION_CERT_P12_BASE64` containing the Apple Distribution and Mac Installer Distribution identities for the same team
- `APPLE_DISTRIBUTION_CERT_PASSWORD`
- `HACKERBUDDY_APP_STORE_PROVISIONING_PROFILE_BASE64`
- `HACKERBUDDY_APP_STORE_PROVISIONING_PROFILE_NAME`
- `ASC_KEY`, `ASC_KEY_ID`, and `ASC_ISSUER_ID`

The App Store workflow builds the unsigned store product on every push and pull request, then rejects any product containing `Sparkle.framework` or updater symbols.
Run **App Store** manually with **upload** unchecked to build and verify a signed installer without submitting it.
The workflow archives without signing so Swift packages inherit no profile.
It embeds the Xcode-managed distribution profile, signs the app and installer, then verifies the packaged app.
Only an explicit **upload** uses the App Store Connect key to send the verified package to Apple.
Before upload, the validator checks the signature, sandbox, profile expiration, distribution type, team and bundle identifier.
To check a locally exported App Store installer without uploading it, run

```sh
python3 scripts/check_appstore_provisioning.py /path/to/HackerBuddy.pkg --team 6L9H6Q8CUF --bundle com.adamdangoor.hackerbuddy
```

## App Review

Use the deterministic demo account so review never needs production credentials:

1. Launch HackerBuddy.
2. Open Settings → Accounts.
3. Add an account with the token `demo`.
4. Browse Tests, Questions, Interviews, People, and Teams.

The demo uses sanitized in-process fixtures and runs offline.
The `DemoSmokeTests` screenshot methods capture each primary screen in light and dark appearance for store metadata and review.

HackerBuddy's manifest `PrivacyInfo.xcprivacy` disables tracking and leaves `NSPrivacyCollectedDataTypes` empty.
Its HTTPS traffic uses exempt operating-system cryptography, recorded by `ITSAppUsesNonExemptEncryption=false`.
