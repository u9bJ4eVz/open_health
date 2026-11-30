import Foundation

// ── the shared build_summary() JSON, decoded (same contract as the web client) ──
// SIBLING CLIENT: the web dashboard (dashboard/web/app.js) renders the SAME summary
// JSON. A user-facing change here usually belongs there too — see the feature map in
// docs/clients-web-and-ios.md. New computed fields go in crates/oura-summary; new
// models get an on-device path (TorchBridge.mm + *Model.swift) AND a Python runner.

struct Trend: Codable {
    var series: [Double] = []
    var latest: Double? = nil
    var baseline: Double? = nil
    var delta_pct: Double? = nil
}
struct LatestVital: Codable {
    var latest: Double?
    var date: String?
    var hm: String?
    var at_unix: Int64?
}
struct Vitals: Codable { var hrv = Trend(); var rhr = Trend(); var hr: LatestVital? }
// per-night raw signal series (from build_summary event accumulation — present in BOTH
// the model-free and on-device builds; each covers the whole night so index→time is a
// shared axis across lanes). Feeds the polysomnograph lanes.
struct NightSeries: Codable {
    var hr: [Double] = []
    var hrv: [Double] = []
    var spo2: [Double] = []
    var temp: [Double] = []
    var motion_time: [Double]? = nil
    var temp_span: [Double]? = nil
    var motion: [Double] = []
}
// Timestamped `[unix_s, value]` pairs per signal from `build_summary` (`series_t`).
struct NightTimedSeries: Codable {
    var hr: [[Double]] = []
    var hrv: [[Double]] = []
    var spo2: [[Double]] = []
    var temp: [[Double]] = []
    var motion: [[Double]] = []
}
struct NightRow: Codable, Identifiable {
    var date: String?; var ymd: String?; var start_ds: Int64?; var end_ds: Int64?
    var raw_start_ds: Int64?; var raw_end_ds: Int64?; var bedtime_adjusted: Bool?
    var bedtime_manual: Bool?
    var raw_start: String?; var raw_end: String?
    var start: String?; var end: String?
    // supplied by the shared brain: the morning you woke (day the night belongs to),
    // absolute bounds, and how the ring clock was tied to wall time for this night.
    var timezone_id: String? = nil
    var wake_ymd: String?; var start_unix: Int64?; var end_unix: Int64?; var clock_source: String?
    var in_bed_h: Double?; var hrv_ms: Double?; var rhr: Double?
    var skin_temp: Double?; var spo2_mean: Double?
    // model-derived (present once the hypnogram runner is wired): per-30s stage codes
    // 1=deep 2=light 3=rem 4=wake, the stage percentages, and efficiency.
    var deep_pct: Double?; var light_pct: Double?; var rem_pct: Double?
    var wake_pct: Double?; var efficiency: Double?
    var stages: [Int]? = nil
    var stages_full: [Int]? = nil
    var oxygen_source: String? = nil
    var signal_coverage_pct: Double? = nil
    var staging_source: String? = nil
    /// The official app's main chart: 30 s stages folded into 5-minute blocks.
    var stages_5min: [Int]? = nil
    /// Wall-clock start (unix s) of the first NSSA epoch.
    var stages_t0_unix: Double? = nil
    var staging_coverage_pct: Double? = nil
    var staging_complete: Bool? = nil
    var captured_unix: Int64? = nil
    var stagingKey: String { "\(start_ds ?? 0):\(start_unix ?? captured_unix ?? 0)" }
    var hypnogram: [Int]? { stages_full ?? stages }
    /// Stages for metrics: Oura's hypnograms verbatim, our signal estimate smoothed
    /// (mirrors oura-summary's is_oura_staging / smooth_stages split).
    var analysisStages: [Int] {
        let st = hypnogram ?? []
        return Sleep.isOuraStaging(staging_source) ? st : Sleep.smooth(st, 5)
    }
    var stagingComplete: Bool { staging_complete ?? (hypnogram?.allSatisfy { (1...4).contains($0) } ?? false) }
    var durationS: Double {
        if let start_unix, let end_unix { return Double(end_unix - start_unix) }
        return (in_bed_h ?? 0) * 3600
    }
    var series: NightSeries? = nil
    var series_t: NightTimedSeries? = nil
    var autonomic: StageAutonomic? = nil
    /// Nightly respiratory rate (breaths/min), the ring's own per-window estimate.
    var breath_rate: Double? = nil
    var sleep_score: SleepScore? = nil
    var id: String { (date ?? "") + (start ?? "") }
    var hasHypnogram: Bool { (hypnogram?.count ?? 0) > 1 }
    var isBedtimeManual: Bool { bedtime_manual ?? false }
    var hasSignals: Bool {
        !(series_t?.hr.isEmpty ?? true) || !(series?.hr.isEmpty ?? true)
            || !(series_t?.motion.isEmpty ?? true) || !(series?.motion.isEmpty ?? true)
    }
}
/// One component of the literature-based sleep score, with the paper behind it.
struct SleepScoreComponent: Codable, Identifiable {
    var key: String
    var score: Double
    var weight: Double
    var detail: [String: JSONValue]?
    var id: String { key }
    var label: String {
        switch key {
        case "duration": return "duration"
        case "efficiency": return "efficiency"
        case "onset_latency": return "time to fall asleep"
        case "waso": return "awake during the night"
        case "awakenings": return "awakenings"
        case "architecture": return "stage balance"
        case "physiology": return "heart & HRV"
        default: return key
        }
    }
    var source: String? {
        if case .string(let text)? = detail?["source"] { return text }
        return nil
    }
}

