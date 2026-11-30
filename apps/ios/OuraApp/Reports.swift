import SwiftUI

// Full-page, research-grade sleep & activity reports — the iOS counterpart to the web
// dashboard's `sleepReport`/`activityReport` (see docs/clients-web-and-ios.md). The raw
// per-night signal series arrive from build_summary (NightRow.series); the hypnogram is
// the on-device SleepNet output (NightRow.stages, TORCH build). Sleep metrics + debt are
// computed here in Swift, mirroring crates/oura-summary so both clients agree.

// ── research-grade primitives ────────────────────────────────────────────────
// A section rule: a hairline with a small all-caps mono label riding it.
struct Rule: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(spacing: 10) {
            Text(text.capitalized).font(Obs.serif(24,.semibold)).foregroundStyle(Obs.ink)
            Rectangle().fill(Obs.trace.opacity(0.5)).frame(height: 0.5)
        }
    }
}

// A big mono datum with a tiny uppercase caption — the readout atom.
struct Readout: View {
    let value: String
    let caption: String
    var accent: Color = Obs.ink
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(Obs.serif(26,.semibold)).foregroundStyle(accent).monospacedDigit()
            Text(caption).font(.caption).foregroundStyle(Obs.ink2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// ── the polysomnograph: hypnogram + aligned signal lanes + a touch scrubber ──
struct Polysomnograph: View {
    let night: NightRow
    @State private var cursorF: Double? = nil
    private let gutterW: CGFloat = 76
    private let hypH: CGFloat = 84
    private let laneH: CGFloat = 44
    private let axisH: CGFloat = 18

    private struct Lane { let label: String; let unit: String; let signal: SignalLane?; let stages: [Int]?; var stageSpan: [Double]? = nil }
    private struct SignalLane {
        let v: [Double]
        let color: Color
        let dp: Int
        let span: [Double]
        var times: [Double]? = nil
        var timed: [Sleep.TimedSample]? = nil
    }

    private var lanes: [Lane] {
        var out: [Lane] = []
        // The official app's main chart: 5-minute blocks laid from the first NSSA epoch.
        if let st5 = night.stages_5min, !st5.isEmpty, let s0 = night.start_unix, let e0 = night.end_unix, e0 > s0 {
            let t0 = night.stages_t0_unix ?? Double(s0)
            let span = Double(e0 - s0)
            let a = (t0 - Double(s0)) / span, b = (t0 + Double(st5.count) * 300 - Double(s0)) / span
            out.append(Lane(label: "Hypnogram · 5 min (Oura app)", unit: "", signal: nil, stages: st5, stageSpan: [a, b]))
        }
        if let st = night.hypnogram, st.count > 1 { out.append(Lane(label: "Hypnogram", unit: "", signal: nil, stages: night.analysisStages)) }
        func sig(_ label: String, _ unit: String, _ v: [Double]?, _ color: Color,
                 _ dp: Int = 0, span: [Double]? = nil, times: [Double]? = nil,
                 rawTimed: [[Double]]? = nil) {
            if let timed = Sleep.timedSamples(rawTimed, startUnix: night.start_unix, endUnix: night.end_unix),
               timed.count > 1 {
                let vals = timed.map(\.value)
                let coverage = [timed.first!.fraction, timed.last!.fraction]
                out.append(Lane(label: label, unit: unit,
                                signal: SignalLane(v: vals, color: color, dp: dp,
                                                   span: coverage, timed: timed), stages: nil))
                return
            }
            guard let v, v.count > 1 else { return }
            let coverage = span.flatMap { $0.count == 2 ? $0 : nil } ?? [0, 1]
            out.append(Lane(label: label, unit: unit,
                            signal: SignalLane(v: v, color: color, dp: dp,
                                               span: coverage, times: times), stages: nil))
        }
        let s = night.series
        let st = night.series_t
        sig("Heart rate", "bpm", s?.hr, Obs.chart, rawTimed: st?.hr)
        sig("HRV", "ms", s?.hrv, Obs.chart, rawTimed: st?.hrv)
        sig("Blood O₂", "%", s?.spo2, Obs.chart, rawTimed: st?.spo2)
        sig("Skin temp", "°F", s?.temp.compactMap { HealthDisplay.fahrenheit($0) }, Obs.chart, 1, span: s?.temp_span,
            rawTimed: (st?.temp).map { rows in rows.compactMap { p -> [Double]? in
                guard p.count >= 2, let value = HealthDisplay.fahrenheit(p[1]) else { return nil }
                return [p[0], value]
            } })
        // Prefer timestamped motion (`series_t.motion`), falling back to `series.motion_time`.
        // Legacy exports lost motion timestamps; do not invent their positions.
        if let timedMotion = Sleep.timedSamples(st?.motion, startUnix: night.start_unix, endUnix: night.end_unix),
           timedMotion.count > 1 {
            sig("Motion", "s", timedMotion.map(\.value), Obs.chart, times: timedMotion.map(\.fraction))
        } else if let times = s?.motion_time, times.count == s?.motion.count {
            sig("Motion", "s", s?.motion, Obs.chart, times: times)
        }
        return out
    }

    private var totalH: CGFloat {
        lanes.reduce(0) { $0 + ($1.stages != nil ? hypH : laneH) } + axisH
    }

    var body: some View {
        let win = nightWindow(night)
        GeometryReader { geo in
            let plotW = geo.size.width - gutterW
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(lanes.indices, id: \.self) { i in
                        laneRow(lanes[i], plotW: plotW)
                        if i < lanes.count - 1 { Rectangle().fill(Obs.trace.opacity(0.25)).frame(height: 0.5) }
                    }
                    axisRow(win, plotW: plotW)
                }
                if let f = cursorF {
                    Rectangle().fill(Obs.ink.opacity(0.85)).frame(width: 1, height: totalH - axisH)
                        .offset(x: gutterW + CGFloat(f) * plotW)
                        .allowsHitTesting(false)
                    Text(clockAt(win, f)).font(Obs.mono(10, .medium)).foregroundStyle(Obs.paper)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Obs.ink, in: RoundedRectangle(cornerRadius: 4))
                        .offset(x: gutterW + CGFloat(f) * plotW - 18, y: -2)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in cursorF = Double(max(0, min(1, (g.location.x - gutterW) / plotW))) }
                .onEnded { _ in cursorF = nil })
        }
        .frame(height: totalH)
    }

    @ViewBuilder private func laneRow(_ lane: Lane, plotW: CGFloat) -> some View {
        let h = lane.stages != nil ? hypH : laneH
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(lane.label).font(Obs.mono(10)).foregroundStyle(Obs.ink2)
                Text(gutterValue(lane)).font(Obs.mono(12, .medium)).foregroundStyle(Obs.ink).monospacedDigit()
            }
            .frame(width: gutterW, alignment: .leading)
            Group {
                if let st = lane.stages { HypnoCanvas(stages: st, span: lane.stageSpan) }
                else if let s = lane.signal { SignalCanvas(v: s.v, color: s.color, span: s.span, times: s.times, timed: s.timed) }
            }
            .frame(width: plotW, height: h)
        }
        .frame(height: h)
    }

    private func gutterValue(_ lane: Lane) -> String {
        if let st = lane.stages, let sp = lane.stageSpan {
            guard let f = cursorF else { return "" }
            guard f >= sp[0], f < sp[1] else { return "—" }
            let local = (f - sp[0]) / max(1e-9, sp[1] - sp[0])
            return stageName(st[min(st.count - 1, max(0, Int(local * Double(st.count))))])
        }
        if let st = lane.stages {
            guard let f = cursorF else { return "" }
            let code = st[min(st.count - 1, max(0, Int(f * Double(st.count - 1))))]
            return stageName(code)
        }
        guard let s = lane.signal else { return "" }
        let fmt = { (x: Double) in s.dp > 0 ? String(format: "%.\(s.dp)f", x) : String(Int(x.rounded())) }
        if let f = cursorF {
            if let timed = s.timed {
                guard let val = Sleep.sampleAt(fraction: f, in: timed, durationSeconds: night.durationS) else { return "–" }
                return "\(fmt(val)) \(lane.unit)"
            }
            guard f >= s.span[0], f <= s.span[1] else { return "–" }
            if let times = s.times {
                guard let index = times.indices.min(by: { abs(times[$0] - f) < abs(times[$1] - f) }),
                      abs(times[index] - f) * night.durationS <= 30 else { return "–" }
                return "\(fmt(s.v[index])) \(lane.unit)"
            }
            let local = (f - s.span[0]) / max(1e-9, s.span[1] - s.span[0])
            let v = s.v[min(s.v.count - 1, max(0, Int(local * Double(s.v.count - 1))))]
            return "\(fmt(v)) \(lane.unit)"
        }
        let mean = s.v.reduce(0, +) / Double(s.v.count)
        return "\(fmt(mean)) \(lane.unit)"
    }

    private func axisRow(_ win: (a: Int, b: Int, span: Int), plotW: CGFloat) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: gutterW)
            GeometryReader { g in
                ForEach(hourTicks(win), id: \.self) { t in
                    Text(String(format: "%02d", (t % 1440) / 60))
                        .font(Obs.mono(9)).foregroundStyle(Obs.ink2)
                        .position(x: CGFloat(Double(t - win.a) / Double(win.span)) * g.size.width, y: 8)
                }
            }.frame(width: plotW, height: axisH)
        }
        .frame(height: axisH)
    }
}

