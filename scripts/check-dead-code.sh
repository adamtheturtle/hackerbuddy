#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
periphery="${1:-periphery}"

# Periphery's Xcode reader expects project.pbxproj. Let Xcode read project.xcproj
# and build a fresh index so deleted files cannot leave stale references.
if [[ -n "${2:-}" ]]; then
  # CI supplies the fresh Full build from earlier in this job.
  derived_data="$2"
else
  derived_data="$(mktemp -d)"
  trap 'rm -rf "$derived_data"' EXIT
  xcodebuild build-for-testing \
    -quiet \
    -project hackerbuddy-macos.xcodeproj \
    -scheme hackerbuddy-macos \
    -testPlan Full \
    -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath "$derived_data" \
    -onlyUsePackageVersionsFromResolvedFile \
    COMPILER_INDEX_STORE_ENABLE=YES \
    CODE_SIGNING_ALLOWED=NO
fi

index="$derived_data/Index.noindex/DataStore"
if ! compgen -G "$index/v*/units/*.o-*" > /dev/null; then
  echo "error: Xcode produced no indexed object files in $index" >&2
  exit 1
fi

config="$derived_data/periphery.json"
jq -n --arg index "$index" '{
  indexstores: [$index],
  plists: ["hackerbuddy-macos/Info.plist"],
  xibs: [],
  xcdatamodels: [],
  xcmappingmodels: [],
  test_targets: ["hackerbuddy-macosTests", "hackerbuddy-macosUITests"]
}' > "$config"

"$periphery" scan --strict --disable-update-check --generic-project-config "$config"
