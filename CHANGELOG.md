# Changelog

## Unreleased

### Changed
- Show time asleep in hours/minutes and enable the existing signal sleep estimator when ring/model stages are absent and both heart-rate and motion cover the night.
- Apply charcoal cards, quiet labels, warm accents and proportional type across tabs, reports and profile.
- Display Fahrenheit temperatures (including correctly scaled deviations), miles, and labeled US profile inputs with SI persistence.
- Browse Vitals with adjacent-day controls and a saved-day rail.
- Organize the iPhone app into Today, Vitals and My Health while retaining existing measurements, reports and local sync.
- Use scalable system typography, native tab navigation and semantic light/dark colors.
- Keep observation dates visible and break nightly chart lines across missing days.

### Fixed
- Exclude workout-covered minutes from other movement rows and activity exports; retain partial bouts outside workouts and use the same interval union for movement totals.
- Apply and reset sleep-window edits in model-free builds, with visible save/refresh failures.
- Stop unclassified naps from discarding recorded main nights; union overlapping sleep intervals and use one main night per date for a strictly prior 30-day symptom baseline.
- Trim terminal awake/activity tails when sustained observed movement supports getting up; distinguish final awakening from the in-bed boundary.
- Preserve date-specific timezone/DST offsets for sleep and timestamped activity, including private historical travel corrections.
- Display recorded naps separately with time asleep and access to their own stages/signals.
- Native model-free builds now invoke the existing shared sleep estimator, enabling its sleep score and debt inputs when recorded coverage supports an estimate. Ring-authored stages take precedence and reboot epochs stay isolated.
- Ring sync explicitly requests automatic daytime/exercise/resting HR, oxygen, steps and CVA PPG feature modes and logs firmware refusals.
- Read-only Apple Health integration can supply workouts, active energy and overnight oxygen/breathing after native user consent. Imports stay separate from ring exports and retain their source.
- Active calories lead activity cards/reports/history. Imported-only dates are navigable and overlapping workout sources are reconciled.
- Remove hundreds-rounding from shared step estimates and thousands abbreviations from activity reports.
- Use total-MET thresholds for activity minutes, canonicalize overlapping minute records and expose sustained recorded movement periods independently from model-classified workouts.
- Keep missing activity data distinct from measured inactivity; never stage sleep from missing motion or long signal gaps.
- Missing activity values no longer appear as measured zeros in the legacy day preview.
- Separate latest heart-rate readings from nightly resting-heart-rate history.

### Added
- Portable direct-install Ad Hoc export with provisioning preflight and no TestFlight upload.
- Focused formatting/date/provisioning tests and live-device navigation test sources.