// stepped clinical hypnogram: y = stage level (Awake top → Deep bottom), colored runs.
private struct HypnoCanvas: View {
    let stages: [Int]
    /// When set, the stages are blocks spanning [span0, span1] of the night (edge mapping).
    var span: [Double]? = nil
    var body: some View {
        Canvas { ctx, size in
            let n = stages.count
            guard n > (span == nil ? 1 : 0) else { return }
            let padT: CGFloat = 8, plotH = size.height - 16
            let lvl = { (c: Int) -> CGFloat in switch c { case 1: return 3; case 2: return 2; case 3: return 1; default: return 0 } }
            let yOf = { (l: CGFloat) in padT + l / 3 * plotH }
            let xOf = { (i: Int) -> CGFloat in
                if let sp = span { return size.width * CGFloat(sp[0] + (sp[1] - sp[0]) * Double(i) / Double(n)) }
                return size.width * CGFloat(i) / CGFloat(n - 1)
            }
            for l in 0..<4 {
                let y = yOf(CGFloat(l))
                ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) },
                           with: .color(Obs.trace.opacity(0.25)), lineWidth: 0.5)
            }
            var i = 0; var prev: CGFloat? = nil
            while i < n {
                let code = stages[i]
                if code == 0 { prev = nil; i += 1; continue }
                var j = i
                while j < n, stages[j] == code { j += 1 }
                let x1 = xOf(i), x2 = xOf(span == nil ? min(j, n - 1) : j), y = yOf(lvl(code))
                if let p = prev {
                    ctx.stroke(Path { $0.move(to: CGPoint(x: x1, y: p)); $0.addLine(to: CGPoint(x: x1, y: y)) },
                               with: .color(Obs.trace.opacity(0.6)), lineWidth: 0.8)
                }
                ctx.stroke(Path { $0.move(to: CGPoint(x: x1, y: y)); $0.addLine(to: CGPoint(x: x2, y: y)) },
                           with: .color(Obs.stage(code)), lineWidth: 2.2)
                prev = y; i = j
            }
        }
    }
}

// auto-scaled polyline + faint fill + dashed mean for one signal lane.
private struct SignalCanvas: View {
    let v: [Double]
    let color: Color
    let span: [Double]
    var times: [Double]? = nil
    var timed: [Sleep.TimedSample]? = nil
    var body: some View {
        Canvas { ctx, size in
            guard v.count > 1 else { return }
            if let times, times.count == v.count {
                let lo = min(0, v.min()!), hi = max(lo + 1, v.max()!)
                for i in v.indices {
                    let x = size.width * CGFloat(times[i])
                    let y = 5 + (1 - CGFloat((v[i] - lo) / (hi - lo))) * (size.height - 10)
                    ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: size.height - 5)); $0.addLine(to: CGPoint(x: x, y: y)) },
                               with: .color(color), lineWidth: 1.5)
                }
                return
            }
            let lo = v.min()!, hi = v.max()!, rng = max(hi - lo, 1e-6)
            let pad: CGFloat = 5
            if let timed, timed.count > 1 {
                func pt(_ s: Sleep.TimedSample) -> CGPoint {
                    CGPoint(x: size.width * CGFloat(s.fraction),
                            y: pad + (1 - CGFloat((s.value - lo) / rng)) * (size.height - 2 * pad))
                }
                for seg in Sleep.contiguousSegments(timed) {
                    var line = Path()
                    let first = pt(seg[0])
                    line.move(to: first)
                    if seg.count == 1 {
                        let endX = min(size.width, first.x + 1.5)
                        line.addLine(to: CGPoint(x: endX, y: first.y))
                        var area = line
                        area.addLine(to: CGPoint(x: endX, y: size.height))
                        area.addLine(to: CGPoint(x: first.x, y: size.height))
                        area.closeSubpath()
                        ctx.fill(area, with: .color(color.opacity(0.10)))
                    } else {
                        for sample in seg.dropFirst() { line.addLine(to: pt(sample)) }
                        let last = pt(seg.last!)
                        var area = line
                        area.addLine(to: CGPoint(x: last.x, y: size.height))
                        area.addLine(to: CGPoint(x: first.x, y: size.height))
                        area.closeSubpath()
                        ctx.fill(area, with: .color(color.opacity(0.10)))
                    }
                    ctx.stroke(line, with: .color(color), lineWidth: 1.3)
                }
                let x0 = size.width * CGFloat(timed.first!.fraction)
                let x1 = size.width * CGFloat(timed.last!.fraction)
                let mean = v.reduce(0, +) / Double(v.count)
                let my = pad + (1 - CGFloat((mean - lo) / rng)) * (size.height - 2 * pad)
                ctx.stroke(Path { $0.move(to: CGPoint(x: x0, y: my)); $0.addLine(to: CGPoint(x: x1, y: my)) },
                           with: .color(color.opacity(0.4)), style: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
                return
            }
            func pt(_ i: Int) -> CGPoint {
                CGPoint(x: size.width * CGFloat(span[0] + (span[1] - span[0]) * Double(i) / Double(v.count - 1)),
                        y: pad + (1 - CGFloat((v[i] - lo) / rng)) * (size.height - 2 * pad))
            }
            var line = Path(); line.move(to: pt(0)); for i in 1..<v.count { line.addLine(to: pt(i)) }
            let x0 = size.width * CGFloat(span[0]), x1 = size.width * CGFloat(span[1])
            var area = line; area.addLine(to: CGPoint(x: x1, y: size.height)); area.addLine(to: CGPoint(x: x0, y: size.height)); area.closeSubpath()
            ctx.fill(area, with: .color(color.opacity(0.10)))
            let mean = v.reduce(0, +) / Double(v.count)
            let my = pad + (1 - CGFloat((mean - lo) / rng)) * (size.height - 2 * pad)
            ctx.stroke(Path { $0.move(to: CGPoint(x: x0, y: my)); $0.addLine(to: CGPoint(x: x1, y: my)) },
                       with: .color(color.opacity(0.4)), style: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
            ctx.stroke(line, with: .color(color), lineWidth: 1.3)
        }
    }
}

