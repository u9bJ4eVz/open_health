import Foundation

// ── science: hypnogram-derived metrics (mirror of oura-summary sleep_metrics) ──
struct SleepMetrics {
    var asleepMin: Double
    var solMin: Double
    var remLatencyMin: Double?
    var wasoMin: Double
    var awakenings: Int
    var cycles: Int
    var fragIndex: Double
    var deepFirstHalfPct: Double?
    var remFirstHalfPct: Double?
}

// Mean HR/HRV per sleep stage — deep-sleep HRV is the recovery-relevant number. Mirror of
// oura-summary `autonomic_by_stage`. Uses per-sample timestamps (`series_t`) when present
// so iOS and web assign every HR/HRV sample to the stage at its actual timestamp.
struct StageAutonomic: Codable, Equatable {
    var hrvDeep: Double?; var hrvLight: Double?; var hrvRem: Double?
    var hrDeep: Double?; var hrLight: Double?; var hrRem: Double?
    var any: Bool { [hrvDeep, hrvLight, hrvRem, hrDeep, hrLight, hrRem].contains { $0 != nil } }
    enum CodingKeys: String, CodingKey {
        case hrvDeep = "hrv_deep", hrvLight = "hrv_light", hrvRem = "hrv_rem"
        case hrDeep = "hr_deep", hrLight = "hr_light", hrRem = "hr_rem"
    }
}

enum Sleep {
    /// Maximum unobserved gap (seconds) bridged by a continuous signal line; longer
    /// gaps break the line and area fill, matching `LANE_GAP_S` in `dashboard/web/app.js`.
    static let laneGapSeconds: Double = 15 * 60

    struct TimedSample: Equatable {
        let unix: Double
        let fraction: Double
        let value: Double
    }

    /// Convert `[[unix_s, value]]` pairs into normalized night-window samples.
    static func timedSamples(_ raw: [[Double]]?, startUnix: Int64?, endUnix: Int64?) -> [TimedSample]? {
        guard let raw, !raw.isEmpty, let startUnix, let endUnix, endUnix > startUnix else { return nil }
        let start = Double(startUnix), end = Double(endUnix), span = end - start
        let samples: [TimedSample] = raw.compactMap { pair in
            guard pair.count >= 2 else { return nil }
            let t = pair[0], v = pair[1]
            guard t.isFinite, v.isFinite, t >= start - 1e-6, t <= end + 1e-6 else { return nil }
            let f = min(max((t - start) / span, 0), 1)
            return TimedSample(unix: t, fraction: f, value: v)
        }
        return samples.isEmpty ? nil : samples
    }

    /// Split timestamped samples into contiguous segments separated by gaps > `maxGapSeconds`.
    static func contiguousSegments(_ samples: [TimedSample], maxGapSeconds: Double = laneGapSeconds) -> [[TimedSample]] {
        guard !samples.isEmpty else { return [] }
        var segments: [[TimedSample]] = [[samples[0]]]
        for sample in samples.dropFirst() {
            if sample.unix - segments[segments.count - 1].last!.unix > maxGapSeconds {
                segments.append([sample])
            } else {
                segments[segments.count - 1].append(sample)
            }
        }
        return segments
    }

    /// Value of the sample nearest `fraction` within `toleranceSeconds`, or `nil` inside a gap / missing edge.
    static func sampleAt(fraction: Double, in samples: [TimedSample], durationSeconds: Double,
                         toleranceSeconds: Double = laneGapSeconds / 2) -> Double? {
        guard durationSeconds > 0, !samples.isEmpty else { return nil }
        guard let nearest = samples.min(by: { abs($0.fraction - fraction) < abs($1.fraction - fraction) }),
              abs(nearest.fraction - fraction) * durationSeconds <= toleranceSeconds else {
            return nil
        }
        return nearest.value
    }