/// A sleep score computed from published norms rather than from Oura's model — every
/// threshold in it traces to a paper. See `oura-summary/src/sleep_score.rs`.
struct SleepScore: Codable {
    var score: Double
    var components: [SleepScoreComponent] = []
    var basis: String?
}

/// Minimal JSON value, so a component's `detail` can be carried through and read
/// without the app needing to know every key the Rust side might add.
enum JSONValue: Codable {
    case string(String), number(Double), bool(Bool), array([JSONValue]), null
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .null }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
    var text: String {
        switch self {
        case .string(let v): return v
        case .number(let v): return v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
        case .bool(let v): return v ? "yes" : "no"
        case .array(let v): return v.map(\.text).joined(separator: "–")
        case .null: return "—"
        }
    }
}

struct DailyStat: Codable { var active_kcal: Double?; var total_kcal: Double?; var steps: Double?; var distance_m: Double? }
struct ActivityMinutes: Codable {
    var active_min: Int; var light_min: Int; var peak_met: Double
}
struct MovementPeriod: Codable, Identifiable {
    var day: String; var start: String; var end: String; var duration_min: Int; var mean_met: Double; var source: String
    var id: String { day + start }
    var label: String { mean_met >= 3 ? "Active movement" : "Light movement" }
}
struct Profile: Codable { var sex: String?; var age: Double?; var height_m: Double?; var weight_kg: Double?; var ring_size: Double? }
// a detected activity session (on-device automatic_activity_detection)
struct WorkoutSession: Identifiable, Codable {
    let start: String; let end: String; let durationMin: Int; let label: String; let isWorkout: Double
    var externalID: String? = nil
    var startUnix:Double? = nil
    var endUnix:Double? = nil
    var activeKcal: Double? = nil
    var contributionByDay: [String:Double]? = nil
    var id: String { start + label }
    var dayLabel: String { String(start.prefix(10)) }      // YYYY-MM-DD
    var startHM: String { String(start.suffix(5)) }        // HH:MM
}
struct Cardio: Codable { var vascular_age: Double?; var chronological_age: Double?; var pwv_ms: Double?; var segments: Int? }
struct Fitness: Codable { var vo2max: Double? }
struct SleepDebtDay: Codable, Identifiable {
    var date: String
    var total_sleep_min: Double?
    var sleep_need_min: Double
    var shortfall_min: Double?
    var cumulative_debt_min: Double?
    var valid_days: Int
    var id: String { date }
}
struct SleepDebtSummary: Codable {
    var personal_average_h: Double? = nil
    var baseline_days: Int? = nil
    var need_personalized: Bool? = nil
    var debt_min: Double = 0
    var recent_shortfall_min: Double = 0
    var valid: Bool = false
    var need_h: Double = 8
    var valid_days: Int = 0
    var window_days: Int = 14
    var state: String = "none"
    var days: [SleepDebtDay] = []
}
struct Device: Codable {
    var serial: String?; var firmware: String?
    var battery_pct: Int?
    var battery_v: Double?
    var battery_recorded: String?
    var battery_recorded_hm: String?
    var battery_fresh_hours: Double?
    var days_of_data: Double?; var elapsed_days: Double?
    var observed_days: Int?; var observed_coverage_days: Double?
    var nights: Int?
    var total_events: Int?; var raw_events: Int?; var decoded_events: Int?
    var synced: String?; var synced_hm: String?
}
// Symptom Radar (on-device illness detection). Mirrors the web summary's `illness`
// block; computed on-device by IllnessModel so it isn't part of the FFI JSON.
struct IllnessBiomarker: Identifiable, Codable {
    let type: String        // AverageBreath | LowestHeartRate | AverageHrv | TemperatureDeviation
    let value: Double
    let lower: Double
    let upper: Double
    let indicatesSymptoms: Bool
    let reason: String?     // "ELEVATED" | "DECREASED" | nil
    var id: String { type }
}
struct IllnessResult: Codable {
    var available: Bool
    var status: String          // NO_SIGNS | MINOR_SIGNS | MAJOR_SIGNS | MISSING_LAST_NIGHT_SLEEP | MISSING_SLEEP_DATA
    var trafficLight: String     // NO_SIGNS | MINOR_SIGNS | MAJOR_SIGNS
    var score: Double
    var decision: Int
    var date: String
    var daysWithData: Int
    var biomarkers: [IllnessBiomarker]
}