// stage-proportion bar (Deep/Light/REM/Awake)
private struct StageBar: View {
    let n: NightRow
    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach([(1, n.deep_pct), (2, n.light_pct), (3, n.rem_pct), (4, n.wake_pct)], id: \.0) { code, pct in
                    Rectangle().fill(Obs.stage(code)).frame(width: geo.size.width * CGFloat((pct ?? 0) / 100))
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 10).clipShape(RoundedRectangle(cornerRadius: 3))
    }
}

// ── time helpers ─────────────────────────────────────────────────────────────
private func hm2min(_ s: String?) -> Int { let p = (s ?? "0:0").split(separator: ":").map { Int($0) ?? 0 }; return (p.first ?? 0) * 60 + (p.count > 1 ? p[1] : 0) }
private func nightWindow(_ n: NightRow) -> (a: Int, b: Int, span: Int) {
    let a = hm2min(n.start); var b = hm2min(n.end); if b <= a { b += 1440 }
    return (a, b, max(1, b - a))
}
private func clockAt(_ win: (a: Int, b: Int, span: Int), _ f: Double) -> String {
    let t = (win.a + Int((Double(win.span) * f).rounded())) % 1440
    return String(format: "%02d:%02d", t / 60, t % 60)
}
private func hourTicks(_ win: (a: Int, b: Int, span: Int)) -> [Int] {
    var t = ((win.a + 59) / 60) * 60; var out: [Int] = []
    while t <= win.b { out.append(t); t += 60 }
    return out
}
private func stageName(_ c: Int) -> String { switch c { case 1: return "Deep"; case 2: return "Light"; case 3: return "REM"; case 4: return "Awake"; default: return "No data" } }

private func debtDuration(_ minutes: Double) -> String {
    let m = max(0, Int(minutes.rounded()))
    return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
}

private func debtStateCopy(_ state: String) -> String {
    switch state {
    case "high": return "Your sleep debt is high right now. Prioritize several consistent nights with enough sleep."
    case "moderate": return "You’ve built up a moderate amount of sleep debt. A few longer nights can help you recover."
    case "low": return "You’re mostly meeting your sleep need, with a small amount left to recover."
    default: return "You’ve met your sleep need consistently over the past two weeks."
    }
}

struct SleepDebtCard: View {
    let debt: SleepDebtSummary
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    ObsTag("sleep debt", icon: "moon.zzz.fill")
                    Spacer()
                    Text("past \(debt.window_days) days").font(Obs.mono(10)).foregroundStyle(Obs.ink2)
                    Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(Obs.trace)
                }
                if debt.valid {
                    HStack(alignment: .firstTextBaseline) {
                        Text(debtDuration(debt.debt_min)).font(Obs.mono(26, .medium)).foregroundStyle(Obs.debt(debt.state))
                        Text(debt.state).font(Obs.mono(11, .medium)).foregroundStyle(Obs.debt(debt.state)).textCase(.uppercase)
                    }
                    Text(debtStateCopy(debt.state)).font(Obs.prose(14)).foregroundStyle(Obs.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("\(debt.valid_days) of 5 nights").font(Obs.mono(14, .medium)).foregroundStyle(Obs.ink2)
                    Text("Needs 5 nights of sleep in the past 2 weeks.")
                        .font(Obs.mono(11)).foregroundStyle(Obs.muted)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// A readable summary first; personal ranges are available on demand.
/// The literature-based sleep score, with its components opened up.
///
/// The number matters less than the breakdown: every component names the paper its
/// thresholds came from, so a bad score can be argued with rather than believed.
struct SleepScoreCard: View {
    let score: SleepScore
    var breathRate: Double? = nil
    @State private var expanded = false

    private var tint: Color {
        switch score.score {
        case 85...: return Obs.good
        case 70..<85: return Obs.chart
        default: return Obs.bad
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(Int(score.score))")
                    .font(Obs.mono(38, .medium)).foregroundStyle(tint).monospacedDigit()
                VStack(alignment: .leading, spacing: 2) {
                    Text("/ 100").font(Obs.mono(12)).foregroundStyle(Obs.ink2)

                }
                Spacer()
                if let breathRate {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(String(format: "%.1f", breathRate))
                            .font(Obs.mono(15, .medium)).foregroundStyle(Obs.ink).monospacedDigit()
                        Text("br/min").font(Obs.mono(9)).foregroundStyle(Obs.muted)
                    }
                }
            }

            ForEach(score.components) { component in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(component.label.capitalized + " contribution").font(Obs.mono(11)).foregroundStyle(Obs.ink2)
                        Spacer()
                        Text("\(Int(component.score)) / 100")
                            .font(Obs.mono(11, .medium)).foregroundStyle(Obs.ink).monospacedDigit()
                    }
                    // bar width is the component score; opacity is how much it counted
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Obs.rule).frame(height: 3)
                            Rectangle()
                                .fill(Obs.chart.opacity(0.35 + 0.65 * min(1, component.weight * 3)))
                                .frame(width: geo.size.width * component.score / 100, height: 3)
                        }
                    }
                    .frame(height: 3)
                }
            }

        }
        .obsCard()
    }
}

