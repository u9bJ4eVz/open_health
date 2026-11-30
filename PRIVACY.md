# Public source and local data

This fork publishes application source and synthetic regression fixtures. The publication was prepared from upstream history with a new neutral-author commit, rather than publishing a private development checkout or its history.

Excluded from publication: health databases and exports, pairing keys, imported Health records, profiles and goals, sleep adjustments, travel/timezone history, cached summaries, screenshots, device identifiers, signing profiles/certificates, and private development notes. Runtime files are gitignored. Original upstream attribution remains intact.

Health and ring records remain in the app's local storage. Calendar history records the system timezone when the app refreshes; it does not request location. Historical travel before timezone recording needs an explicit local correction. Exact flight-time boundaries cannot be inferred from travel dates alone.

Supply your own signing team and bundle identifier. Do not publish a personal signed IPA or raw diagnostic/research exports with the source. A public fork and its activity are associated with the GitHub account that owns it; this source cleanup does not make that account anonymous.