/// Per-boot ring clock diagnostics from the shared brain (`clock` in the summary JSON).
struct ClockEpoch: Codable {
    var min_ds: Int64?; var max_ds: Int64?; var span_h: Double?
    var capture_min: Int64?; var capture_max: Int64?
    var anchors: Int?; var anchor_sources: [String]?; var latest_anchor_unix: Int64?
}
struct UndatedReasonEntry: Codable, Equatable {
    var reason: String?
    var count: Int?
    var span_h: Double?
    var recoverable: Bool?
    var message: String?
}
struct ClockDiag: Codable {
    var epochs: [ClockEpoch] = []
    var warnings: [String] = []
    var undated_reason_entries: [UndatedReasonEntry] = []
    var undated_nights: [UndatedNight] = []
    var undated_reasons: [String: Int]? {
        var counts: [String: Int] = [:]
        for entry in undated_reason_entries {
            guard let reason = entry.reason, let count = entry.count else { continue }
            counts[reason, default: 0] += count
        }
        return counts.isEmpty ? nil : counts
    }

    enum CodingKeys: String, CodingKey {
        case epochs, warnings, undated_reasons, undated_nights
    }

    init(epochs: [ClockEpoch] = [], warnings: [String] = [],
         undated_reasons: [UndatedReasonEntry] = [], undated_nights: [UndatedNight] = []) {
        self.epochs = epochs
        self.warnings = warnings
        self.undated_reason_entries = undated_reasons
        self.undated_nights = undated_nights
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        epochs = (try? c.decodeIfPresent([ClockEpoch].self, forKey: .epochs)) ?? []
        warnings = (try? c.decodeIfPresent([String].self, forKey: .warnings)) ?? []
        if let arr = try? c.decodeIfPresent([UndatedReasonEntry].self, forKey: .undated_reasons) {
            undated_reason_entries = arr
        } else if let dict = try? c.decodeIfPresent([String: Int].self, forKey: .undated_reasons) {
            undated_reason_entries = dict.keys.sorted().map { k in
                UndatedReasonEntry(reason: k, count: dict[k])
            }
        } else {
            undated_reason_entries = []
        }
        undated_nights = (try? c.decodeIfPresent([UndatedNight].self, forKey: .undated_nights)) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(epochs, forKey: .epochs)
        try c.encode(warnings, forKey: .warnings)
        try c.encode(undated_reason_entries, forKey: .undated_reasons)
        try c.encode(undated_nights, forKey: .undated_nights)
    }
}
struct UndatedNight: Codable {
    var start_ds: Int64?; var end_ds: Int64?; var in_bed_h: Double?
    var captured_unix: Int64?; var source: String?
    var reason: String?; var recoverable: Bool?
}
struct ActivitySample: Codable { var unix: Int64; var met: Double; var kcal: Double; var ringObserved: Bool? = nil }
struct MovementTotal { var moving: Int; var inactive: Int; var active: Int }