struct IllnessCard: View {
    let illness: IllnessResult
    @State private var showDetails = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let names = [
        "AverageBreath": "Breathing rate", "LowestHeartRate": "Lowest heart rate",
        "AverageHrv": "Heart rate variability", "TemperatureDeviation": "Temperature change",
    ]
    private static let units = [
        "AverageBreath": "br/min", "LowestHeartRate": "bpm", "AverageHrv": "ms", "TemperatureDeviation": "°F",
    ]
    private static let order = ["AverageBreath", "LowestHeartRate", "AverageHrv", "TemperatureDeviation"]
    private var tint: Color {
        switch illness.trafficLight {
        case "NO_SIGNS": return Obs.good
        case "MINOR_SIGNS": return Obs.bad
        case "MAJOR_SIGNS": return Obs.alert
        default: return Obs.muted
        }
    }
    private var status: String {
        switch illness.trafficLight {
        case "NO_SIGNS": return "No signs"
        case "MINOR_SIGNS": return "Minor signs"
        case "MAJOR_SIGNS": return "Major signs"
        default: return "No result yet"
        }
    }
    private var explanation: String {
        switch illness.status {
        case "NO_SIGNS":
            // The decision comes from the model's overall score, not a count of flags:
            // a night can have biometrics out of range and still not add up to strain.
            let flagged = illness.biomarkers.filter(\.indicatesSymptoms).count
            return flagged == 0
                ? "Your overnight biometrics are within their usual ranges."
                : "\(flagged == 1 ? "One overnight biometric is" : "\(flagged) overnight biometrics are") outside your usual range, but together they don’t match the pattern of your body fighting something."
        case "MINOR_SIGNS": return "Some overnight biometrics are outside your usual ranges."
        case "MAJOR_SIGNS": return "Several overnight biometrics are outside your usual ranges."
        case "MISSING_LAST_NIGHT_SLEEP": return "Wear your ring overnight, then sync to see your latest result."
        default: return "Your radar needs at least 7 nights of data from the last 14 days."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Symptom radar").font(Obs.serif(26,.semibold)).foregroundStyle(Obs.ink)
                Spacer(minLength: 12)
                Text(illness.date).font(Obs.mono(10)).foregroundStyle(Obs.ink2)
            }
            VStack(alignment: .leading, spacing: 8) {
                Label(illness.available ? status : "Getting to know you",
                      systemImage: illness.available ? (illness.trafficLight == "NO_SIGNS" ? "checkmark.circle" : "waveform.path.ecg") : "moon")
                    .font(Obs.mono(18, .medium))
                    .foregroundStyle(illness.available ? tint : Obs.ink2)
                Text(explanation).font(Obs.prose(14)).foregroundStyle(Obs.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if illness.available {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        showDetails.toggle()
                    }
                } label: {
                    HStack {
                        Text(showDetails ? "Hide details" : "View details")
                        Spacer()
                        Image(systemName: showDetails ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                    }
                    .font(Obs.mono(12, .medium))
                    .foregroundStyle(Obs.ink)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(showDetails ? "Expanded" : "Collapsed")
                .accessibilityHint("Shows overnight measurements and personal ranges")
            }
            if illness.available && showDetails {
                Rectangle().fill(Obs.rule).frame(height: 1)
                Text("Overnight measurements")
                    .font(.subheadline.weight(.medium)).foregroundStyle(Obs.ink)
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Self.order, id: \.self) { type in
                        if let biomarker = illness.biomarkers.first(where: { $0.type == type }) {
                            BiomarkerRow(name: Self.names[type] ?? type,
                                         unit: Self.units[type] ?? "", biomarker: biomarker)
                        }
                    }
                }
                if illness.biomarkers.isEmpty {
                    Text("Measurement details aren’t available for this result.")
                        .font(.subheadline).foregroundStyle(Obs.muted)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Based on \(illness.daysWithData) nights in the past 30 days")
                        .font(.caption).foregroundStyle(Obs.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BiomarkerRow: View {
    let name: String
    let unit: String
    let biomarker: IllnessBiomarker
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var change: String {
        switch biomarker.reason {
        case "ELEVATED": return "Above usual"
        case "DECREASED": return "Below usual"
        default: return "Outside usual range"
        }
    }
    private func formatted(_ value: Double) -> String {
        guard value.isFinite else { return "–" }
        return unit == "°F"
            ? (value * 1.8).formatted(.number.precision(.fractionLength(1)))
            : value.formatted(.number.precision(.fractionLength(0...1)))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            layout {
                Text(name).font(.subheadline).foregroundStyle(Obs.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Text("\(formatted(biomarker.value)) \(unit)")
                    .font(.subheadline.weight(.medium)).monospacedDigit()
                    .foregroundStyle(biomarker.indicatesSymptoms ? Obs.alert : Obs.ink)
                    .fixedSize()
            }
            if biomarker.indicatesSymptoms {
                Text(change).font(.caption).foregroundStyle(Obs.alert)
            }
            if biomarker.lower.isFinite && biomarker.upper.isFinite && biomarker.lower <= biomarker.upper {
                PersonalRangeTrack(value:biomarker.value,lower:biomarker.lower,upper:biomarker.upper)

                Text("Personal range: \(formatted(biomarker.lower)) to \(formatted(biomarker.upper)) \(unit)")
                    .font(.caption).foregroundStyle(Obs.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Personal range unavailable").font(.caption).foregroundStyle(Obs.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private enum DebtGraph: String, CaseIterable { case debt = "Cumulative debt", sleep = "Total sleep" }

private struct SleepDebtChart:View {
    let debt:SleepDebtSummary
    let mode:DebtGraph
    var body:some View {
        let plot=DebtChartData(debt:debt,totalSleep:mode == .sleep)
        VStack(alignment:.leading,spacing:12) {
            if plot.points.isEmpty {
                Text(mode == .sleep ? "No recorded sleep in this window." : "Debt history appears once five recorded sleep days are available.")
                    .font(.subheadline).foregroundStyle(Obs.ink2).frame(maxWidth:.infinity,minHeight:150,alignment:.center)
            } else {
                HStack { Text("\(Int(plot.upper/60)) h");Spacer();Text(mode == .sleep ? "Sleep and daily baseline" : "Cumulative debt") }.font(.caption).foregroundStyle(Obs.ink2)
                Canvas { ctx,size in
                    let padding:CGFloat=8,w=max(1,size.width-2*padding),h=max(1,size.height-2*padding)
                    func x(_ i:Int)->CGFloat { padding+CGFloat(i)/CGFloat(max(1,debt.days.count-1))*w }
                    func y(_ v:Double)->CGFloat { padding+h-CGFloat(max(0,min(1,v/plot.upper)))*h }
                    for fraction in [0.0,0.25,0.5,0.75,1.0] {
                        var line=Path();let yy=padding+h*CGFloat(fraction)
                        line.move(to:CGPoint(x:padding,y:yy));line.addLine(to:CGPoint(x:padding+w,y:yy))
                        ctx.stroke(line,with:.color(Obs.rule),lineWidth:0.5)
                    }
                    if mode == .sleep {
                        var need=Path();var started=false
                        for (i,day) in debt.days.enumerated() {
                            guard day.sleep_need_min.isFinite else { started=false;continue }
                            let p=CGPoint(x:x(i),y:y(day.sleep_need_min))
                            if started { need.addLine(to:p) } else { need.move(to:p);started=true }
                        }
                        ctx.stroke(need,with:.color(Obs.ink2),style:StrokeStyle(lineWidth:1,dash:[4,4]))
                    }
                    var line=Path();var previous:Int?
                    for point in plot.points {
                        let p=CGPoint(x:x(point.index),y:y(point.value))
                        if previous == point.index-1 { line.addLine(to:p) } else { line.move(to:p) }
                        previous=point.index
                        ctx.fill(Path(ellipseIn:CGRect(x:p.x-3,y:p.y-3,width:6,height:6)),with:.color(Obs.chart))
                    }
                    ctx.stroke(line,with:.color(Obs.chart),style:StrokeStyle(lineWidth:2,lineCap:.round,lineJoin:.round))
                }.frame(height:180).accessibilityHidden(true)
                HStack { Text(debt.days.first?.date.suffix(5) ?? "");Spacer();Text("0 h");Spacer();Text(debt.days.last?.date.suffix(5) ?? "") }.font(.caption).foregroundStyle(Obs.ink2)
            }
            DisclosureGroup("Dated readings") {
                ForEach(debt.days) { day in
                    VStack(alignment:.leading,spacing:5) {
                        HStack {
                            Text(HealthDisplay.dateLabel(day.date));Spacer()
                            Text(HealthDisplay.sleepDuration(mode == .sleep ? day.total_sleep_min : day.cumulative_debt_min)).monospacedDigit()
                        }
                        Text("Baseline \(HealthDisplay.sleepDuration(day.sleep_need_min))").font(.caption).foregroundStyle(Obs.ink2)
                    }.padding(.vertical,7).accessibilityElement(children:.combine)
                }
            }.font(.subheadline).tint(Obs.link)
        }
    }
}

struct SleepDebtDetail: View {
    let debt: SleepDebtSummary
    @Environment(\.dismiss) private var dismiss
    @State private var graph = DebtGraph.debt
    var body: some View {
        NavigationStack {
            ZStack {
                Obs.canvas.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if debt.valid {
                            Text(debtDuration(debt.debt_min)).font(Obs.mono(34, .medium)).foregroundStyle(Obs.debt(debt.state))
                            Text(debt.debt_min == 0 ? "No weighted sleep shortfall across the recorded days." : debtStateCopy(debt.state)).font(Obs.prose(16)).foregroundStyle(Obs.ink2)
                            Text("\(debt.valid_days) of 14 days recorded. Unclassified naps do not remove a recorded main night.")
                                .font(.footnote).foregroundStyle(Obs.ink2)
                        } else {
                            Text("Not enough data yet").font(Obs.prose(22, .semibold)).foregroundStyle(Obs.ink)
                            Text("\(debt.valid_days) of 5 sleep days available within the past 2 weeks.")
                                .font(Obs.mono(12)).foregroundStyle(Obs.ink2)
                        }
                        Picker("Graph", selection: $graph) {
                            ForEach(DebtGraph.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented)
                        SleepDebtChart(debt: debt, mode: graph)
                        Rule("Your sleep baseline")
                        HStack {
                            Readout(value:HealthDisplay.sleepDuration(debt.personal_average_h.map{$0*60}),caption:"Personal average")
                            Readout(value:HealthDisplay.sleepDuration(debt.need_h*60),caption:"Baseline used")
                        }
                        Text(debt.need_personalized == true ? "Based on \(debt.baseline_days ?? 0) prior recorded days within 90 days. Unusual nights are filtered when setting the baseline." : "The baseline is 8 hours until 14 prior recorded days are available. Your personal average uses the recorded days available so far.")
                            .font(.footnote).foregroundStyle(Obs.ink2)
                        Text("Your sleep goal is separate. Each date uses its own baseline; missing days do not count as zero sleep.").font(.footnote).foregroundStyle(Obs.ink2)
                        Rule("how it works")
                        Text("Sleep debt combines the difference between sleep and that day’s baseline over 14 days. Main sleep and naps count together. Recent days carry more weight; longer sleep offsets shortfall. The result uses 45-minute increments. At least five recorded days are needed.")
                            .font(Obs.prose(14)).foregroundStyle(Obs.ink2).fixedSize(horizontal: false, vertical: true)
                    }.padding(24)
                }
            }
            .navigationTitle("sleep debt").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }
}

// ── the full-page report (sleep ⇄ activity) ──────────────────────────────────
struct DayAnalysisContext {
    var summary: Summary?
    var isBusy: Bool
    var refresh: (DayAnalysisRequest) async -> String?
}

private struct DayAnalysisContextKey: EnvironmentKey {
    static let defaultValue: DayAnalysisContext? = nil
}

extension EnvironmentValues {
    var dayAnalysis: DayAnalysisContext? {
        get { self[DayAnalysisContextKey.self] }
        set { self[DayAnalysisContextKey.self] = newValue }
    }
}

struct DayReportView: View {
    let s: Summary
    let day: String
    @State var tab: Tab
    var embedded = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dayAnalysis) private var analysis
    @State private var refreshing: Tab?
    @State private var refreshMessages: [String: String] = [:]
    @State private var exportFile: URL?
    @State private var exportNote: String?
    @State private var autoRefreshedDays: Set<String> = []
    typealias Tab = DayAnalysisKind

    var body: some View {
        ZStack {
            Obs.canvas.ignoresSafeArea()
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        if !embedded {
                            Button { dismiss() } label: {
                                Image(systemName: "chevron.left")
                                    .frame(minWidth: 44, minHeight: 44)
                            }.accessibilityLabel("Back")
                            Text(HealthDisplay.dateLabel(day)).font(.headline)
                        }
                        Spacer(minLength: 6)
                        if let analysis { refreshButton(analysis).frame(minWidth: 44, minHeight: 44) }
                        exportMenu.frame(minWidth: 44, minHeight: 44)
                    }
                    Picker("", selection: $tab) {
                        ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Report section")
                }
                .padding(.leading, 12).padding(.trailing, 14).padding(.vertical, 10)
                .overlay(alignment: .bottom) { Rectangle().fill(Obs.trace.opacity(0.3)).frame(height: 0.5) }

                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        if let analysis, let note = refreshNote(analysis) {
                            Text(note)
                                .font(.footnote).foregroundStyle(Obs.muted)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.updatesFrequently)
                        }
                        if tab == .sleep { SleepReport(s: analysis?.summary ?? s, day: day) }
                        else { ActivityReport(s: analysis?.summary ?? s, day: day) }
                    }
                    .obsCard(padding: 18, radius: 24)
                    .padding(16).padding(.bottom, 40)
                }
            }
        }
        .navigationTitle(HealthDisplay.dateLabel(day))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(embedded ? .visible : .hidden, for: .navigationBar)
        .sheet(isPresented: Binding(get: { exportFile != nil }, set: { if !$0 { exportFile = nil } })) {
            if let exportFile { DiagnosticsShare(url: exportFile) }
        }
        .task(id: "\(day)-\(tab.rawValue)") {
            guard tab == .sleep,
                  !autoRefreshedDays.contains(day),
                  let analysis,
                  !analysis.isBusy,
                  refreshing == nil,
                  let n = (analysis.summary ?? s).night(forDay: day),
                  !n.hasHypnogram,
                  n.hasSignals else { return }
            autoRefreshedDays.insert(day)
            refreshing = .sleep
            let error = await analysis.refresh(DayAnalysisRequest(day: day, kind: .sleep))
            if let error { refreshMessages[Tab.sleep.rawValue] = error }
            refreshing = nil
        }
    }

    /// Rerun the selected analysis for this day. Lives in the header as an icon so the
    /// report itself starts right under the title.
    private func refreshButton(_ analysis: DayAnalysisContext) -> some View {
        Button {
            let selected = tab
            refreshing = selected
            refreshMessages[selected.rawValue] = nil
            Task {
                let error = await analysis.refresh(DayAnalysisRequest(day: day, kind: selected))
                refreshMessages[selected.rawValue] = error ?? "Analysis updated."
                refreshing = nil
            }
        } label: {
            Group {
                if refreshing == tab { ProgressView().controlSize(.small) }
                else { Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .medium)) }
            }
            .foregroundStyle(Obs.ink2)
            .frame(width: 34, height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(refreshing != nil || analysis.isBusy)
        .opacity(analysis.isBusy && refreshing == nil ? 0.4 : 1)
        .accessibilityLabel(refreshing == tab ? "Refreshing \(tab.rawValue.lowercased()) analysis"
                            : "Refresh \(tab.rawValue.lowercased()) analysis")
    }

    /// Only shown while a refresh runs or right after one, so the report keeps its space.
    private func refreshNote(_ analysis: DayAnalysisContext) -> String? {
        if let message = refreshMessages[tab.rawValue] { return message }
        if refreshing == tab { return "Keep the app open while analysis runs." }
        return nil
    }

    /// The day's data as JSON — copy for a quick paste, or share as a file. Built off
    /// the main thread: a night carries its full signal series.
    private var exportMenu: some View {
        Menu {
            Button { export(share: false) } label: { Label("Copy JSON", systemImage: "doc.on.doc") }
            Button { export(share: true) } label: { Label("Share JSON…", systemImage: "square.and.arrow.up") }
        } label: {
            Image(systemName: exportNote == nil ? "square.and.arrow.up" : "checkmark")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Obs.ink2)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel(exportNote ?? "Export \(tab.rawValue.lowercased()) data as JSON")
    }

    private func export(share: Bool) {
        let summary = analysis?.summary ?? s
        let selected = tab
        Task {
            let payload = DayExport(summary: summary, day: day, kind: selected)
            let result: Result<URL?, Error> = await Task.detached {
                Result {
                    if payload.isEmpty { return nil }
                    if share { return try payload.writeTemporaryFile() }
                    DayExport.copyToPasteboard(try payload.json())
                    return nil
                }
            }.value
            switch result {
            case .success(let url):
                if payload.isEmpty { exportNote = "Nothing to export for this day."; refreshMessages[selected.rawValue] = exportNote }
                else if let url { exportFile = url }
                else { exportNote = "Copied" }
            case .failure(let error):
                dlog("export", "day \(day) \(selected.rawValue): \(error)")
                refreshMessages[selected.rawValue] = "Couldn’t build the JSON export."
            }
            if exportNote != nil {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                exportNote = nil
            }
        }
    }
}

struct SleepReport: View {
    let s: Summary
    let day: String
    var signalsOnly = false
    var sessionID: String? = nil
    @Environment(\.dayAnalysis) private var analysis
    @State private var editingBedtime = false
    @State private var bedtimeDate = Date()
    @State private var wakeupDate = Date()
    @State private var savingBedtime = false
    @State private var bedtimeError: String?

    private static func dateFromHM(_ hm: String?) -> Date {
        let parts = (hm ?? "23:00").split(separator: ":").compactMap { Int($0) }
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = parts.first ?? 23
        comps.minute = parts.count > 1 ? parts[1] : 0
        return Calendar.current.date(from: comps) ?? Date()
    }

    private static func hmFromDate(_ date: Date) -> String {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
    }

    var body: some View {
        if let n = sessionID.flatMap({ id in s.nights.first { $0.id == id } }) ?? s.night(forDay: day) {
            let metrics = (n.hypnogram.flatMap { st in Sleep.metrics(Sleep.isOuraStaging(n.staging_source) ? st : Sleep.smooth(st, 5), inBedS: n.durationS) })

            if !signalsOnly {
            SleepClockArc(night:n,showGoal:sessionID == nil)
            if let id = n.timezone_id, let zone = TimeZone(identifier: id) {
                Text(zone.abbreviation(for: Date(timeIntervalSince1970: Double(n.start_unix ?? 0))) ?? id)
                    .font(.caption).foregroundStyle(Obs.ink2)
            }
            // summary strip
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 18)], alignment: .leading, spacing: 18) {
                Readout(value: HealthDisplay.sleepDuration(n.asleepMinutes), caption: "time asleep")
                Readout(value: HealthDisplay.sleepDuration(n.in_bed_h.map { $0 * 60 }), caption: "time in bed")
                Readout(value: n.efficiency.map { "\(Int($0))%" } ?? "–", caption: "efficiency")
                Button {
                    bedtimeDate = Self.dateFromHM(n.start)
                    wakeupDate = Self.dateFromHM(n.end)
                    editingBedtime = true
                } label: {
                    Readout(value: "\(n.start ?? "–")–\(n.end ?? "–")",
                            caption: n.isBedtimeManual ? "bedtime · edited" : "bedtime · adjust",
                            accent: editingBedtime ? Obs.chart : Obs.ink)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Adjust bedtime and wake-up time")
                .accessibilityIdentifier("sleep-window-adjust")
                .accessibilityValue(n.isBedtimeManual ? "Edited" : "Automatic")
            }

            if editingBedtime {
                bedtimeEditor(n)
            }

            if sessionID == nil, let score = n.sleep_score {
                Rule("sleep score")
                SleepScoreCard(score: score, breathRate: n.breath_rate)
            }

            NavigationLink { StagesSignalsDetail(s:s,day:day,sessionID:sessionID) } label: {
                HStack {
                    VStack(alignment:.leading,spacing:7) {
                        Text("Stages and signals").font(Obs.serif(24,.semibold)).foregroundStyle(Obs.ink)
                        Text("Hypnogram, heart, oxygen, temperature and motion").font(.subheadline).foregroundStyle(Obs.ink2)
                    }
                    Spacer();Image(systemName:"chevron.right").foregroundStyle(Obs.link)
                }.frame(minHeight:64)
            }.buttonStyle(.plain)
            if sessionID == nil { NapSessions(summary: s, day: day) }
            }
            if signalsOnly {
            if n.hasHypnogram {
                if !n.stagingComplete && n.hasHypnogram {
                    Text("Incomplete sleep analysis. Gaps mean no data, not awake time; sleep metrics are withheld.")
                        .font(Obs.mono(11)).foregroundStyle(Obs.ink2)
                }
                Rule("Sleep stages & signals")
                stageLegend
                Polysomnograph(night: n).padding(.vertical,12)

                Rule("Sleep stages")
                StageBar(n: n)
                HStack(spacing: 16) {
                    ForEach([("Deep", n.deep_pct), ("Light", n.light_pct), ("REM", n.rem_pct), ("Awake", n.wake_pct)], id: \.0) { name, pct in
                        Text(name).font(Obs.mono(11)).foregroundStyle(Obs.ink2)
                            + Text(" \(Int(pct ?? 0))%").font(Obs.mono(11, .medium)).foregroundStyle(Obs.ink)
                    }
                }
                if let m = metrics { clinicalGrid(m) }

                let auto = Sleep.autonomic(night: n,
                                           stages: n.analysisStages)
                if auto.any {
                    Rule("HR & HRV by stage")
                    autonomicGrid(auto)
                }

                Rule("Sleep summary")
                if n.stagingComplete { interpretation(n, metrics) }
            } else {
                // model-free build: signals only, no hypnogram
                if hasAnySeries(n) {
                    Rule("overnight signals")
                    Polysomnograph(night: n).padding(.vertical,12)
                }
                Text("Sleep analysis is not available for this night yet.")
                    .font(Obs.mono(12)).foregroundStyle(Obs.ink2).fixedSize(horizontal: false, vertical: true)
            }
            }
        } else {
            Text("No sleep recorded for this night.").font(Obs.mono(13)).foregroundStyle(Obs.ink2)
        }
    }

    @ViewBuilder private func bedtimeEditor(_ n: NightRow) -> some View {
        let nightKey = n.date ?? day
        VStack(alignment: .leading, spacing: 10) {
            if let bedtimeError {
                Text(bedtimeError).font(.footnote).foregroundStyle(Obs.alert)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            HStack(spacing: 16) {
                HStack(spacing: 6) {
                    Text("BEDTIME").font(Obs.mono(9)).tracking(1.1).foregroundStyle(Obs.ink2)
                    DatePicker("Bedtime", selection: $bedtimeDate, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .disabled(savingBedtime)
                }
                HStack(spacing: 6) {
                    Text("WAKE-UP").font(Obs.mono(9)).tracking(1.1).foregroundStyle(Obs.ink2)
                    DatePicker("Wake-up", selection: $wakeupDate, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .disabled(savingBedtime)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 12) {
                Button {
                    let startHM = Self.hmFromDate(bedtimeDate)
                    let endHM = Self.hmFromDate(wakeupDate)
                    savingBedtime = true
                    Task {
                        do {
                            guard let analysis else { throw BedtimeSaveError.unavailable }
                            try BedtimeOverrideStore.set(startHM: startHM, endHM: endHM, forNightKey: nightKey, night: n)
                            bedtimeError = await analysis.refresh(DayAnalysisRequest(day: day, kind: .sleep))
                        } catch { bedtimeError = "Couldn’t apply the adjustment. \(error.localizedDescription)" }
                        savingBedtime = false
                        editingBedtime = bedtimeError != nil
                    }
                } label: {
                    Text(savingBedtime ? "saving…" : "apply")
                        .font(Obs.mono(11, .medium))
                        .foregroundStyle(Obs.paper)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(Obs.ink, in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .disabled(savingBedtime)
                .accessibilityIdentifier("sleep-window-apply")

                if n.isBedtimeManual || n.raw_start != nil {
                    Button {
                        savingBedtime = true
                        Task {
                            do {
                                guard let analysis else { throw BedtimeSaveError.unavailable }
                                try BedtimeOverrideStore.clear(forNightKey: nightKey, night: n)
                                bedtimeError = await analysis.refresh(DayAnalysisRequest(day: day, kind: .sleep))
                            } catch { bedtimeError = "Couldn’t reset the adjustment. \(error.localizedDescription)" }
                            savingBedtime = false
                            editingBedtime = bedtimeError != nil
                        }
                    } label: {
                        Text("reset\(n.raw_start.map { " (\($0)–\(n.raw_end ?? ""))" } ?? "")")
                            .font(Obs.mono(11))
                            .foregroundStyle(Obs.ink2)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Obs.trace.opacity(0.6), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .disabled(savingBedtime)
                    .accessibilityIdentifier("sleep-window-reset")
                }

                Button {
                    editingBedtime = false
                } label: {
                    Text("cancel").font(Obs.mono(11)).foregroundStyle(Obs.muted)
                }
                .buttonStyle(.plain)
                .disabled(savingBedtime)
            }
        }
        .padding(12)
        .background(Obs.paper.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Obs.trace.opacity(0.45), lineWidth: 0.6))
    }

    private var stageLegend: some View {
        HStack(spacing: 16) {
            ForEach([(1, "Deep"), (2, "Light"), (3, "REM"), (4, "Awake")], id: \.0) { code, name in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(Obs.stage(code)).frame(width: 9, height: 9)
                    Text(name).font(Obs.mono(11)).foregroundStyle(Obs.ink2)
                }
            }
        }
    }

    private func hasAnySeries(_ n: NightRow) -> Bool {
        if let st = n.series_t,
           [st.hr, st.hrv, st.spo2, st.temp, st.motion].contains(where: { $0.count > 1 }) {
            return true
        }
        guard let s = n.series else { return false }
        return [s.hr, s.hrv, s.spo2, s.temp, s.motion].contains { $0.count > 1 }
    }

    @ViewBuilder private func clinicalGrid(_ m: SleepMetrics) -> some View {
        let mins = { (x: Double?) in x.map { "\(Int($0.rounded())) min" } ?? "–" }
        let cells: [(String, String)] = [
            ("sleep onset", mins(m.solMin)),
            ("rem latency", mins(m.remLatencyMin)),
            ("awake · waso", mins(m.wasoMin)),
            ("awakenings", "\(m.awakenings)"),
            ("sleep cycles", "\(m.cycles)"),
            ("fragmentation", String(format: "%.0f /h", m.fragIndex)),
        ]
        let cols = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
        LazyVGrid(columns: cols, alignment: .leading, spacing: 18) {
            ForEach(cells, id: \.0) { Readout(value: $0.1, caption: $0.0) }
        }
    }

    @ViewBuilder private func autonomicGrid(_ a: StageAutonomic) -> some View {
        let hrv = { (x: Double?) in x.map { "\(Int($0)) ms" } ?? "–" }
        let hr = { (x: Double?) in x.map { "\(Int($0)) bpm" } ?? "–" }
        let cells: [(String, String)] = [
            ("hrv · deep", hrv(a.hrvDeep)), ("hrv · light", hrv(a.hrvLight)), ("hrv · rem", hrv(a.hrvRem)),
            ("hr · deep", hr(a.hrDeep)), ("hr · light", hr(a.hrLight)), ("hr · rem", hr(a.hrRem)),
        ]
        let cols = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
        LazyVGrid(columns: cols, alignment: .leading, spacing: 18) {
            ForEach(cells, id: \.0) { Readout(value: $0.1, caption: $0.0) }
        }
    }

    /// One row per finding: an icon in the stage colour, a plain label and a mono value.
    /// Same vocabulary as the summary strip at the top of the report.
    @ViewBuilder private func interpretation(_ n: NightRow, _ m: SleepMetrics?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(findings(n, m), id: \.label) { f in
                summaryRow(icon: f.icon, tint: f.tint, label: f.label, value: f.value, detail: f.detail)
            }
            if let d = s.sleepDebt, d.valid {
                summaryRow(icon: "bed.double", tint: Obs.debt(d.state), label: "Sleep debt",
                           value: debtDuration(d.debt_min),
                           detail: "vs \(debtDuration(d.need_h * 60)) nightly need"
                               + (d.recent_shortfall_min > 0 ? " · last day \(Int(d.recent_shortfall_min)) min short" : ""))
            }
        }
    }

    private func summaryRow(icon: String, tint: Color, label: String, value: String, detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium)).foregroundStyle(tint)
                .frame(width: 20, alignment: .center)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(Obs.prose(14)).foregroundStyle(Obs.ink2)
                if let detail {
                    Text(detail).font(Obs.mono(11)).foregroundStyle(Obs.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            Text(value).font(Obs.mono(15, .medium)).foregroundStyle(tint).monospacedDigit()
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) { Rectangle().fill(Obs.trace.opacity(0.5)).frame(height: 0.5) }
    }

    private struct Finding { let icon: String; let tint: Color; let label: String; let value: String; let detail: String? }

    private func findings(_ n: NightRow, _ m: SleepMetrics?) -> [Finding] {
        var out: [Finding] = []
        if let e = n.efficiency {
            let tint: Color = e >= 85 ? Obs.good : e < 75 ? Obs.bad : Obs.ink
            out.append(Finding(icon: "moon.zzz", tint: tint, label: "Asleep while in bed", value: "\(Int(e))%", detail: nil))
        }
        if let dp = n.deep_pct {
            out.append(Finding(icon: "waveform.path", tint: Obs.deep, label: "Deep sleep", value: "\(Int(dp))%", detail: nil))
        }
        if let rp = n.rem_pct {
            let detail = m?.remLatencyMin.map { "first REM \(Int($0.rounded())) min after onset" }
            out.append(Finding(icon: "eye", tint: Obs.rem, label: "REM sleep", value: "\(Int(rp))%", detail: detail))
        }
        if let m {
            let n = m.awakenings
            out.append(Finding(icon: "sun.max", tint: Obs.wake, label: "Awake after falling asleep",
                               value: "\(Int(m.wasoMin.rounded())) min",
                               detail: "\(n) awakening\(n == 1 ? "" : "s")"))
        }
        return out
    }
}

private enum BedtimeSaveError: LocalizedError {
    case unavailable
    var errorDescription: String? { "Wait for the app to finish loading and try again." }
}

struct ActivityReport: View {
    let s: Summary
    let day: String
    var body: some View {
        let st = s.activity_daily[day]
        let steps = compactSteps(st?.steps)

        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 18)], alignment: .leading, spacing: 18) {
            Readout(value:HealthDisplay.value(st?.active_kcal),caption:"active kcal",accent:Obs.link)
            Readout(value: steps.value, caption: steps.unit)
            Readout(value: HealthDisplay.value(st?.total_kcal), caption: "total kcal")
            if let d = st?.distance_m { Readout(value: HealthDisplay.value(HealthDisplay.miles(d), decimals: 1), caption: "distance · mi") }
        }

        ProgressView(value:min(1,max(0,(st?.active_kcal ?? 0)/HealthGoals.load().activeCalories))).tint(Obs.movement)
        Text("\(HealthDisplay.value(st?.active_kcal)) of \(HealthDisplay.value(HealthGoals.load().activeCalories)) active kcal").font(.subheadline).foregroundStyle(Obs.ink2)
        if s.workoutEnergy(on:day) > 0 {
            HStack(spacing:18) {
                Readout(value:HealthDisplay.value(s.workoutEnergy(on:day)),caption:"workout active kcal")
                Readout(value:HealthDisplay.value(s.otherEnergy(on:day)),caption:"other activity kcal")
            }
        }
        Rule("movement across the day")
        MetProfile(timeline:s.wakingActivityTimeline(for:day),workouts:s.workoutsOn(day))

        let amounts = s.activityAmounts(for: day)
        let cols = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
        LazyVGrid(columns: cols, alignment: .leading, spacing: 18) {
            Readout(value: amounts.map { "\($0.active_min) min" } ?? "—", caption: "active")
            Readout(value: amounts.map { "\($0.light_min) min" } ?? "—", caption: "lightly active")
            Readout(value: amounts.map { "\(HealthDisplay.value($0.peak_met, decimals: 1)) MET" } ?? "—", caption: "peak intensity")
        }

        let movement=s.movementTotal(for:day)
        HStack(spacing:20) {
            Readout(value:"\(movement.moving) min",caption:"total movement")
            Readout(value:s.activity_samples.isEmpty ? "—" : "\(movement.inactive) min",caption:"inactivity")
        }.padding(16).background(Obs.inset,in:RoundedRectangle(cornerRadius:18))
        Rule("Other movement").accessibilityIdentifier("other-movement-heading")
        let periods = s.movementPeriodsOutsideWorkouts(on: day)
        if periods.isEmpty {
            Text(amounts == nil ? "No activity readings saved for this day." : "No additional movement periods outside recorded workouts.").font(.subheadline).foregroundStyle(Obs.ink2)
        } else {
            ForEach(periods) { period in
                HStack(alignment: .top) {
                    Image(systemName: "figure.walk").foregroundStyle(Obs.link)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(period.label).font(.headline)
                        Text("\(period.start)–\(period.end) · \(period.duration_min) min · \(HealthDisplay.value(period.mean_met, decimals: 1)) MET")
                            .font(.subheadline).foregroundStyle(Obs.ink2)
                    }
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Obs.inset, in: RoundedRectangle(cornerRadius: 18))
            }
        }
        let ws = s.workoutsOn(day)
        Rule("Workouts").accessibilityIdentifier("workout-heading")
        if ws.isEmpty {
            Text("No workouts recorded for this day.").font(.subheadline).foregroundStyle(Obs.ink2)
        } else {
            VStack(spacing: 14) {
                ForEach(ws) { w in SessionRow(label:w.label,durationMin:w.durationMin,startHM:w.dayLabel == day ? w.startHM : "\(w.dayLabel) \(w.startHM)",activeKcal:w.activeKcal,contribution:w.contributionByDay?[day],imported:w.externalID != nil) }
            }
        }
    }
}

private func compactSteps(_ steps: Double?) -> (value: String, unit: String) {
    (HealthDisplay.value(steps), "steps")
}

// MET-above-rest across the human waking day, rather than a calendar-day 00–24
// window. The timeline can cross midnight and says when its bedtime is estimated.
private struct MetProfile: View {
    let timeline: WakingActivityTimeline
    var workouts:[WorkoutSession]=[]