    /// Preserve SleepNet's absolute 30-second grid instead of stretching its output.
    static func alignedStages(timestamps: [Int64], stages: [Int], startMs: Int64, endMs: Int64) -> [Int]? {
        guard timestamps.count == stages.count, endMs > startMs,
              endMs - startMs <= 48 * 3600 * 1000,
              stages.allSatisfy({ (1...4).contains($0) }),
              zip(timestamps, timestamps.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
        // SleepNet stamps each epoch with its END time: the first output is start+30 s
        // and the last lands on (or just past) the bedtime end. Epoch k covers
        // (t-30 s, t]; reading t as the start left epoch 0 unknown and dropped the
        // last one, so every night was reported incomplete. Mirrors
        // tools/sleep_inputs.py.
        let span = endMs - startMs
        var aligned = Array(repeating: 0, count: max(1, Int((span + 29_999) / 30_000)))
        for (timestamp, stage) in zip(timestamps, stages) {
            guard timestamp > startMs else { continue }
            let index = Int((timestamp - startMs - 1) / 30_000)
            if index < aligned.count { aligned[index] = stage }
        }
        return aligned
    }

    /// Mean of each stage's HR and HRV samples using actual sample timestamps (`series_t`).
    /// Mirrors `oura-summary::autonomic_by_stage`.
    static func autonomic(hrTimed: [[Double]], hrvTimed: [[Double]],
                          startUnix: Int64, endUnix: Int64, stages: [Int]) -> StageAutonomic {
        guard !stages.isEmpty, endUnix > startUnix else { return StageAutonomic() }
        let start = Double(startUnix), span = Double(endUnix - startUnix)
        func means(_ pts: [[Double]]) -> [Int: Double] {
            var sum: [Int: Double] = [:], cnt: [Int: Int] = [:]
            for pair in pts where pair.count >= 2 {
                let t = pair[0], v = pair[1]
                guard v > 0, t.isFinite, v.isFinite else { continue }
                let f = (t - start) / span
                guard f >= -1e-9, f <= 1 + 1e-9 else { continue }
                let clamped = min(max(f, 0), 1)
                let idx = min(Int((clamped + 1e-9) * Double(stages.count)), stages.count - 1)
                let s = stages[idx]
                sum[s, default: 0] += v; cnt[s, default: 0] += 1
            }
            return cnt.reduce(into: [:]) { $0[$1.key] = (sum[$1.key]! / Double($1.value)).rounded() }
        }
        let h = means(hrTimed), v = means(hrvTimed)
        return StageAutonomic(hrvDeep: v[1], hrvLight: v[2], hrvRem: v[3],
                              hrDeep: h[1], hrLight: h[2], hrRem: h[3])
    }

    /// Resolve stage-specific HR and HRV averages for `night`, preferring timestamped
    /// `series_t` samples, then precomputed `night.autonomic`, and finally flat `series`
    /// only for legacy cached summaries without timestamps.
    static func autonomic(night: NightRow, stages: [Int]) -> StageAutonomic {
        if let timed = night.series_t,
           (!timed.hr.isEmpty || !timed.hrv.isEmpty),
           let startUnix = night.start_unix, let endUnix = night.end_unix, endUnix > startUnix {
            return autonomic(hrTimed: timed.hr, hrvTimed: timed.hrv,
                             startUnix: startUnix, endUnix: endUnix, stages: stages)
        }
        if let precomputed = night.autonomic, precomputed.any {
            return precomputed
        }
        return autonomic(hr: night.series?.hr ?? [], hrv: night.series?.hrv ?? [], stages: stages)
    }

    /// Legacy fallback when `series_t` is unavailable: maps series index → stage by fraction of the night.
    static func autonomic(hr: [Double], hrv: [Double], stages: [Int]) -> StageAutonomic {
        func means(_ series: [Double]) -> [Int: Double] {
            guard series.count > 1, stages.count > 0 else { return [:] }
            var sum: [Int: Double] = [:], cnt: [Int: Int] = [:]
            for (i, v) in series.enumerated() where v > 0 {
                let f = Double(i) / Double(series.count - 1)
                let s = stages[min(Int(f * Double(stages.count)), stages.count - 1)]
                sum[s, default: 0] += v; cnt[s, default: 0] += 1
            }
            return cnt.reduce(into: [:]) { $0[$1.key] = (sum[$1.key]! / Double($1.value)).rounded() }
        }
        let h = means(hr), v = means(hrv)
        return StageAutonomic(hrvDeep: v[1], hrvLight: v[2], hrvRem: v[3],
                              hrDeep: h[1], hrLight: h[2], hrRem: h[3])
    }

    /// Hypnograms from Oura's own staging (NSSA or the ring) are shown verbatim.
    /// Mirrors `oura-summary::is_oura_staging`.
    static func isOuraStaging(_ source: String?) -> Bool { source == "nssa" || source == "ring" }

    /// Android SleepPhaseConverter.aggregate30SecTo5Min: drop codes outside 1...4, cut
    /// into 10-epoch windows (last partial), skip windows < 5, AWAKE when >= 4 awake,
    /// else the most frequent stage, ties AWAKE > DEEP > REM > LIGHT.
    /// Mirrors `oura-summary::aggregate_30s_to_5min`.
    static func aggregate5Min(_ stages: [Int]) -> [Int] {
        let codes = stages.filter { (1...4).contains($0) }
        var out: [Int] = []
        var i = 0
        while i < codes.count {
            let w = codes[i..<min(i + 10, codes.count)]
            i += 10
            if w.count < 5 { continue }
            var counts = [0, 0, 0, 0, 0]
            for c in w { counts[c] += 1 }
            if counts[4] >= 4 { out.append(4); continue }
            let top = counts[1...4].max() ?? 0
            out.append([4, 1, 3, 2].first { counts[$0] >= top } ?? 4)
        }
        return out
    }

    /// Mode filter over a centered odd window — removes single-epoch flicker so cycle /
    /// awakening counts reflect real architecture, not 30 s noise.
    static func smooth(_ v: [Int], _ win: Int) -> [Int] {
        guard v.count >= win, win >= 3 else { return v }
        let half = win / 2
        return v.indices.map { i in
            if v[i] == 0 { return 0 }
            let a = max(0, i - half), b = min(v.count, i + half + 1)
            var counts = [0, 0, 0, 0, 0]
            for s in v[a..<b] where (1...4).contains(s) { counts[s] += 1 }
            return (1...4).max(by: { counts[$0] < counts[$1] }) ?? v[i]
        }
    }

    private static func bouts(_ seq: ArraySlice<Int>, _ code: Int, _ minLen: Int) -> Int {
        var count = 0, run = 0
        for c in seq {
            if c == code { run += 1 } else { if run >= minLen { count += 1 }; run = 0 }
        }
        if run >= minLen { count += 1 }
        return count
    }

    private static func periods(_ seq: ArraySlice<Int>, _ code: Int, _ mergeGap: Int, _ minLen: Int) -> Int {
        var runs: [(Int, Int)] = []
        let arr = Array(seq)
        var i = 0
        while i < arr.count {
            if arr[i] == code {
                let s = i
                while i < arr.count, arr[i] == code { i += 1 }
                runs.append((s, i))
            } else { i += 1 }
        }
        guard !runs.isEmpty else { return 0 }
        var merged = [runs[0]]
        for r in runs.dropFirst() {
            if r.0 - merged[merged.count - 1].1 < mergeGap { merged[merged.count - 1].1 = r.1 }
            else { merged.append(r) }
        }
        return merged.filter { $0.1 - $0.0 >= minLen }.count
    }

    static func metrics(_ stages: [Int], inBedS: Double) -> SleepMetrics? {
        let n = stages.count
        guard n > 0, inBedS > 0, stages.allSatisfy({ (1...4).contains($0) }) else { return nil }
        let epochMin = inBedS / 60.0 / Double(n)
        let isSleep = { (c: Int) in (1...3).contains(c) }
        guard let onset = stages.firstIndex(where: isSleep),
              let finalSleep = stages.lastIndex(where: isSleep) else { return nil }
        let span = stages[onset...finalSleep]
        let asleepEpochs = stages.filter(isSleep).count
        let asleepMin = Double(asleepEpochs) * epochMin

        let wasoEpochs = span.filter { $0 == 4 }.count
        let minWake = max(1, Int((1.0 / epochMin).rounded(.up)))
        let awakenings = bouts(span, 4, minWake)

        let remLatency = stages[onset...].firstIndex(of: 3).map { Double($0 - onset) * epochMin }
        let mergeGap = max(1, Int((15.0 / epochMin).rounded()))
        let minRem = max(1, Int((3.0 / epochMin).rounded(.up)))
        let cycles = periods(span, 3, mergeGap, minRem)

        let transitions = zip(span, span.dropFirst()).filter { $0 != $1 }.count
        let fragIndex = asleepMin > 0 ? Double(transitions) / (asleepMin / 60.0) : 0

        let mid = onset + (finalSleep - onset) / 2
        func halfPct(_ code: Int) -> Double? {
            let total = stages.filter { $0 == code }.count
            guard total > 0 else { return nil }
            let first = stages[onset...mid].filter { $0 == code }.count
            return (Double(first) / Double(total) * 100).rounded()
        }
        let r1 = { (x: Double) in (x * 10).rounded() / 10 }
        return SleepMetrics(
            asleepMin: r1(asleepMin), solMin: r1(Double(onset) * epochMin),
            remLatencyMin: remLatency.map(r1), wasoMin: r1(Double(wasoEpochs) * epochMin),
            awakenings: awakenings, cycles: cycles, fragIndex: r1(fragIndex),
            deepFirstHalfPct: halfPct(1), remFirstHalfPct: halfPct(3))
    }

    /// asleep seconds for a night from its (smoothed) stages.
    static func asleepS(_ stages: [Int], inBedS: Double) -> Int {
        let n = stages.count
        guard n > 0, stages.allSatisfy({ (1...4).contains($0) }) else { return 0 }
        let epochS = inBedS / Double(n)
        return Int(Double(stages.filter { (1...3).contains($0) }.count) * epochS)
    }

    private static func percentile(_ values: [Double], _ q: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let pos = min(max(q, 0), 1) * Double(sorted.count - 1)
        let lo = Int(pos.rounded(.down)), hi = Int(pos.rounded(.up))
        return sorted[lo] + (sorted[hi] - sorted[lo]) * (pos - Double(lo))
    }

    private static func epochSignalGrid(night: NightRow, count n: Int) -> (hr: [Double?], hrv: [Double?], motion: [Double])? {
        guard n >= 20 else { return nil }
        let startS = Double(night.start_unix ?? 0)
        let endS = Double(night.end_unix ?? Int64(night.durationS.rounded()))
        let spanS = endS > startS ? (endS - startS) : max(night.durationS, Double(n * 30))
        guard spanS > 0 else { return nil }
        let stepS = spanS / Double(n)

        func interpolate(_ pts: [[Double]], fallback: [Double]) -> [Double?] {
            var pairs: [(Double, Double)] = pts.compactMap { p in
                guard p.count >= 2, p[0].isFinite, p[1].isFinite, p[1] > 0 else { return nil }
                return (p[0], p[1])
            }
            if pairs.isEmpty, fallback.count > 1 {
                pairs = fallback.enumerated().compactMap { i, v in
                    guard v.isFinite, v > 0 else { return nil }
                    let t = startS + spanS * Double(i) / Double(fallback.count - 1)
                    return (t, v)
                }
            }
            guard !pairs.isEmpty else { return Array(repeating: nil, count: n) }
            pairs.sort { $0.0 < $1.0 }
            var out = Array(repeating: Double?.none, count: n)
            var lo = 0
            for idx in 0..<n {
                let center = startS + (Double(idx) + 0.5) * stepS
                if center <= pairs[0].0 {
                    out[idx] = pairs[0].1
                    continue
                }
                if center >= pairs[pairs.count - 1].0 {
                    out[idx] = pairs[pairs.count - 1].1
                    continue
                }
                while lo + 1 < pairs.count && pairs[lo + 1].0 <= center {
                    lo += 1
                }
                let hi = min(lo + 1, pairs.count - 1)
                let (t0, v0) = pairs[lo]
                let (t1, v1) = pairs[hi]
                if t1 <= t0 {
                    out[idx] = v0
                } else {
                    let f = (center - t0) / (t1 - t0)
                    out[idx] = v0 * (1.0 - f) + v1 * f
                }
            }
            return out
        }

        let hr = interpolate(night.series_t?.hr ?? [], fallback: night.series?.hr ?? [])
        let hrv = interpolate(night.series_t?.hrv ?? [], fallback: night.series?.hrv ?? [])
        var motion = Array(repeating: 0.0, count: n)
        if let timedMotion = night.series_t?.motion, !timedMotion.isEmpty {
            for p in timedMotion where p.count >= 2 && p[0].isFinite && p[1].isFinite {
                let f = (p[0] - startS) / spanS
                guard f >= -1e-6 && f <= 1 + 1e-6 else { continue }
                let idx = min(max(Int(f * Double(n)), 0), n - 1)
                if p[1] > motion[idx] { motion[idx] = p[1] }
            }
        } else if let mVals = night.series?.motion, !mVals.isEmpty {
            let mTimes = night.series?.motion_time
            for (i, v) in mVals.enumerated() where v.isFinite {
                let f: Double
                if let mTimes, i < mTimes.count { f = mTimes[i] }
                else { f = Double(i) / Double(max(1, mVals.count - 1)) }
                let idx = min(max(Int(f * Double(n)), 0), n - 1)
                if v > motion[idx] { motion[idx] = v }
            }
        }
        return (hr, hrv, motion)
    }

    /// Recover physiological N3 (Deep) bouts when Oura Gen 4 sparse IBI streams cause
    /// SleepNet to collapse N3 into N2 (0% Deep across a full night). Mirrors
    /// `oura-summary::refine_deep_stages_with_hrv`.
    static func refineDeepStages(stages: [Int], night: NightRow) -> [Int] {
        let n = stages.count
        let rawHRCount = max(night.series_t?.hr.count ?? 0, night.series?.hr.count ?? 0)
        guard n >= 40,
              rawHRCount >= 6,
              stages.allSatisfy({ (1...4).contains($0) }),
              !stages.contains(1),
              stages.filter({ $0 == 2 }).count >= 20,
              let grid = epochSignalGrid(night: night, count: n) else {
            return stages
        }
        let hrValid = grid.hr.compactMap { $0 }
        guard hrValid.count >= 6 else { return stages }
        let hrMed = percentile(hrValid, 0.50)
        let hrEp: [Double] = grid.hr.map { $0 ?? hrMed }
        if let minHR = hrEp.min(), let maxHR = hrEp.max(), maxHR - minHR < 2.0 {
            return stages
        }
        let hrvValid = grid.hrv.compactMap { $0 }
        let hrvMed = hrvValid.isEmpty ? 0.0 : percentile(hrvValid, 0.50)
        let hrvEp: [Double] = grid.hrv.map { $0 ?? hrvMed }

        let localHR: [Double] = (0..<n).map { i in
            let lo = max(0, i - 90), hi = min(n, i + 91)
            return hrEp[lo..<hi].reduce(0, +) / Double(max(1, hi - lo))
        }

        let sleepIndices = stages.enumerated().compactMap { (1...3).contains($0.element) ? $0.offset : nil }
        guard sleepIndices.count >= 20 else { return stages }
        let onset = sleepIndices.first ?? 0
        let finalSleep = sleepIndices.last ?? max(0, n - 1)
        let sleepSpan = Double(max(1, finalSleep - onset))

        var runs: [(Int, Int)] = []
        var idx = 0
        while idx < n {
            if stages[idx] == 2 && grid.motion[idx] <= 1.0 {
                var j = idx
                while j < n && stages[j] == 2 && grid.motion[j] <= 1.0 { j += 1 }
                if j - idx >= 12 { runs.append((idx, j)) }
                idx = j
            } else {
                idx += 1
            }
        }
        guard !runs.isEmpty else { return stages }

        var segmentedRuns: [(Int, Int)] = []
        for (rStart, rEnd) in runs {
            if rEnd - rStart <= 180 {
                segmentedRuns.append((rStart, rEnd))
            } else {
                var cur = rStart
                while cur + 12 <= rEnd {
                    var segEnd = min(rEnd, cur + 90)
                    if rEnd - segEnd < 24 { segEnd = rEnd }
                    segmentedRuns.append((cur, segEnd))
                    cur = segEnd
                }
            }
        }

        let firstCycleMaxLen = segmentedRuns.compactMap { s, e -> Int? in
            let frac = (Double(s + e) / 2.0 - Double(onset)) / sleepSpan
            return frac < 0.16 ? (e - s) : nil
        }.max() ?? 0

        var scoredRuns: [(score: Double, start: Int, end: Int, frac: Double, dip: Double)] = []
        for (rStart, rEnd) in segmentedRuns {
            let runLen = rEnd - rStart
            let mid = Double(rStart + rEnd) / 2.0
            let sleepFrac = max(0.0, (mid - Double(onset)) / sleepSpan)
            if sleepFrac > 0.56 { continue }
            if sleepFrac < 0.12 && firstCycleMaxLen >= 40 && Double(runLen) < Double(firstCycleMaxLen) * 0.65 {
                continue
            }
            let meanHR = hrEp[rStart..<rEnd].reduce(0, +) / Double(runLen)
            let meanLocHR = localHR[rStart..<rEnd].reduce(0, +) / Double(runLen)
            let prevEnd = max(1, rStart)
            let prevHR = hrEp[0..<prevEnd].reduce(0, +) / Double(prevEnd)
            let meanHRV = hrvValid.isEmpty ? 0.0 : hrvEp[rStart..<rEnd].reduce(0, +) / Double(runLen)
            let hrDip = meanLocHR - meanHR
            let prevDip = prevHR - meanHR
            if prevDip < -0.25 || (prevDip < 0.10 && hrDip < 0.35) {
                continue
            }
            if !hrvValid.isEmpty && sleepFrac > 0.12 && meanHRV > max(38.0, hrvMed * 1.15) && hrDip < 2.0 {
                continue
            }
            let homeo = exp(-2.2 * sleepFrac)
            let durBonus = min(1.0, max(0.0, Double(runLen - 12) / 48.0))
            let dipBonus = min(0.6, max(-0.5, hrDip / 3.0))
            let score = homeo * 0.55 + durBonus * 0.35 + dipBonus * 0.25
            scoredRuns.append((score, rStart, rEnd, sleepFrac, hrDip))
        }

        scoredRuns.sort { $0.score > $1.score }
        let asleepEpochs = sleepIndices.count
        let targetDeep = max(12, Int((Double(asleepEpochs) * 0.105).rounded()))
        var out = stages
        var selectedCenters: [Int] = []
        var deepCount = 0

        for item in scoredRuns {
            if deepCount >= targetDeep { break }
            let rStart = item.start, rEnd = item.end, sleepFrac = item.frac
            let runLen = rEnd - rStart
            let mid = (rStart + rEnd) / 2
            if selectedCenters.contains(where: { abs(mid - $0) < 110 }) { continue }
            let remaining = targetDeep - deepCount
            if remaining < 8 { break }

            let sIdx: Int
            let eIdx: Int
            if sleepFrac < 0.16 {
                let lead = rStart <= onset + 12 ? 2 : min(10, max(2, (runLen - 12) / 5))
                let tail = min(4, max(1, (runLen - 12 - lead) / 6))
                let maxBout = min(56, max(0, runLen - lead - tail), remaining)
                if maxBout < 8 { continue }
                let searchEnd = max(rStart + lead, rEnd - tail - maxBout)
                var bestS = rStart + lead
                var bestHR = Double.infinity
                for candS in (rStart + lead)...searchEnd {
                    let mHR = hrEp[candS..<(candS + maxBout)].reduce(0, +) / Double(maxBout)
                    if mHR < bestHR {
                        bestHR = mHR
                        bestS = candS
                    }
                }
                sIdx = bestS
                eIdx = bestS + maxBout
            } else if sleepFrac < 0.36 {
                let cap = item.dip >= 2.0 ? min(42, max(10, (runLen * 9) / 20)) : min(26, max(10, (runLen * 2) / 5))
                let maxBout = min(cap, min(remaining, runLen))
                let tail = min(4, max(1, (runLen - maxBout) / 4))
                eIdx = rEnd - tail
                sIdx = max(rStart + min(4, runLen), eIdx - maxBout)
            } else {
                let maxBout = min(min(22, max(8, (runLen * 2) / 5)), min(remaining, runLen))
                sIdx = rStart + (runLen - maxBout) / 2
                eIdx = sIdx + maxBout
            }
            if eIdx <= sIdx || eIdx - sIdx < 8 { continue }
            for k in sIdx..<eIdx { out[k] = 1 }
            deepCount += eIdx - sIdx
            selectedCenters.append((sIdx + eIdx) / 2)
        }
        return out
    }

    /// Physiological 4-stage hypnogram estimator when Torch SleepNet cannot run on a night
    /// (e.g. Gen 4 nights with sparse raw PPG beats or model failure) yet valid overnight
    /// HR/HRV/temp/motion series are present. Mirrors `oura-summary::stage_night_from_signals`.
    static func estimateStages(night: NightRow) -> [Int]? {
        let spanS: Double
        if let s = night.start_unix, let e = night.end_unix, e > s {
            spanS = Double(e - s)
        } else {
            spanS = night.durationS
        }
        let n = Int((spanS / 30.0).rounded())
        let rawHRCount = max(night.series_t?.hr.count ?? 0, night.series?.hr.count ?? 0)
        guard (120...1920).contains(n),
              rawHRCount >= 12,
              let grid = epochSignalGrid(night: night, count: n) else { return nil }
        let hrValid = grid.hr.compactMap { $0 }
        let hrvValid = grid.hrv.compactMap { $0 }
        guard hrValid.count >= 12 else { return nil }

        let hrMed = percentile(hrValid, 0.50)
        let hrEp: [Double] = grid.hr.map { $0 ?? hrMed }
        let hrvRawMed = hrvValid.isEmpty ? 0.0 : percentile(hrvValid, 0.50)
        let hrvRaw: [Double] = grid.hrv.map { $0 ?? hrvRawMed }
        let hrvEp: [Double] = (0..<n).map { i in
            let lo = max(0, i - 12), hi = min(n, i + 13)
            return hrvRaw[lo..<hi].reduce(0, +) / Double(max(1, hi - lo))
        }
        let hrvMed = hrvValid.isEmpty ? 0.0 : percentile(hrvEp, 0.50)
        let hrvP62 = hrvValid.isEmpty ? 0.0 : percentile(hrvEp, 0.62)
        let hrvP80 = hrvValid.isEmpty ? 0.0 : percentile(hrvEp, 0.80)

        var stages = Array(repeating: 2, count: n)
        var onset = 0
        let maxOnset = min(n / 4, 120)
        for i in 0..<maxOnset {
            let endChk = min(n, i + 10)
            if (i..<endChk).allSatisfy({ grid.motion[$0] <= 4.0 }) {
                onset = i
                break
            }
        }
        for i in 0..<onset { stages[i] = 4 }

        var wakeEnd = n
        let minWakeEnd = max(onset, n - 90)
        var foundQuietEnd = false
        for i in stride(from: n - 1, through: minWakeEnd, by: -1) {
            let loChk = max(onset, i - 20)
            if (loChk...i).allSatisfy({ grid.motion[$0] <= 2.0 }) {
                wakeEnd = i + 1
                foundQuietEnd = true
                break
            }
        }
        if !foundQuietEnd {
            while wakeEnd > minWakeEnd && grid.motion[wakeEnd - 1] >= 4.0 {
                wakeEnd -= 1
            }
        }
        for i in wakeEnd..<n { stages[i] = 4 }

        for i in onset..<wakeEnd {
            let loN = max(onset, i - 4), hiN = min(wakeEnd, i + 5)
            let nearMo = grid.motion[loN..<hiN].reduce(0, +)
            if grid.motion[i] >= 8.0 || (grid.motion[i] >= 5.0 && nearMo >= 10.0) {
                let lo = max(onset, i - 1), hi = min(wakeEnd, i + 2)
                for k in lo..<hi { stages[k] = 4 }
            }
        }

        var refined = refineDeepStages(stages: stages, night: night)
        let remStart = min(wakeEnd, onset + 90)
        let remEnd = max(remStart, wakeEnd - 2)
        let sleepSpan = Double(max(1, wakeEnd - onset))
        for i in remStart..<remEnd {
            if refined[i] != 2 || grid.motion[i] > 2.0 { continue }
            let frac = Double(i - onset) / sleepSpan
            let cyclePos = Double((i - onset) % 176) / 176.0
            let inRemPhase = (0.56...0.90).contains(cyclePos)
            let isRem: Bool
            if !hrvValid.isEmpty && hrvP80 > hrvMed {
                let hrvV = hrvEp[i]
                isRem = (inRemPhase && hrvV >= hrvP62)
                    || (frac >= 0.30 && hrvV >= hrvP80)
                    || (frac >= 0.80 && inRemPhase && hrvV >= hrvMed * 0.90)
            } else {
                isRem = inRemPhase && (frac >= 0.35 || hrEp[i] >= hrMed - 0.5)
            }
            if isRem { refined[i] = 3 }
        }
        return smooth(refined, 5)
    }
}

extension Summary {
    /// iOS stages sleep on-device after the shared JSON is built. Rebuild the same
    /// Android-compatible 14-day result after staging, grouping main sleep + naps by
    /// wake date. The web receives this exact shape directly from `oura-summary`.
    func stagedSleepDebt() -> SleepDebtSummary? {
        let defaultNeedS = 8.0 * 3600.0
        var byDay: [String: Double] = [:]
        var sessions: [String: [NightRow]] = [:]
        var seenSessions=Set<String>()
        for n in nights {
            let sessionKey="\(n.start_unix.map(String.init) ?? n.id)|\(n.end_unix ?? 0)|\(n.durationS)"
            guard seenSessions.insert(sessionKey).inserted else { continue }
            guard let day = wakeYmd(n) else { continue }
            sessions[day, default: []].append(n)
        }
        for (day, rows) in sessions {
            // A short, unclassified doze must not erase a recorded main night.
            guard let main = rows.max(by: { $0.durationS < $1.durationS }), main.stagingComplete else { continue }
            var intervals: [(Double, Double)] = []
            var legacyTotal = 0.0
            for n in rows where n.stagingComplete {
                let stages = n.analysisStages
                guard !stages.isEmpty else { continue }
                guard let start = n.start_unix else {
                    legacyTotal += Double(Sleep.asleepS(stages, inBedS: n.durationS)); continue
                }
                let step = n.durationS / Double(stages.count)
                for (i, stage) in stages.enumerated() where (1...3).contains(stage) {
                    let a = Double(start) + Double(i) * step
                    intervals.append((a, a + step))
                }
            }
            var end = -Double.infinity, total = legacyTotal
            for (a, b) in intervals.sorted(by: { $0.0 < $1.0 }) {
                total += max(0, b - max(a, end)); end = max(end, b)
            }
            if total > 0 { byDay[day] = total }
        }
        guard let anchor = byDay.keys.max() else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let fmt = DateFormatter()
        fmt.calendar = cal; fmt.timeZone = cal.timeZone; fmt.dateFormat = "yyyy-MM-dd"
        guard let anchorDate = fmt.date(from: anchor) else { return nil }

        func date(_ offset: Int, from base: Date) -> String {
            fmt.string(from: cal.date(byAdding: .day, value: offset, to: base)!)
        }
        // Personalized daily need — the mirror of oura-summary's `sleep_need_s`
        // (typical sleep over the last 90 days, IQR-filtered, clamped to 7–9 h,
        // causal so a night never sets its own need). Keep the two in sync.
        var baselineCache:[String:(need:Double,average:Double?,count:Int)]=[:]
        func baseline(on day: Date) -> (need:Double,average:Double?,count:Int) {
            let key=fmt.string(from:day)
            if let saved=baselineCache[key] { return saved }
            var vals: [Double] = (1...90).compactMap { byDay[date(-$0, from: day)] }.filter { $0 > 0 }
            let average=vals.isEmpty ? nil : vals.reduce(0,+)/Double(vals.count)
            guard vals.count >= 14 else {
                let result=(need:defaultNeedS,average:average,count:vals.count);baselineCache[key]=result;return result
            }
            vals.sort()
            func quantile(_ p: Double) -> Double {
                let idx = p * Double(vals.count - 1)
                let lo = Int(idx.rounded(.down)), hi = Int(idx.rounded(.up))
                return vals[lo] + (vals[hi] - vals[lo]) * (idx - Double(lo))
            }
            let q1 = quantile(0.25), q3 = quantile(0.75), fence = 1.5 * (q3 - q1)
            let kept = vals.filter { $0 >= q1 - fence && $0 <= q3 + fence }
            let mean = kept.reduce(0, +) / Double(kept.count)
            let result=(need:(min(max(mean, 7 * 3600), 9 * 3600) / 900).rounded() * 900,average:average,count:vals.count)
            baselineCache[key]=result;return result
        }
        func needS(on day:Date) -> Double { baseline(on:day).need }
        func score(ending end: Date) -> (debt: Double, recent: Double, valid: Bool, count: Int) {
            let actual = (0..<14).map { byDay[date(-$0, from: end)] ?? 0 }
            let needs = (0..<14).map { needS(on: cal.date(byAdding: .day, value: -$0, to: end)!) }
            let count = actual.filter { $0 > 0 }.count
            guard actual[0] > 0 else { return (0, 0, false, count) }
            let decay = 0.75 / 13.0
            var debt = 0.0
            for i in actual.indices where actual[i] > 0 {
                debt += (1.0 - decay * Double(i)) * (needs[i] - actual[i])
            }
            debt = min(max(debt, 0), 36_000)
            debt = (debt / 2700).rounded() * 2700
            return (debt, needs[0] - actual[0], count >= 5, count)
        }
        let days: [SleepDebtDay] = (-13...0).map { offset in
            let d = cal.date(byAdding: .day, value: offset, to: anchorDate)!
            let key = fmt.string(from: d), total = byDay[key]
            let need = needS(on: d)
            let result = score(ending: d)
            return SleepDebtDay(date: key, total_sleep_min: total.map { ($0 / 60).rounded() },
                                sleep_need_min: (need / 60).rounded(),
                                shortfall_min: total.map { ((need - $0) / 60).rounded() },
                                cumulative_debt_min: result.valid ? (result.debt / 60).rounded() : nil,
                                valid_days: result.count)
        }
        let current = score(ending: anchorDate)
        let minutes = current.valid ? (current.debt / 60).rounded() : 0
        let state = minutes >= 540 ? "high" : minutes >= 360 ? "moderate" : minutes >= 180 ? "low" : "none"
        let personal=baseline(on:anchorDate)
        return SleepDebtSummary(personal_average_h:personal.average.map{$0/3600},baseline_days:personal.count,need_personalized:personal.count >= 14,debt_min: minutes,
                                recent_shortfall_min: current.valid ? (current.recent / 60).rounded() : 0,
                                valid: current.valid,
                                need_h: (needS(on: anchorDate) / 36).rounded() / 100,
                                valid_days: current.count,
                                window_days: 14, state: state, days: days)
    }
}


extension NightRow {
    var asleepMinutes: Double? {
        guard hasHypnogram, stagingComplete, durationS.isFinite, durationS > 0 else { return nil }
        return Double(Sleep.asleepS(analysisStages, inBedS: durationS)) / 60
    }
    /// The estimator interpolates signals: require broad observed coverage before using it.
    var canEstimateSleep: Bool {
        guard durationS > 0, let start_unix, let end_unix, end_unix > start_unix,
              let rows = series_t?.hr else { return false }
        func coversNight(_ samples: [[Double]], positive: Bool) -> Bool {
            let times = samples.compactMap { p -> Double? in
                guard p.count >= 2, p[0].isFinite, p[1].isFinite,
                      positive ? p[1] > 0 : p[1] >= 0,
                      p[0] >= Double(start_unix), p[0] <= Double(end_unix) else { return nil }
                return p[0]
            }.sorted()
            guard times.count >= 12, let first = times.first, let last = times.last,
                  first - Double(start_unix) <= 900, Double(end_unix) - last <= 900 else { return false }
            return zip(times, times.dropFirst()).allSatisfy { $1 - $0 <= 900 }
        }
        return coversNight(rows, positive: true) && coversNight(series_t?.motion ?? [], positive: false)
    }
}

extension Summary {
    mutating func applySignalSleepEstimates() {
        for i in nights.indices {
            guard !nights[i].hasHypnogram, nights[i].canEstimateSleep,
                  let stages = Sleep.estimateStages(night: nights[i]), !stages.isEmpty else { continue }
            nights[i].stages = stages; nights[i].stages_full = stages
            nights[i].staging_source = "signals"
            nights[i].staging_complete = stages.allSatisfy { (1...4).contains($0) }
            nights[i].staging_coverage_pct = 100
            let percent = { (code: Int) in Double(stages.filter { $0 == code }.count) / Double(stages.count) * 100 }
            nights[i].deep_pct = percent(1); nights[i].light_pct = percent(2)
            nights[i].rem_pct = percent(3); nights[i].wake_pct = percent(4)
            nights[i].efficiency = 100 - percent(4)
            nights[i].sleep_score = nil
            nights[i].autonomic = Sleep.autonomic(night: nights[i], stages: nights[i].analysisStages)
        }
        sleepDebt = stagedSleepDebt()
    }
}