struct Summary: Codable {
    var analysis_digest: String? = nil
    var analysis_version: Int? = nil
    var digest: String?
    var device: Device?
    var nights: [NightRow] = []
    var calendar_offsets: [CalendarHistory.Span] = []
    var clock: ClockDiag?
    var vitals = Vitals()
    var activity_samples: [ActivitySample] = []
    var activity_profile: [String: [Double]] = [:]   // date → 96 × 15-min mean MET-above-rest
    var activity_daily: [String: DailyStat] = [:]     // date → steps / active-kcal / total-kcal
    var energy_sources: [String:String] = [:]
    var activity_minutes: [String: ActivityMinutes] = [:]
    var movement_periods: [MovementPeriod] = []
    var profile: Profile?
    var cardio: Cardio?
    var fitness: Fitness?
    var sleepDebt: SleepDebtSummary?
    var illness: IllnessResult?           // on-device only (torch Symptom Radar; not in the JSON)
    /// Model-free Symptom Radar from the shared core — same biomarkers, same shape,
    /// judged against your own baseline. Used when the torch model is not present.
    var symptoms: IllnessResult?
    var workouts: [WorkoutSession] = []   // on-device only (not in the JSON)
    var modelErrors: [String] = []        // on-device model failures (not in the JSON)
    var error: String?
    // `workouts`/`modelErrors` are filled on-device (not in the FFI JSON), so keep them
    // out of decoding.
    enum CodingKeys: String, CodingKey {
        case analysis_digest, analysis_version, calendar_offsets
        case digest, device, nights, clock, vitals, activity_profile, activity_daily, profile, cardio, fitness, error
        case symptoms, activity_minutes, movement_periods, activity_samples
        case sleepDebt = "sleep_debt"
    }
    init() {}
    init(nights: [NightRow]) { self.nights = nights }
    init(error: String) { self.error = error }
    /// Every key is optional so the core's `{"error": "…"}` payload decodes into a
    /// Summary that carries the message instead of a generic "decode failed".
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        analysis_digest = try? c.decodeIfPresent(String.self, forKey: .analysis_digest)
        analysis_version = try? c.decodeIfPresent(Int.self, forKey: .analysis_version)
        digest = try? c.decodeIfPresent(String.self, forKey: .digest)
        device = try? c.decodeIfPresent(Device.self, forKey: .device)
        nights = (try? c.decodeIfPresent([NightRow].self, forKey: .nights)) ?? []
        calendar_offsets = (try? c.decodeIfPresent([CalendarHistory.Span].self, forKey: .calendar_offsets)) ?? []
        clock = try? c.decodeIfPresent(ClockDiag.self, forKey: .clock)
        vitals = (try? c.decodeIfPresent(Vitals.self, forKey: .vitals)) ?? Vitals()
        activity_samples = (try? c.decodeIfPresent([ActivitySample].self, forKey: .activity_samples)) ?? []
        activity_minutes = (try? c.decodeIfPresent([String: ActivityMinutes].self, forKey: .activity_minutes)) ?? [:]
        movement_periods = (try? c.decodeIfPresent([MovementPeriod].self, forKey: .movement_periods)) ?? []
        activity_profile = (try? c.decodeIfPresent([String: [Double]].self, forKey: .activity_profile)) ?? [:]
        activity_daily = (try? c.decodeIfPresent([String: DailyStat].self, forKey: .activity_daily)) ?? [:]
        profile = try? c.decodeIfPresent(Profile.self, forKey: .profile)
        cardio = try? c.decodeIfPresent(Cardio.self, forKey: .cardio)
        fitness = try? c.decodeIfPresent(Fitness.self, forKey: .fitness)
        sleepDebt = try? c.decodeIfPresent(SleepDebtSummary.self, forKey: .sleepDebt)
        symptoms = try? c.decodeIfPresent(IllnessResult.self, forKey: .symptoms)
        error = try? c.decodeIfPresent(String.self, forKey: .error)
    }
    /// recent days (newest first) that have a movement profile.
    var activeDays: [String] { activity_profile.keys.sorted(by: >) }
}

