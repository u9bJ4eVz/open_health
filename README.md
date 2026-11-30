# Open Health — native iPhone fork

A community fork of [Th0rgal/open_health](https://github.com/Th0rgal/open_health), using the [open_oura](https://github.com/Th0rgal/open_oura) ring engine. Original attribution and license are retained below.

This fork adds Today / Vitals / My Health navigation, US display units, persistent Apple Health workout imports with calorie contributions, daily sleep/debt history, nap details, and historical timezone support. It works without private model files; unavailable readings remain unavailable. Signal-derived stages are algorithmic interpretations, not independently validated measurements.

Source only: no personal health records, pairing keys, signing certificates, private travel history or device configuration are included. Supply your own developer team and bundle identifier when building; see [direct-device build instructions](apps/ios/ADHOC.md). Updates to an existing installation must retain that installation's identity to preserve local data.

Private calendar policy, generated timezone offsets, sleep adjustments, profile and import caches stay beside the local database and are gitignored. Historical travel cannot be inferred without a previously recorded timezone or a user correction.

## Upstream documentation

# Open Health

Your health data, on your own devices.

A native iOS app and local web dashboard for Oura: sleep, activity, heart rate,
HRV and long-term trends. Built with SwiftUI and Rust, with direct Bluetooth sync
and on-device analysis.

<p align="center">
  <img src="docs/screenshots/overview.png" width="32%" alt="Daily overview with sleep, activity and vital trends" />
  <img src="docs/screenshots/sleep.png" width="32%" alt="Sleep report with sleep stages and overnight signals" />
  <img src="docs/screenshots/activity.png" width="32%" alt="Activity report with movement, steps and workouts" />
</p>

<p align="center"><sub>iOS · Overview, sleep and activity · Real data from a Ring 5, July 2026</sub></p>

The web dashboard also brings together local blood reports and DNA analysis.
Ring communication and portable algorithms are powered by
[open_oura](https://github.com/Th0rgal/open_oura).

## Get started

**iOS** — [Build with Xcode](apps/ios/TESTFLIGHT.md) or [Xcode Cloud](apps/ios/XCODE_CLOUD.md).

**Web** — Run locally, then open [localhost:8090](http://127.0.0.1:8090):

```sh
cargo run --release -p oura-cli -- dashboard
```

[Dashboard guide](dashboard/README.md) · [Algorithms](docs/algorithms/README.md) · [Architecture](docs/clients-web-and-ios.md)

MIT licensed. See [LICENSE](LICENSE).
