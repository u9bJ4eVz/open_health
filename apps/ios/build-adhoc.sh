#!/bin/bash
# Build locally for registered iPhones; this script never uploads to Apple.
set -euo pipefail

if [[ "${1:-}" == "--help" ]]; then
  cat <<'HELP'
TEAM_ID=YOURTEAMID BUNDLE_ID=your.existing.bundle.id \
PROFILE_PATH=/absolute/path/to/AdHoc.mobileprovision \
BUILD_FLAVOR=model-free bash apps/ios/build-adhoc.sh

BUILD_FLAVOR must be model-free or full-model. Choose the flavor matching your
existing installation; full-model requires its local private model/LibTorch inputs.
Optional: DEVICE_UDID (preflight profile membership), BUILD_NUMBER, OUTPUT_DIR.
Requires full Xcode 16+, Rust, XcodeGen, Python 3 and a matching distribution
identity/private key already available in this Mac's Keychain.
HELP
  exit 0
fi

fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ -n "${TEAM_ID:-}" ]] || fail "Set TEAM_ID to your signing team."
[[ -n "${BUNDLE_ID:-}" ]] || fail "Set BUNDLE_ID to the existing installed app identifier."
[[ -f "${PROFILE_PATH:-}" ]] || fail "Set PROFILE_PATH to the Ad Hoc .mobileprovision file."
case "${BUILD_FLAVOR:-}" in
  model-free) SPEC=project-ci.yml ;;
  full-model) SPEC=project.yml ;;
  *) fail "Explicitly set BUILD_FLAVOR=model-free or BUILD_FLAVOR=full-model." ;;
esac

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
APP="$REPO/apps/ios/OuraApp"
# Synced Documents folders can attach Finder metadata to .app bundles, breaking
# codesign. Keep default archives in a local cache, not in the source checkout.
OUTPUT="${OUTPUT_DIR:-$HOME/Library/Caches/OpenHealth/adhoc}"
[[ "$PROFILE_PATH" = /* ]] || PROFILE_PATH="$PWD/$PROFILE_PATH"
[[ "$OUTPUT" = /* ]] || OUTPUT="$PWD/$OUTPUT"
for tool in xcodebuild xcodegen rustup cargo python3 security codesign; do
  command -v "$tool" >/dev/null || fail "Missing $tool. See apps/ios/ADHOC.md."
done
xcodebuild -version >/dev/null 2>&1 || fail "Select full Xcode, not Command Line Tools (see ADHOC.md)."
[[ ! -e "$OUTPUT/OuraApp.xcarchive" && ! -e "$OUTPUT/export" ]] || fail "Output already contains a build. Choose a new OUTPUT_DIR to preserve it."

TASK_TMP="$(mktemp -d "${TMPDIR:-/tmp}/open-health-adhoc.XXXXXX")"
GENERATED="$APP/project-adhoc.yml"
[[ ! -e "$GENERATED" ]] || fail "A project-adhoc.yml already exists; finish that build first."
cleanup() { rm -f "$GENERATED"; rm -rf "$TASK_TMP"; }
trap cleanup EXIT
umask 077

security cms -D -i "$PROFILE_PATH" > "$TASK_TMP/profile.plist"
security find-identity -v -p codesigning > "$TASK_TMP/identities.txt"
DEVICE_ARGS=()
if [[ -n "${DEVICE_UDID:-}" ]]; then DEVICE_ARGS=(--device "$DEVICE_UDID"); fi
python3 "$REPO/tools/adhoc_options.py" profile --profile "$TASK_TMP/profile.plist" \
  --team "$TEAM_ID" --bundle "$BUNDLE_ID" "${DEVICE_ARGS[@]}" \
  --identities "$TASK_TMP/identities.txt" --out "$TASK_TMP/ExportOptions.plist"
PROFILE_UUID="$(/usr/libexec/PlistBuddy -c "Print :provisioningProfiles:$BUNDLE_ID" "$TASK_TMP/ExportOptions.plist")"
CERTIFICATE="$(/usr/libexec/PlistBuddy -c 'Print :signingCertificate' "$TASK_TMP/ExportOptions.plist")"

# Install only the caller-supplied profile needed by this archive.
PROFILE_DIR="$HOME/Library/MobileDevice/Provisioning Profiles"
mkdir -p "$PROFILE_DIR"
cp "$PROFILE_PATH" "$PROFILE_DIR/$PROFILE_UUID.mobileprovision"

if [[ "$BUILD_FLAVOR" == "full-model" ]]; then
  for resource in sleepstaging_2_6_0.ptl sleepstaging_2_6_0_classifier.bin cva_2_1_0.ptl automatic_activity_detection_3_1_11.ptl steps_motion_decoder_2_0_0.ptl illness_detection_0_5_1.ptl; do
    [[ -f "$REPO/notes/models/mobile/$resource" ]] || fail "Missing full-model input: $resource. Do not switch flavors silently."
  done
  for framework in libtorch libtorch_cpu libc10 libtorch_global_deps; do
    [[ -d "$REPO/apps/ios/libtorch-xcframeworks/$framework.xcframework" ]] || fail "Missing $framework.xcframework. Restore your local full-model build inputs."
  done
fi

bash "$REPO/apps/ios/build-xcframework.sh"
python3 "$REPO/tools/adhoc_options.py" spec "$APP/$SPEC" "$GENERATED"
cd "$APP"
xcodegen generate --spec project-adhoc.yml
mkdir -p "$OUTPUT"
BUILD_ARGS=()
if [[ -n "${BUILD_NUMBER:-}" ]]; then
  [[ "$BUILD_NUMBER" =~ ^[0-9]+$ ]] || fail "BUILD_NUMBER must be an integer."
  BUILD_ARGS=("CURRENT_PROJECT_VERSION=$BUILD_NUMBER")
fi
xcodebuild archive -project OuraApp.xcodeproj -scheme OuraApp -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$OUTPUT/OuraApp.xcarchive" \
  "DEVELOPMENT_TEAM=$TEAM_ID" "PRODUCT_BUNDLE_IDENTIFIER=$BUNDLE_ID" \
  CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$CERTIFICATE" \
  "PROVISIONING_PROFILE_SPECIFIER=$PROFILE_UUID" "${BUILD_ARGS[@]}"

ARCHIVED_APP="$OUTPUT/OuraApp.xcarchive/Products/Applications/OuraApp.app"
[[ -d "$ARCHIVED_APP" ]] || fail "Archive did not contain OuraApp.app."
if find "$ARCHIVED_APP" -type f \( -iname '*.db' -o -iname '*.sqlite' -o -iname '*.key' -o -iname '*.hex' \) -print -quit | grep -q .; then
  fail "Refusing export: the app bundle contains a database or key file. Inspect local resources."
fi
codesign --verify --deep --strict "$ARCHIVED_APP"
xcodebuild -exportArchive -archivePath "$OUTPUT/OuraApp.xcarchive" \
  -exportOptionsPlist "$TASK_TMP/ExportOptions.plist" -exportPath "$OUTPUT/export"
printf '\nAd Hoc export ready: %s/export\nInstall the IPA on a registered iPhone using Xcode or Apple Configurator.\n' "$OUTPUT"