extension Summary {
    func calendar(at date: Date) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        let unix = Int64(date.timeIntervalSince1970)
        if let span = calendar_offsets.first(where: { $0.from <= unix && unix < $0.until }) {
            cal.timeZone = TimeZone(identifier: span.zone) ?? TimeZone(secondsFromGMT: span.seconds) ?? .current
        } else { cal.timeZone = .current }
        return cal
    }
    func calendar(forDay day: String) -> Calendar {
        if let id = night(forDay: day)?.timezone_id, let zone = TimeZone(identifier: id) {
            var cal = Calendar(identifier: .gregorian); cal.timeZone = zone; return cal
        }
        return calendar(at: (HealthDisplay.date(day) ?? Date()).addingTimeInterval(12 * 3600))
    }
    /// Whichever Symptom Radar this build has: the on-device torch model when the
    /// `.ptl` is bundled, the shared core's baseline comparison otherwise.
    var symptomRadar: IllnessResult? {
        if let illness, illness.available { return illness }
        return symptoms
    }

    // The calendar date you WOKE from a night. Nights are labelled by onset date (the
    // evening you went to bed), so an overnight sleep crossing midnight belongs to the
    // next day's morning. Pairing a day with the sleep you woke from — not the sleep you
    // started that evening — is what makes "night + activity of the day" one coherent
    // day. Kept identical to the web dashboard's wakeYmd().
    func wakeYmd(_ n: NightRow) -> String? {
        if let wake = n.wake_ymd { return wake }
        // Older cached summaries predate `wake_ymd`: infer it from the clock strings.
        guard let ymd = n.ymd else { return nil }
        guard let s = n.start, let e = n.end, e < s else { return ymd }
        let p = ymd.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return ymd }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        var comps = DateComponents(); comps.year = p[0]; comps.month = p[1]; comps.day = p[2]
        guard let base = cal.date(from: comps),
              let next = cal.date(byAdding: .day, value: 1, to: base) else { return ymd }
        let o = cal.dateComponents([.year, .month, .day], from: next)
        return String(format: "%04d-%02d-%02d", o.year ?? 0, o.month ?? 0, o.day ?? 0)
    }

    // every date with a night (by wake date) or activity — newest first; the unit both
    // the home hero and AllDaysView iterate.
    var days: [String] {
        var set = Set(activity_profile.keys)
        set.formUnion(activity_daily.keys)
        set.formUnion(workouts.map(\.dayLabel))
        for n in nights { if let w = wakeYmd(n) { set.insert(w) } }
        return set.sorted(by: >)
    }

    // the primary sleep you woke from on the morning of `day` — the longest in-bed night
    // wins over same-morning naps. Falls back to a MM-DD match for older data lacking ymd.
    func night(forDay day: String) -> NightRow? {
        let cands = nights.filter { wakeYmd($0) == day }
        if let best = cands.max(by: { ($0.in_bed_h ?? 0) < ($1.in_bed_h ?? 0) }) { return best }
        return nights.first { $0.ymd == nil && ($0.date ?? "").hasSuffix(String(day.suffix(5))) }
    }
    func workoutsOn(_ day: String) -> [WorkoutSession] {
        let formatter=DateFormatter();formatter.locale=Locale(identifier:"en_US_POSIX");formatter.dateFormat="yyyy-MM-dd HH:mm"
        let cal = calendar(forDay: day); formatter.timeZone = cal.timeZone
        guard let lower=formatter.date(from:day+" 00:00"),let upper=cal.date(byAdding:.day,value:1,to:lower) else { return [] }
        return workouts.filter { workout in
            guard workout.isWorkout >= 0.5 else { return false }
            if workout.dayLabel == day { return true }
            let start=workout.startUnix.map{Date(timeIntervalSince1970:$0)} ?? formatter.date(from:workout.start)
            guard let start else { return false }
            let end=workout.endUnix.map{Date(timeIntervalSince1970:$0)} ?? start.addingTimeInterval(Double(workout.durationMin)*60)
            return start < upper && end > lower
        }
    }

    func naps(forDay day: String) -> [NightRow] {
        guard let main = night(forDay: day) else { return [] }
        var seen = Set<String>()
        return nights.filter { n in
            guard wakeYmd(n) == day, n.id != main.id, n.durationS >= 20 * 60,
                  seen.insert(n.stagingKey).inserted else { return false }
            if let a = n.start_unix, let b = n.end_unix,
               let ma = main.start_unix, let mb = main.end_unix { return b <= ma || a >= mb }
            return true
        }.sorted { ($0.start_unix ?? 0) < ($1.start_unix ?? 0) }
    }

    /// One value per wake-date (longest night wins), oldest first — feeds vital trend charts.
    func nightlySeries(_ pick: (NightRow) -> Double?) -> [DatedVital] {
        var byDay: [String: NightRow] = [:]
        for night in nights {
            guard let day = wakeYmd(night) ?? night.ymd else { continue }
            let dur = night.in_bed_h ?? 0
            if byDay[day] == nil || dur > (byDay[day]?.in_bed_h ?? 0) {
                byDay[day] = night
            }
        }
        // Choose the main sleep before checking its metric. A populated nap must
        // never fill a missing main-sleep measurement under a nightly label.
        return byDay.keys.sorted().compactMap { day in
            guard let night = byDay[day], let value = pick(night), value.isFinite else { return nil }
            return DatedVital(date: day, value: value)
        }
    }
}

struct DatedVital: Identifiable {
    let date: String
    let value: Double
    var id: String { date }
}