    private var ticks: [Double] {
        var result = [timeline.startHour]
        var hour = ceil(timeline.startHour / 6) * 6
        while hour < timeline.endHour {
            if hour - timeline.startHour > 1 { result.append(hour) }
            hour += 6
        }
        if timeline.endHour - (result.last ?? timeline.startHour) > 1 { result.append(timeline.endHour) }
        return result
    }

    var body: some View {
        VStack(spacing: 7) {
            HStack {
                Text(timeline.startCaption)
                Spacer()
                Text(timeline.endCaption)
            }
            .font(Obs.mono(9, .medium))
            .foregroundStyle(Obs.ink2)

            Canvas { ctx, size in
                let span = max(1, timeline.endHour - timeline.startHour)
                let x = { (hour: Double) in
                    size.width * CGFloat((hour - timeline.startHour) / span)
                }
                for hour in ticks {
                    let x = x(hour)
                    ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: size.height)) },
                               with: .color(Obs.trace.opacity(0.2)), lineWidth: 0.5)
                }
                guard !timeline.points.isEmpty else { return }
                let peak = max(1, timeline.points.map(\.met).max() ?? 1)
                func pt(_ point: TimedActivityPoint) -> CGPoint {
                    CGPoint(x: x(point.hour),
                            y: 6 + (1 - CGFloat(min(1, point.met / peak))) * (size.height - 12))
                }
                for workout in workouts {
                    let parts=workout.startHM.split(separator:":").compactMap{Double($0)}
                    guard parts.count == 2 else { continue }
                    var start=parts[0]+parts[1]/60
                    if start < timeline.startHour-12 { start += 24 }
                    let end=start+Double(workout.durationMin)/60
                    let a=max(start,timeline.startHour),b=min(end,timeline.endHour)
                    if b > a { ctx.fill(Path(CGRect(x:x(a),y:0,width:x(b)-x(a),height:size.height)),with:.color(Obs.good.opacity(0.12))) }
                }
                var line=Path(),previous:TimedActivityPoint?
                for point in timeline.points {
                    let p=pt(point)
                    if let previous,point.hour-previous.hour <= 0.5 { line.addLine(to:p) } else { line.move(to:p) }
                    ctx.fill(Path(ellipseIn:CGRect(x:p.x-1.5,y:p.y-1.5,width:3,height:3)),with:.color(Obs.chart))
                    previous=point
                }
                ctx.stroke(line,with:.color(Obs.chart),lineWidth:1.8)

            }
            .frame(height: 120)
            GeometryReader { g in
                let span = max(1, timeline.endHour - timeline.startHour)
                ForEach(ticks, id: \.self) { hour in
                    let rawX = g.size.width * CGFloat((hour - timeline.startHour) / span)
                    Text(String(format: "%02d", Int(hour) % 24))
                        .font(Obs.mono(9)).foregroundStyle(Obs.ink2)
                        .frame(width: 24)
                        .position(x: min(max(12, rawX), g.size.width - 12), y: 6)
                }
            }.frame(height: 12)
        }
    }
}

