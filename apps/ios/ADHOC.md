# Build and install directly on your iPhone

This redesign uses Today, Vitals and My Health around Open Health's existing measurements. It does not need TestFlight or an App Store upload. The source is portable: the development computer can edit it, and another Mac with Xcode can build it.

## First: preserve the existing installation

Use the **same app bundle identifier, Apple Developer team, application-identifier prefix and compatible Keychain access** as the app already connected to your ring. The upstream sample signing settings belong to the original author; do not use them unchanged. An update with the same identity can retain the existing sandbox. A different identity does not automatically get the old database or ring key.

Before installing the first update, use the app's existing **Your Ring → Help & Diagnostics → Export Raw Ring Data** action to save a recoverable copy. Back up your pairing key under your control as well (the pairing-key field can be revealed/copied). Do not uninstall the app or reset the ring. Never put your database, pairing key, signing certificate/private key or private model files in Git or send them to chat.

## One-time setup on the build Mac

1. Install/select full Xcode 16 or newer, open it once and finish its setup. The Command Line Tools package alone cannot build an iPhone app.
2. Have Git, the stable Rust toolchain, Python 3 and XcodeGen available. If using Homebrew, `brew install xcodegen` installs the project generator. No new Node/Python packages are needed by the direct-export helper.
3. In your paid Apple Developer account, register the iPhone's UDID and verify the app identifier has HealthKit enabled.
4. Create an **Ad Hoc provisioning profile** for that explicit app identifier and the intended registered devices. Download its `.mobileprovision` file.
5. Ensure the profile's **Apple Distribution certificate and its private key** are available in this Mac's Keychain. A certificate without its private key cannot sign. Use Xcode's account/certificate interface to manage your identity; the build script does not request passwords, create account assets, or upload credentials.