enum VitalKind: String, Identifiable, CaseIterable {
    case hrv, heartRate, temp, oxygen, typicalHeartRate
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hrv: return "nightly hrv"
        case .heartRate: return "heart rate"
        case .temp: return "skin temp"
        case .oxygen: return "blood o₂"
        case .typicalHeartRate: return "typical heart rate"
        }
    }
    var unit: String {
        switch self {
        case .hrv: return "ms"
        case .heartRate, .typicalHeartRate: return "bpm"
        case .temp: return "°F"
        case .oxygen: return "%"
        }
    }
    var caption: String {
        switch self {
        case .hrv: return "RMSSD from the longest sleep of each morning"
        case .heartRate: return "Hour by hour from the beats the ring recorded, plus the nightly minimum resting rate"
        case .temp: return "Nightly skin temperature"
        case .oxygen: return "Nightly average blood oxygen"
        case .typicalHeartRate: return "Average heart rate during your main sleep"
        }
    }
    var decimals: Int {
        switch self { case .temp: return 1; default: return 0 }
    }
    func series(in s: Summary) -> [DatedVital] {
        switch self {
        case .hrv: return s.nightlySeries(\.hrv_ms)
        case .heartRate: return s.nightlySeries(\.rhr)
        case .temp: return s.nightlySeries(\.skin_temp).map { DatedVital(date: $0.date, value: $0.value * 1.8 + 32) }
        case .oxygen: return s.nightlySeries(\.spo2_mean)
        case .typicalHeartRate:
            return s.days.sorted().compactMap { day in
                guard let n=s.night(forDay:day) else { return nil }
                let timed=n.series_t?.hr.compactMap { $0.count > 1 ? $0[1] : nil } ?? []
                let values=(timed.isEmpty ? (n.series?.hr ?? []) : timed).filter { $0.isFinite && $0 > 0 }
                guard !values.isEmpty else { return nil }
                return DatedVital(date:day,value:values.reduce(0,+)/Double(values.count))
            }
        }
    }
    func baseline(in s: Summary) -> Double? {
        switch self {
        case .hrv: return s.vitals.hrv.baseline
        case .heartRate: return s.vitals.rhr.baseline
        default: return nil
        }
    }
    var goodWhenPositive: Bool {
        switch self {
        case .hrv, .oxygen: return true
        case .heartRate, .temp, .typicalHeartRate: return false
        }
    }
}

// selects which day + which tab the full-page report opens on.
struct ReportSel: Identifiable { let day: String; let sleep: Bool; var id: String { day + (sleep ? "-s" : "-a") } }

// A calendar-day activity profile is convenient for storage, but people experience
// activity between waking and going back to bed. This view model joins the tail of
// the selected day to the next day's post-midnight buckets when necessary.
struct TimedActivityPoint: Identifiable {
    let hour: Double       // hours since the selected day's midnight; may exceed 24
    let met: Double
    var id: Double { hour }
}

struct WakingActivityTimeline {
    let startHour: Double
    let endHour: Double
    let points: [TimedActivityPoint]
    let startCaption: String
    let endCaption: String
}