struct PersonalRangeTrack:View {
    let value:Double;let lower:Double;let upper:Double
    var body:some View {
        GeometryReader { geo in
            let fraction=upper > lower ? min(1,max(0,(value-lower)/(upper-lower))) : 0.5
            ZStack(alignment:.leading) {
                Capsule().fill(Obs.ink2.opacity(0.3)).frame(height:7)
                Circle().fill(Obs.light).frame(width:14,height:14).offset(x:max(0,geo.size.width-14)*fraction)
            }.frame(height:16)
        }.frame(height:16).accessibilityHidden(true)
    }
}
struct SleepClockArc:View {
    let night:NightRow
    var compact=false
    var showGoal=true
    var body:some View {
        VStack(spacing:12) {
            ZStack(alignment:.bottom) {
                Canvas { ctx,size in
                    let radius=min((size.width-12)/2,size.height-8),c=CGPoint(x:size.width/2,y:size.height-5)
                    var arc=Path();arc.addArc(center:c,radius:radius,startAngle:.degrees(180),endAngle:.degrees(360),clockwise:false)
                    ctx.stroke(arc,with:.color(Obs.light),lineWidth:compact ? 2 : 3)
                    for x in [c.x-radius,c.x+radius] {
                        ctx.fill(Path(ellipseIn:CGRect(x:x-4,y:c.y-4,width:8,height:8)),with:.color(x > c.x ? Obs.movement : Obs.light))
                    }
                }.accessibilityHidden(true)
                if !compact {
                    VStack(spacing:5) {
                        Text(HealthDisplay.sleepDuration(night.asleepMinutes)).font(Obs.serif(34,.regular)).monospacedDigit()
                        Text(showGoal ? "asleep · goal \(HealthDisplay.sleepDuration(HealthGoals.load().sleepHours*60))" : "time asleep").font(.subheadline).foregroundStyle(Obs.ink2)
                    }.padding(.bottom,18)
                }
            }.frame(height:compact ? 44 : 185)
            if !compact {
                HStack { Text("In bed \(night.start ?? "—")");Spacer();Text("Out of bed \(night.end ?? "—")").foregroundStyle(Obs.link) }.font(.subheadline)
            }
        }
    }
}
struct StagesSignalsDetail:View {
    let s:Summary;let day:String
    var sessionID: String? = nil
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:24) {
                Text(HealthDisplay.dateLabel(day)).font(.subheadline).foregroundStyle(Obs.ink2)
                SleepReport(s:s,day:day,signalsOnly:true,sessionID:sessionID)
            }.padding(22)
        }.background(Obs.background).navigationTitle("Stages and signals").navigationBarTitleDisplayMode(.inline)
    }
}

struct NapSessions: View {
    let summary: Summary
    let day: String
    @Environment(\.dayAnalysis) private var analysis
    var body: some View {
        let current = analysis?.summary ?? summary
        let naps = current.naps(forDay: day)
        if !naps.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Rule("Naps")
                ForEach(naps) { nap in
                    NavigationLink {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 24) {
                                SleepReport(s: current, day: day, sessionID: nap.id)
                            }.padding(22)
                        }.background(Obs.background).navigationTitle("Nap")
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("\(nap.start ?? "—")–\(nap.end ?? "—")")
                                Text(nap.asleepMinutes == nil ? "Sleep analysis unavailable" : "Time asleep")
                                    .font(.caption).foregroundStyle(Obs.ink2)
                            }
                            Spacer()
                            Text(HealthDisplay.sleepDuration(nap.asleepMinutes)).monospacedDigit()
                            Image(systemName: "chevron.right").foregroundStyle(Obs.link)
                        }.foregroundStyle(Obs.ink).frame(minHeight: 50).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("nap-session")
                }
            }
        }
    }
}
