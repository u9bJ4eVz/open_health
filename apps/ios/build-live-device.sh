#!/bin/bash
# Use the existing Xcode development identity for a direct live-device test build.
set -euo pipefail
fail() { printf '%s\n' "$*" >&2; exit 1; }
if [[ "${1:-}" == "--help" ]]; then
  printf '%s\n' 'TEAM_ID=YOURTEAMID BUNDLE_ID=your.existing.bundle.id BUILD_NUMBER=43 BUILD_FLAVOR=model-free bash apps/ios/build-live-device.sh' 'Requires existing Xcode account, matching development profile/key and registered iPhone. No TestFlight or simulator execution.'
  exit 0
fi
[[ -n "${TEAM_ID:-}" && -n "${BUNDLE_ID:-}" ]] || fail "Set the existing TEAM_ID and BUNDLE_ID."
[[ "${BUILD_NUMBER:-}" =~ ^[0-9]+$ ]] || fail "Set BUILD_NUMBER above the installed build."
case "${BUILD_FLAVOR:-}" in
  model-free) SPEC=project-ci.yml ;;
  full-model) SPEC=project.yml ;;
  *) fail "Explicitly choose BUILD_FLAVOR=model-free or full-model to match the installed app." ;;
esac
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
APP="$REPO/apps/ios/OuraApp"
OUTPUT="${OUTPUT_DIR:-$HOME/Library/Caches/OpenHealth/live-build-$BUILD_NUMBER}"
[[ "$OUTPUT" = /* ]] || OUTPUT="$PWD/$OUTPUT"
[[ ! -e "$OUTPUT/OpenHealth-$BUILD_NUMBER-development.ipa" ]] || fail "That IPA already exists; choose a new OUTPUT_DIR or build number."
[[ ! -e "$APP/project-live.yml" ]] || fail "Another live build has a generated spec; finish it first."
trap 'rm -f "$APP/project-live.yml"' EXIT
for tool in xcodebuild xcodegen python3 codesign ditto zip; do command -v "$tool" >/dev/null || fail "Missing $tool"; done
xcodebuild -version >/dev/null 2>&1 || fail "Select full Xcode before building."
if [[ ! -d "$REPO/apps/ios/OuraCore.xcframework" ]]; then bash "$REPO/apps/ios/build-xcframework.sh"; fi
python3 "$REPO/tools/adhoc_options.py" spec "$APP/$SPEC" "$APP/project-live.yml"
cd "$APP"
xcodegen generate --spec project-live.yml
xcodebuild build -project OuraApp.xcodeproj -scheme OuraApp -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$OUTPUT/DerivedData" \
  "DEVELOPMENT_TEAM=$TEAM_ID" "PRODUCT_BUNDLE_IDENTIFIER=$BUNDLE_ID" \
  "CURRENT_PROJECT_VERSION=$BUILD_NUMBER" CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY='Apple Development'
PRODUCT="$OUTPUT/DerivedData/Build/Products/Release-iphoneos/OuraApp.app"
codesign --verify --deep --strict "$PRODUCT"
if find "$PRODUCT" -type f \( -iname '*.db' -o -iname '*.sqlite' -o -iname '*.key' -o -iname '*.hex' \) -print -quit | grep -q .; then
  fail "Refusing export: app bundle contains a database or key file."
fi
STAGING="$(mktemp -d "${TMPDIR:-/tmp}/open-health-live.XXXXXX")"
trap 'rm -f "$APP/project-live.yml"; rm -rf "$STAGING"' EXIT
mkdir -p "$STAGING/Payload"
ditto --norsrc --noextattr "$PRODUCT" "$STAGING/Payload/OuraApp.app"
cd "$STAGING"
zip -q -X -r "$OUTPUT/OpenHealth-$BUILD_NUMBER-development.ipa" Payload
printf '\nSigned development IPA: %s/OpenHealth-%s-development.ipa\n' "$OUTPUT" "$BUILD_NUMBER"
printf '%s\n' 'Install on a registered iPhone using Xcode or Apple Configurator. This is development signing, not an Ad Hoc distribution profile.'