extension Summary {
    func wakingActivityTimeline(for day: String, now: Date = Date()) -> WakingActivityTimeline {
        let recentMainSleeps = Array(nights.filter { ($0.in_bed_h ?? 0) >= 3 }.prefix(14))
        let wake = night(forDay: day)?.end.flatMap(clockHour)
            ?? median(recentMainSleeps.compactMap { $0.end.flatMap(clockHour) })
            ?? 6

        // Prefer the sleep that actually started after this waking day. On a current
        // day it does not exist yet, so use the recent median main-sleep onset.
        let sameDaySleeps = nights.filter { $0.ymd == day && ($0.in_bed_h ?? 0) >= 3 }
        let observedBed = sameDaySleeps.max { ($0.in_bed_h ?? 0) < ($1.in_bed_h ?? 0) }?
            .start.flatMap(clockHour).map { hourAfterWake($0, wake: wake) }
        let estimatedBed = median(recentMainSleeps.compactMap { n -> Double? in
            guard let start = n.start.flatMap(clockHour) else { return nil }
            return start < 12 ? start + 24 : start
        }) ?? 23

        let today = localDay(now)
        let nowHour: Double? = day == today ? {
            let c = Calendar.current.dateComponents([.hour, .minute], from: now)
            return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
        }() : nil
        let bed = observedBed ?? hourAfterWake(estimatedBed, wake: wake)
        let end = min(30, max(wake + 4, bed, nowHour ?? 0))
        let endIsNow = nowHour.map { $0 > bed } ?? false

        let profiles: [(offset: Double, values: [Double])] = [
            (0, activity_profile[day] ?? []),
            (24, nextDay(after: day).flatMap { activity_profile[$0] } ?? []),
        ]
        var points: [TimedActivityPoint] = []
        for profile in profiles where profile.values.count > 1 {
            let bucket = 24 / Double(profile.values.count)
            for (index, value) in profile.values.enumerated() {
                let hour = profile.offset + (Double(index) + 0.5) * bucket
                if hour >= wake - bucket && hour <= end + bucket {
                    points.append(TimedActivityPoint(hour: hour, met: value))
                }
            }
        }

        // Real minute observations replace zero-filled profile slots. Missing and
        // future buckets stay absent, and imported workout energy shares this series.
        if !activity_samples.isEmpty {
            var buckets:[Int:(sum:Double,count:Int)]=[:]
            let next=nextDay(after:day)
            for sample in activity_samples where Double(sample.unix) <= now.timeIntervalSince1970 {
                let date=Date(timeIntervalSince1970:Double(sample.unix)),key=HealthDisplay.dayKey(date, calendar: calendar(at: date))
                guard key == day || key == next else { continue }
                let c=calendar(at: date).dateComponents([.hour,.minute],from:date)
                let minute=(c.hour ?? 0)*60+(c.minute ?? 0)+(key == day ? 0 : 1440)
                let bin=minute/15
                let old=buckets[bin] ?? (0,0)
                buckets[bin]=(old.sum+max(0,sample.met-1),old.count+1)
            }
            points=buckets.keys.sorted().compactMap { bin in
                let hour=(Double(bin)+0.5)/4
                guard hour >= wake-0.25 && hour <= end else { return nil }
                return TimedActivityPoint(hour:hour,met:buckets[bin]!.sum/Double(buckets[bin]!.count))
            }
        }

        return WakingActivityTimeline(
            startHour: wake,
            endHour: end,
            points: points,
            startCaption: "wake \(clockLabel(wake))",
            endCaption: endIsNow
                ? "now \(clockLabel(end))"
                : "\(observedBed == nil ? "bed" : "bed") \(clockLabel(end))"
        )
    }
}

private func clockHour(_ value: String) -> Double? {
    let parts = value.split(separator: ":").compactMap { Double($0) }
    guard parts.count >= 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
    return parts[0] + parts[1] / 60
}

private func hourAfterWake(_ hour: Double, wake: Double) -> Double {
    var result = hour
    while result <= wake { result += 24 }
    return result
}

private func median(_ values: [Double]) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    let middle = sorted.count / 2
    return sorted.count.isMultiple(of: 2)
        ? (sorted[middle - 1] + sorted[middle]) / 2
        : sorted[middle]
}

private func localDay(_ date: Date) -> String {
    let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}

private func nextDay(after day: String) -> String? {
    let parts = day.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone.current
    var c = DateComponents(); c.year = parts[0]; c.month = parts[1]; c.day = parts[2]
    guard let date = calendar.date(from: c), let next = calendar.date(byAdding: .day, value: 1, to: date) else { return nil }
    let n = calendar.dateComponents([.year, .month, .day], from: next)
    return String(format: "%04d-%02d-%02d", n.year ?? 0, n.month ?? 0, n.day ?? 0)
}

private func clockLabel(_ hour: Double) -> String {
    let totalMinutes = Int((hour * 60).rounded())
    return String(format: "%02d:%02d", (totalMinutes / 60) % 24, totalMinutes % 60)
}

/// Persists manual bedtime and wake-up adjustments in `bedtime_overrides.json` beside
/// `oura.db` so `oura-summary` (FFI) reads the exact same format on iOS and desktop.
enum BedtimeOverrideStore {
    struct Entry: Codable, Equatable {
        var start_ds: Int64
        var end_ds: Int64
        var start: String? = nil
        var end: String? = nil
    }

    static func fileURL(for dbPath: String? = nil) -> URL {
        let path = dbPath ?? DB.readPath()
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent()
        return dir.appendingPathComponent("bedtime_overrides.json")
    }

    static func load(dbPath: String? = nil) -> [String: Entry] {
        let url = fileURL(for: dbPath)
        guard let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([String: Entry].self, from: data) else {
            return [:]
        }
        return entries
    }