See [Apple's Ad Hoc profile instructions](https://developer.apple.com/help/account/provisioning-profiles/create-an-ad-hoc-provisioning-profile/) and [direct installation guidance](https://developer.apple.com/documentation/xcode/distributing-your-app-to-registered-devices).

## Build an IPA

Obtain this source ZIP or repository on the build Mac. In its root, run:

```sh
TEAM_ID=YOURTEAMID \
BUNDLE_ID=your.existing.bundle.id \
PROFILE_PATH=/absolute/path/to/OpenHealth-AdHoc.mobileprovision \
DEVICE_UDID=your_registered_iphone_udid \
BUILD_FLAVOR=model-free \
BUILD_NUMBER=43 \
bash apps/ios/build-adhoc.sh
```

Replace the example signing values with the existing app's identity. `DEVICE_UDID` is optional but recommended: it catches the wrong profile before building. Pick a build number above the currently installed build. The script refuses to overwrite an existing archive/export; set a fresh `OUTPUT_DIR` for another build.

**Choose the existing build flavor explicitly.** `model-free` matches the clean, model-free project. `full-model` uses the full local project and requires your existing private model/LibTorch inputs. Do not switch to model-free just to bypass missing model files if you currently rely on model-backed measurements. These inputs are not included in the source package. The script retains model resources when supplied, removes the optional personal seed database from its generated build specification, and checks the archive for database/key files before export.

The script validates profile metadata (team, exact app identifier, HealthKit, expiration, registered devices), checks that a matching signing identity/private key is available, rebuilds the Rust framework, generates the project, archives, verifies code signing, and exports a signed IPA. Xcode performs the authoritative signature and entitlement checks. Apple's command-line export method is `release-testing` (Ad Hoc), with destination `export`; there is no upload step.

Output: `~/Library/Caches/OpenHealth/adhoc/export/OuraApp.ipa` (or the IPA path printed by Xcode in that directory). Archives default to a local cache because synced Documents folders can attach Finder metadata to app bundles and break code signing. If overriding `OUTPUT_DIR`, choose a local folder outside file-provider/iCloud sync. The build may also compile the shared framework's simulator slice; it does **not** launch or run a simulator. Device testing is performed by the user on the live iPhone.

## Install without TestFlight

### First live build with the existing development identity

If the current app was installed through Xcode and a matching development identity/profile is already available, that identity can produce the first direct test build without creating a distribution certificate:

```sh
TEAM_ID=YOURTEAMID BUNDLE_ID=your.existing.bundle.id \
BUILD_NUMBER=43 BUILD_FLAVOR=model-free \
bash apps/ios/build-live-device.sh
```

This creates `~/Library/Caches/OpenHealth/live-build-43/OpenHealth-43-development.ipa`. It is **development-signed**, restricted to devices allowed by the development profile. The Ad Hoc command above remains a distinct distribution route and requires its Apple Distribution identity and Ad Hoc profile.

If signing from SSH fails with `errSecInternalComponent`, run the live-build command in Terminal on the build Mac and approve the local Keychain prompt. Unlock the login Keychain locally if necessary; do not send passwords or private keys to chat. No simulator is started by either build script.

### Installing the signed package

On any suitable Mac, connect/trust your registered iPhone, then install the exported IPA through **Apple Configurator** or **Xcode's Devices and Simulators / device-management interface**. The Mac must be trusted by the phone. Keep the same application identity to update the existing app.

If the iPhone is already paired to the build Mac, the command-line route for an exported app bundle is:

```sh
xcrun devicectl list devices
# Extract the signed IPA into an empty folder, then:
xcrun devicectl device install app --device YOUR_DEVICE_IDENTIFIER /path/to/Payload/OuraApp.app
```

Installation is distinct from testing. Open the updated app yourself, confirm history and ring connection, sync once, and explore the three tabs. Do not reset/re-pair if an update has a problem; preserve the old data and key while investigating.

A normal downloadable IPA link alone is not an iPhone installation mechanism. Browser-only wireless installation would additionally need a verified HTTPS hosting/installation-manifest setup. This package supports direct Mac-to-iPhone installation first.

## Checks without a simulator

On the development computer or the build Mac:

```sh
python3 -m unittest discover -s tools -p test_adhoc_options.py
python3 -m unittest discover -s tools -p test_epoch_time.py
swiftc -module-cache-path /tmp/open-health-swift-cache \
  apps/ios/OuraApp/HealthDisplay.swift tools/test_health_display.swift \
  -o /tmp/open-health-display-checks
/tmp/open-health-display-checks
swiftc -module-cache-path /tmp/open-health-swift-cache \
  apps/ios/OuraApp/CalendarHistory.swift apps/ios/OuraApp/HealthDisplay.swift apps/ios/OuraApp/Models.swift \
  apps/ios/OuraApp/SleepAnalysis.swift tools/health_db_test_support.swift \
  tools/test_health_models.swift -o /tmp/open-health-model-checks
/tmp/open-health-model-checks
bash -n apps/ios/build-adhoc.sh
node tools/test_sleep_charts.cjs
```

For device-only compiler verification on a Mac with Xcode, build the generated model-free project with `-destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO`. That verifies compilation but produces an **unsigned** app that cannot be installed. The signed export above is the installable artifact. The user has requested that no simulator be run for this work.

Unit and UI test sources are included for later use on an explicitly selected live device; no simulator test run is required by this installation guide.

## Live-device acceptance

- Today shows the correct day; older observations show their recorded dates.
- Vitals can select dates without substituting readings from another date.
- My Health exposes 7/14/30/90-day and All history, plus the existing 14-day sleep-debt window.
- Missing values display as missing; genuine zero activity remains zero.
- Saved sleep/activity reports, exports, settings, Apple Health and diagnostics remain accessible.
- Switching tabs while syncing does not start a second ring session.
- Large text, light/dark appearance and accessible labels remain usable.
- The update preserves the existing pairing and data.


## Build 44 refinement checks

The refinement host test uses the real Foundation sleep analysis without an iOS runtime:

```sh
swiftc -module-cache-path /tmp/open-health-swift-cache \
  apps/ios/OuraApp/CalendarHistory.swift apps/ios/OuraApp/HealthDisplay.swift apps/ios/OuraApp/Models.swift \
  apps/ios/OuraApp/SleepAnalysis.swift tools/health_db_test_support.swift \
  tools/test_health_refinements.swift -o /tmp/open-health-refinements
/tmp/open-health-refinements
cargo test -p oura-summary
```

When Rust source changes, rebuild `OuraCore.xcframework` before either live-device build helper. A previously generated framework may contain older calculations. The existing helper `apps/ios/build-xcframework.sh` compiles both architecture slices without launching a simulator. Build 44 changes the shared Rust activity summary and therefore requires a refreshed framework.

The app displays Fahrenheit, miles, feet/inches and pounds; persisted data and raw research exports retain their original SI units. Step counts now show individual estimated steps; the underlying MET-based estimate is not a direct pedometer count. Signal-derived sleep stages and sustained movement periods are explicitly estimates, distinct from Oura-model analysis and classified workouts.