    private static func write(_ map: [String: Entry], dbPath: String? = nil) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(map)
        let primary = fileURL(for: dbPath)
        try data.write(to: primary, options: .atomic)
        if dbPath == nil {
            let writable = DB.url.deletingLastPathComponent().appendingPathComponent("bedtime_overrides.json")
            if writable != primary {
                try? data.write(to: writable, options: .atomic)
            }
        }
    }

    private static func hmMinutes(_ hm: String?) -> Int {
        let parts = (hm ?? "00:00").split(separator: ":").compactMap { Int($0) }
        return (parts.first ?? 0) * 60 + (parts.count > 1 ? parts[1] : 0)
    }

    static func set(startHM: String, endHM: String, forNightKey key: String, night: NightRow? = nil, dbPath: String? = nil) throws {
        var map = load(dbPath: dbPath)
        let baseStartDs = night?.raw_start_ds ?? night?.start_ds ?? 10_000
        let baseStartMin = hmMinutes(night?.raw_start ?? night?.start ?? "00:00")
        let newStartMin = hmMinutes(startHM)
        let newEndMin = hmMinutes(endHM)
        var deltaStartMin = (newStartMin - baseStartMin) % 1440
        if deltaStartMin > 720 { deltaStartMin -= 1440 }
        if deltaStartMin < -720 { deltaStartMin += 1440 }
        let spanMin = newEndMin > newStartMin ? (newEndMin - newStartMin) : (newEndMin + 1440 - newStartMin)
        var startDs = baseStartDs + Int64(deltaStartMin) * 600
        var endDs = startDs + Int64(max(30, min(1200, spanMin))) * 600
        if let night, let unix = night.start_unix, let ds = night.start_ds,
           let zone = night.timezone_id.flatMap(TimeZone.init(identifier:)) {
            var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
            let rawDate = Date(timeIntervalSince1970: Double(unix) + Double(baseStartDs - ds) / 10)
            func setting(_ minutes: Int, on date: Date) -> Date? {
                var parts = cal.dateComponents([.year, .month, .day], from: date)
                parts.hour = minutes / 60; parts.minute = minutes % 60; parts.second = 0
                return cal.date(from: parts)
            }
            let candidates = (-1...1).compactMap { delta in
                cal.date(byAdding: .day, value: delta, to: rawDate).flatMap { setting(newStartMin, on: $0) }
            }
            if let begin = candidates.min(by: { abs($0.timeIntervalSince(rawDate)) < abs($1.timeIntervalSince(rawDate)) }),
               var finish = setting(newEndMin, on: begin) {
                if finish <= begin, let next = cal.date(byAdding: .day, value: 1, to: begin), let end = setting(newEndMin, on: next) { finish = end }
                let duration = finish.timeIntervalSince(begin)
                guard (1800...72000).contains(duration) else {
                    throw NSError(domain: "BedtimeAdjustment", code: 1, userInfo: [NSLocalizedDescriptionKey: "Choose a sleep window between 30 minutes and 20 hours."])
                }
                startDs = baseStartDs + Int64((begin.timeIntervalSince(rawDate) * 10).rounded())
                endDs = startDs + Int64((duration * 10).rounded())
            }
        }
        let entry = Entry(start_ds: startDs, end_ds: endDs, start: startHM, end: endHM)
        map[key] = entry
        if let rawStart = night?.raw_start_ds ?? night?.start_ds {
            map["\(rawStart)"] = entry
            if let cu = night?.captured_unix {
                map["\(rawStart):\(cu)"] = entry
            }
        }
        try write(map, dbPath: dbPath)
    }

    static func clear(forNightKey key: String, night: NightRow? = nil, dbPath: String? = nil) throws {
        var map = load(dbPath: dbPath)
        map.removeValue(forKey: key)
        if let rawStart = night?.raw_start_ds ?? night?.start_ds {
            map.removeValue(forKey: "\(rawStart)")
            if let cu = night?.captured_unix {
                map.removeValue(forKey: "\(rawStart):\(cu)")
            }
        }
        try write(map, dbPath: dbPath)
    }
}

extension Summary {
    func activityAmounts(for day: String) -> ActivityMinutes? {
        if let exact = activity_minutes[day] { return exact }
        guard let profile = activity_profile[day], !profile.isEmpty,
              profile.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
        let bucket = 1440.0 / Double(profile.count)
        return ActivityMinutes(active_min: Int((Double(profile.filter { $0 >= 2 }.count) * bucket).rounded()),
                               light_min: Int((Double(profile.filter { $0 >= 0.5 && $0 < 2 }.count) * bucket).rounded()),
                               peak_met: (profile.max() ?? 0) + 1)
    }
}
