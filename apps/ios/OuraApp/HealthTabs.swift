import SwiftUI

/// All tabs share RootView's summary and ring session. Navigation never owns Bluetooth work.
struct HealthTabs: View {
    let summary: Summary
    @ObservedObject var ring: RingSync
    let isUpdating: Bool
    let updateText: String?
    let showRing: () -> Void
    let showProfile: () -> Void
    @State private var selection = 0

    var body: some View {
        TabView(selection: $selection) {
            NavigationStack {
                VStack(spacing:0) {
                    progressBanner
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        HealthToday(summary: summary, today: HealthDisplay.dayKey(context.date))
                    }
                }
                .navigationTitle("Today")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { controls }
            }
            .tabItem { Label("Today", systemImage: "sun.max.fill") }.tag(0)

            NavigationStack {
                VStack(spacing:0) { progressBanner;HealthVitals(summary:summary) }
                    .navigationTitle("")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { controls }
            }
            .tabItem { Label("Vitals", systemImage: "waveform.path.ecg") }.tag(1)

            NavigationStack {
                VStack(spacing:0) { progressBanner;HealthHistory(summary:summary) }
                    .navigationTitle("My Health")
                    .toolbar { controls }
            }
            .tabItem { Label("My Health", systemImage: "heart.text.square.fill") }.tag(2)
        }
        .tint(Obs.link)
        .toolbarBackground(Obs.background, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
    }

    @ViewBuilder private var progressBanner:some View {
        if ring.busy || isUpdating {
            HStack(spacing:10) {
                ProgressView().controlSize(.small)
                Text(ring.busy ? "Syncing your ring…" : (updateText ?? "Updating your readings…")).font(.subheadline)
                Spacer(minLength:0)
            }.padding(.horizontal,20).padding(.vertical,9).background(Obs.inset)
                .accessibilityElement(children:.combine)
        }
    }

    @ToolbarContentBuilder private var controls: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button(action: showRing) { RingBatteryBadge(percent: summary.device?.battery_pct).frame(width:44,height:44) }
                .accessibilityLabel("Ring battery and sync")
            Button(action: showRing) { Image(systemName:"gearshape").frame(width:44,height:44) }
                .accessibilityLabel("Settings and ring diagnostics")
            Button(action: showProfile) {
                Image(systemName: "person.crop.circle")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Profile and Apple Health settings")
        }
    }
}

private struct HealthToday: View {
    let summary: Summary
    let today: String
    private var headingDate:String {
        guard let date=HealthDisplay.date(today) else { return today }
        let f=DateFormatter();f.timeZone=TimeZone(secondsFromGMT:0);f.dateFormat="EEEE,\nd MMMM"
        return f.string(from:date)
    }

    var body: some View {
        HealthScroll {
            Text(headingDate)
                .font(Obs.serif(32,.semibold)).foregroundStyle(Obs.ink).padding(.top,8)
            HealthSyncStamp(device: summary.device)
            if let error = summary.error {
                HealthNotice(title: "Couldn’t update your readings", message: error, icon: "exclamationmark.circle")
            }
            if summary.days.contains(today) {
                HealthDayCards(summary: summary, day: today)
                NapSessions(summary: summary, day: today)

            } else {
                HealthNotice(title: "Your day is taking shape", message: "Sync your ring to see today’s readings. Saved history is still available in Vitals and My Health.", icon: "sun.max")
                if let latest = summary.days.first {
                    NavigationLink {
                        DayReportView(s: summary, day: latest, tab: .sleep, embedded: true)
                    } label: {
                        HealthLinkLabel(title: "Latest available day", detail: HealthDisplay.dateLabel(latest), icon: "calendar")
                    }.buttonStyle(.plain)
                }
            }
            if let radar = summary.symptomRadar, radar.available, radar.date == today {
                VStack(alignment: .leading, spacing: 12) {
                    IllnessCard(illness: radar)

                }.healthCard()
            }
            HealthVitalRows(summary:summary,day:today,today:true)
            if let debt = summary.sleepDebt {
                HealthDebtLink(debt: debt)
            }
            if !summary.modelErrors.isEmpty {
                HealthNotice(title: "Some analysis couldn’t update", message: "Saved readings are still available. Open Ring, Sync and Diagnostics for the error details. Some results may be from an earlier analysis.", icon: "exclamationmark.circle")
            }
        }
    }
}

private struct HealthRecovery: View {
    let summary: Summary
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Readiness").font(Obs.serif(24,.semibold)).foregroundStyle(Obs.ink)
                Spacer()
                Text("Nightly overview").font(.caption.weight(.medium)).foregroundStyle(Obs.good)
                    .padding(.horizontal, 10).padding(.vertical, 6).background(Obs.good.opacity(0.1), in: Capsule())
            }
            if let digest = summary.digest {
                Text(digest).font(.title3.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) { readings }
                VStack(alignment: .leading, spacing: 12) { readings }
            }
        }.healthCard()
    }
    @ViewBuilder private var readings: some View {
        reading("HRV", trend: summary.vitals.hrv, unit: "ms")
        reading("Resting HR", trend: summary.vitals.rhr, unit: "bpm")
    }
    private func reading(_ title: String, trend: Trend, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.caption).foregroundStyle(Obs.ink2)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(HealthDisplay.value(trend.latest)).font(Obs.serif(30,.regular)).monospacedDigit()
                Text(unit).font(.caption).foregroundStyle(Obs.ink2)
            }
            if let delta = trend.delta_pct, delta.isFinite {
                Text("\(delta >= 0 ? "+" : "")\(HealthDisplay.value(delta))% vs baseline")
                    .font(.caption.weight(.medium)).foregroundStyle(Obs.ink2)
            } else { Text("Building your baseline").font(.caption).foregroundStyle(Obs.ink2) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical,8)
    }
}

private enum VitalsSection:String,CaseIterable { case sleep="Sleep",activity="Activity",body="Body" }
private struct HealthVitals: View {
    let summary: Summary
    @State private var date=Date()
    @State private var section:VitalsSection = .sleep
    var body: some View {
        let day=HealthDisplay.dayKey(date)
        HealthScroll {
            HealthDayPicker(date:$date,savedDays:summary.days)
            Picker("Vitals section",selection:$section) {
                ForEach(VitalsSection.allCases,id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).padding(.bottom,8)
            switch section {
            case .sleep: VStack(alignment:.leading,spacing:22) { SleepReport(s:summary,day:day) }.healthCard()
            case .activity: VStack(alignment:.leading,spacing:22) { ActivityReport(s:summary,day:day) }.healthCard()
            case .body:
                if let radar=summary.symptomRadar,radar.date == day,radar.available { IllnessCard(illness:radar).healthCard() }
                HealthVitalRows(summary:summary,day:day)
                if summary.night(forDay:day) != nil {
                    NavigationLink { StagesSignalsDetail(s:summary,day:day) } label: {
                        HealthLinkLabel(title:"Through the night",detail:"Stages, heart rate and recorded signals",icon:"waveform.path.ecg")
                    }.buttonStyle(.plain)
                }
                if let rate=summary.night(forDay:day)?.breath_rate {
                    HealthReadout(title:"Respiratory rate",value:HealthDisplay.value(rate,decimals:1),unit:"breaths/min",detail:"",icon:"lungs.fill",color:Obs.good)
                }
            }
        }
    }
}

private struct HealthDayCards: View {
    let summary:Summary
    let day:String
    private var goals:HealthGoals { HealthGoals.load() }
    var body: some View {
        if let n=summary.night(forDay:day) {
            NavigationLink { DayReportView(s:summary,day:day,tab:.sleep,embedded:true) } label: {
                VStack(alignment:.leading,spacing:20) {
                    HStack(alignment:.center,spacing:18) {
                        SleepClockArc(night:n,compact:true).frame(width:68,height:48)
                        VStack(alignment:.leading,spacing:7) {
                            Text("\(HealthDisplay.sleepDuration(n.asleepMinutes)) asleep").font(Obs.serif(24,.semibold)).foregroundStyle(Obs.ink)
                            Text("\(n.sleepOnsetClock ?? "—") to \(n.wakeClock ?? "—")").font(.subheadline).foregroundStyle(Obs.ink2)
                            Text("Deep \(HealthDisplay.sleepDuration(n.stageMinutes(1))) · REM \(HealthDisplay.sleepDuration(n.stageMinutes(3)))").font(.caption).foregroundStyle(Obs.ink2)
                            Text("Sleep score \(HealthDisplay.value(n.sleep_score?.score)) / 100").font(.caption).foregroundStyle(Obs.link)
                        }
                        Spacer(minLength:0)
                        Image(systemName:"chevron.right").font(.caption).foregroundStyle(Obs.ink2)
                    }
                }.healthCard()
            }.buttonStyle(.plain)
            HealthRecovery(summary:summary)
        }
        if let activity=summary.activity_daily[day] {
            NavigationLink { DayReportView(s:summary,day:day,tab:.activity,embedded:true) } label: {
                VStack(alignment:.leading,spacing:18) {
                    Text("Today’s movement").font(Obs.serif(24,.semibold)).foregroundStyle(Obs.ink)
                    HStack(alignment:.firstTextBaseline) {
                        VStack(alignment:.leading,spacing:4) {
                            Text(HealthDisplay.value(activity.active_kcal)).font(Obs.serif(38,.regular)).monospacedDigit()
                            Text("active kcal").font(.subheadline).foregroundStyle(Obs.ink2)
                        }
                        Spacer()
                        VStack(alignment:.trailing,spacing:4) {
                            Text(HealthDisplay.value(activity.steps)).font(.title2).foregroundStyle(Obs.movement).monospacedDigit()
                            Text("steps").font(.caption).foregroundStyle(Obs.ink2)
                        }
                    }
                    if summary.workoutEnergy(on:day) > 0 {
                        Text("\(HealthDisplay.value(summary.workoutEnergy(on:day))) workout kcal · \(HealthDisplay.value(summary.otherEnergy(on:day))) other activity kcal").font(.caption).foregroundStyle(Obs.ink2)
                    }
                    Text("Steps goal \(HealthDisplay.value(goals.steps))").font(.caption).foregroundStyle(Obs.ink2)
                    ProgressView(value:min(1,max(0,(activity.active_kcal ?? 0)/goals.activeCalories))).tint(Obs.movement)
                    HStack {
                        Text("Goal \(HealthDisplay.value(goals.activeCalories)) kcal")
                        Spacer()
                        Text("\(summary.movementTotal(for:day).moving) min moving")
                    }.font(.caption).foregroundStyle(Obs.ink2)
                }.healthCard()
            }.buttonStyle(.plain)
        }
    }
    private func sleepDial(_ n:NightRow) -> some View {
        VStack(spacing:12) {
            ZStack {
                Circle().stroke(Obs.rule,lineWidth:9)
                Circle().trim(from:0,to:min(1,max(0,(n.sleep_score?.score ?? 0)/100)))
                    .stroke(AngularGradient(colors:[Obs.deep,Obs.link],center:.center),style:StrokeStyle(lineWidth:9,lineCap:.round)).rotationEffect(.degrees(-90))
                Text(HealthDisplay.value(n.sleep_score?.score)).font(.system(.largeTitle,design:.rounded).weight(.light)).monospacedDigit()
            }.frame(width:116,height:116).accessibilityLabel("Sleep score \(HealthDisplay.value(n.sleep_score?.score)) out of 100")
            VStack(spacing:4) {
                Text("Asleep \(n.sleepOnsetClock ?? "—")")
                Text("Awake \(n.wakeClock ?? "—")")
            }.font(.caption).foregroundStyle(Obs.ink2)
        }
    }
    private func sleepDetails(_ n:NightRow) -> some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Your night").font(.title3.weight(.semibold))
            sleepLine("Time asleep",minutes:n.asleepMinutes,target:goals.sleepHours*60)
            sleepLine("Deep",minutes:n.stageMinutes(1),target:120)
            sleepLine("REM",minutes:n.stageMinutes(3),target:120)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private func sleepLine(_ title:String,minutes:Double?,target:Double) -> some View {
        VStack(spacing:5) {
            HStack { Text(title).foregroundStyle(Obs.ink2);Spacer();Text(HealthDisplay.sleepDuration(minutes)).fontWeight(.medium).monospacedDigit() }.font(.subheadline)
            ProgressView(value:min(1,max(0,(minutes ?? 0)/target))).tint(Obs.link)
        }
    }
}

private struct RingBatteryBadge:View {
    let percent:Int?
    @AppStorage("ring.chargingProgress") private var charging=0
    @AppStorage("ring.batteryChecked") private var checked:Double=0
    @AppStorage("ring.liveBattery") private var liveBattery = -1
    private var fresh:Bool { Date().timeIntervalSince1970-checked < 300 }
    private var level:Int? { fresh && liveBattery >= 0 ? liveBattery : percent }
    var body:some View {
        ZStack {
            Circle().stroke(Obs.rule,style:StrokeStyle(lineWidth:2,dash:[2,3]))
            Circle().trim(from:0,to:Double(max(0,min(100,level ?? 0)))/100)
                .stroke((level ?? 0) > 50 ? Obs.good : ((level ?? 0) > 20 ? Obs.movement : Obs.alert),style:StrokeStyle(lineWidth:3,lineCap:.round)).rotationEffect(.degrees(-90))
            if fresh && charging > 0 && charging < 255 { Image(systemName:"bolt.fill").font(.caption) }
            else { Text(level.map { "\($0)%" } ?? "—").font(.system(size:9,weight:.semibold)).monospacedDigit() }
        }.frame(width:30,height:30).accessibilityLabel(fresh && charging > 0 && charging < 255 ? "Ring charging" : "Ring battery \(level.map { "\($0) percent" } ?? "unavailable")")
    }
}

private struct HealthVitalRows: View {
    let summary: Summary
    let day: String
    var today = false

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 12)], spacing: 12) {
            ForEach(today ? [VitalKind.hrv,.heartRate,.temp] : [VitalKind.hrv,.heartRate,.temp,.oxygen]) { kind in
                let value = kind.series(in: summary).first { $0.date == day }?.value
                NavigationLink {
                    HealthTrendDetail(summary: summary, kind: kind, observationDay: day)
                } label: {
                    HealthReadout(title: kind.healthTitle, value: HealthDisplay.value(value, decimals: kind.decimals), unit: kind.healthUnit,
                                  detail: value == nil ? "No reading this night" : "Nightly reading",
                                  icon: kind.healthIcon, color: kind.healthColor)
                        .frame(maxHeight: .infinity, alignment: .top)
                }.buttonStyle(.plain)
            }
            if today {
                HealthReadout(title:"Latest Heart Rate",value:HealthDisplay.value(summary.vitals.hr?.latest),unit:"bpm",detail:summary.vitals.hr?.hm ?? "",icon:"heart.fill",color:Obs.alert)
            }
        }
    }
}

private struct HealthHistory: View {
    let summary: Summary
    @State private var period: VitalPeriod = .d30
    @State private var showDebt = false

    var body: some View {
        HealthScroll {
            HealthHeading(title: "Your longer view", subtitle: "Patterns in the readings you already collect.")
            HealthPeriodPicker(period: $period)
            Text("\(summary.nights.count) saved sleep records. Each metric shows its own observation window; missing days stay visible as gaps.")
                .font(.footnote).foregroundStyle(.secondary)
            ForEach([VitalKind.hrv,.heartRate,.temp,.typicalHeartRate]) { kind in
                NavigationLink {
                    HealthTrendDetail(summary: summary, kind: kind, initialPeriod: period)
                } label: {
                    VStack(alignment: .leading, spacing: 12) {
                        let points = kind.series(in: summary)
                        HealthReadout(title: kind.healthTitle, value: HealthDisplay.value(points.last?.value, decimals: kind.decimals),
                                      unit: kind.healthUnit, detail: points.last.map { "Latest · \(HealthDisplay.dateLabel($0.date))" } ?? "No readings yet",
                                      icon: kind.healthIcon, color: kind.healthColor, card: false)
                        HealthHistoryPlot(summary: summary, kind: kind, period: period, compact: true)
                    }.healthCard()
                }.buttonStyle(.plain)
            }
            if let debt = summary.sleepDebt {
                HealthHeading(title: "Sleep balance", subtitle: "Your sleep balance over 14 days.")
                HealthDebtLink(debt: debt)
            }
            if let radar = summary.symptomRadar, radar.available {
                HealthHeading(title: "Personal baseline status", subtitle: "Result recorded \(HealthDisplay.dateLabel(radar.date)).")
                VStack(alignment: .leading, spacing: 12) {
                    IllnessCard(illness: radar)

                }.healthCard()
            }
            if summary.cardio?.vascular_age != nil || summary.fitness?.vo2max != nil {
                HealthHeading(title: "Cardiovascular health", subtitle: "Your cardiovascular metrics.")
                VStack(alignment: .leading, spacing: 16) {
                    if let cardio = summary.cardio {
                        HealthValueLine(title: "Vascular age", value: cardio.vascular_age, unit: "years", decimals: 1)
                        HealthValueLine(title: "Pulse-wave velocity", value: cardio.pwv_ms, unit: "m/s", decimals: 2)
                        Text("From the existing on-device model using ring PPG signals.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let fitness = summary.fitness {
                        HealthValueLine(title: "VO₂max", value: fitness.vo2max, unit: "ml/kg/min", decimals: 1)
                        Text("Based on your profile.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }.healthCard()
            }
            NavigationLink { HealthDays(summary: summary) } label: {
                HealthLinkLabel(title: "Browse all days", detail: "Review your saved reports", icon: "calendar")
            }.buttonStyle(.plain)
        }
    }
}

private struct HealthTrendDetail: View {
    let summary: Summary
    let kind: VitalKind
    var observationDay: String? = nil
    @State private var period: VitalPeriod

    init(summary: Summary, kind: VitalKind, observationDay: String? = nil, initialPeriod: VitalPeriod = .d30) {
        self.summary = summary; self.kind = kind; self.observationDay = observationDay
        _period = State(initialValue: initialPeriod)
    }

    var body: some View {
        HealthScroll {
            if let day = observationDay {
                let value = kind.series(in: summary).first { $0.date == day }?.value
                HealthReadout(title: kind.healthTitle, value: HealthDisplay.value(value, decimals: kind.decimals), unit: kind.healthUnit,
                              detail: HealthDisplay.dateLabel(day), icon: kind.healthIcon, color: kind.healthColor)
                if value == nil {
                    Text("No reading was saved for this date. The history below shows the dates that do have readings.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Text(kind.caption).font(.body).foregroundStyle(.secondary)
            if kind == .heartRate {
                HealthHeading(title: "Hourly heart rate", subtitle: "Latest stored hourly readings, separate from the selected night.")
                HourlyHeartRateSection().healthCard()
            }
            HealthHeading(title: "Nightly history", subtitle: "One reading per main sleep, grouped by wake-up date.")
            HealthPeriodPicker(period: $period)
            HealthHistoryPlot(summary: summary, kind: kind, period: period)
        }
        .navigationTitle(kind.healthTitle)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct HealthHistoryPlot: View {
    let summary: Summary
    let kind: VitalKind
    let period: VitalPeriod
    var compact = false

    private var all: [DatedVital] { kind.series(in: summary) }
    private var window: (start: String, end: String)? {
        guard let end = all.last?.date, let first = all.first?.date else { return nil }
        if let days = period.days { return HealthDisplay.window(ending: end, days: days) }
        return (first, end)
    }
    private var points: [DatedVital] {
        guard let window else { return [] }
        return all.filter { $0.date >= window.start && $0.date <= window.end }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let window, !points.isEmpty {
                Text("\(HealthDisplay.dateLabel(window.start)) – \(HealthDisplay.dateLabel(window.end))")
                    .font(.footnote).foregroundStyle(.secondary)
                VitalTrendChart(points: points, start: window.start, end: window.end,
                                baseline: kind.baseline(in: summary), accent: kind.healthColor,
                                decimals: kind.decimals, height: compact ? 88 : 200)
                Text("\(points.count) observed \(points.count == 1 ? "night" : "nights")\(points.count == 1 ? " · More readings will reveal a pattern." : "")")
                    .font(.footnote).foregroundStyle(.secondary)
                if !compact {
                    let average = points.map(\.value).reduce(0, +) / Double(points.count)
                    HealthValueLine(title: "Observed average", value: average, unit: kind.healthUnit, decimals: kind.decimals)
                    if let baseline = kind.baseline(in: summary) {
                        HealthValueLine(title: "Personal baseline", value: baseline, unit: kind.healthUnit, decimals: kind.decimals)
                    } else {
                        Text("No personal baseline is supplied for this metric.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    DisclosureGroup("All readings") {
                        ForEach(points.reversed()) { point in
                            HealthValueLine(title: HealthDisplay.dateLabel(point.date), value: point.value,
                                            unit: kind.healthUnit, decimals: kind.decimals)
                                .padding(.vertical, 6)
                        }
                    }
                }
            } else {
                Text("No readings yet").font(.subheadline)
                if !compact {
                    Text("Sync your ring after wearing it overnight. Existing readings will appear here when available.")
                        .font(.body).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct HealthPeriodPicker: View {
    @Binding var period: VitalPeriod
    var body: some View {
        Picker("History range", selection: $period) {
            ForEach(VitalPeriod.allCases, id: \.self) { item in
                Text(item.days.map { "\($0) days" } ?? "All history").tag(item)
            }
        }.pickerStyle(.menu)
            .frame(minHeight: 44, alignment: .leading)
            .accessibilityIdentifier("history-range")
    }
}

private struct HealthDays: View {
    let summary: Summary
    var body: some View {
        List {
            if summary.days.isEmpty {
                Text("No saved days yet. Sync your ring to get started.")
            }
            ForEach(summary.days, id: \.self) { day in
                NavigationLink {
                    DayReportView(s: summary, day: day, tab: .sleep, embedded: true)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(HealthDisplay.dateLabel(day)).font(.headline)
                        Text("Sleep and activity report").font(.subheadline).foregroundStyle(.secondary)
                    }.padding(.vertical, 6)
                }
            }
        }.navigationTitle("All Days")
    }
}

private struct HealthDebtLink: View {
    let debt: SleepDebtSummary
    @State private var showing = false
    var body: some View {
        Button { showing = true } label: {
            VStack(alignment:.leading,spacing:14) {
                HStack {
                    Text("Sleep debt").font(Obs.serif(26,.semibold));Spacer()
                    Text(debt.valid ? HealthDisplay.sleepDuration(debt.debt_min) : "Learning").font(Obs.serif(24,.regular))
                }
                HStack(spacing:5) {
                    ForEach(0..<14,id: \.self) { index in
                        let recorded=debt.days.indices.contains(index) && debt.days[index].total_sleep_min != nil
                        Circle().fill(recorded ? Obs.light : Color.clear)
                            .overlay(Circle().stroke(Obs.ink2.opacity(0.6),lineWidth:1)).frame(maxWidth:.infinity).aspectRatio(1,contentMode:.fit)
                    }
                }.accessibilityLabel("\(debt.valid_days) recorded sleep days in the fourteen-day window")
                HStack {
                    Text("\(debt.valid_days) of 14 days recorded").foregroundStyle(Obs.ink2)
                    Spacer();Text("Details").foregroundStyle(Obs.link).fontWeight(.semibold)
                }.font(.subheadline)
            }.healthCard()
        }.buttonStyle(.plain).accessibilityIdentifier("sleep-debt-details")
            .sheet(isPresented: $showing) { SleepDebtDetail(debt: debt) }
    }
}

private struct HealthScroll<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20).padding(.bottom, 20)
        }.background(Obs.background)
    }
}

private struct HealthHeading: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Obs.serif(26,.semibold)).accessibilityAddTraits(.isHeader)
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
        }.padding(.top, 4)
    }
}

private struct HealthReadout: View {
    let title: String
    let value: String
    let unit: String
    let detail: String
    let icon: String
    let color: Color
    var card = true
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if card { contents.healthCard() } else { contents }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(value == "—" ? "no reading" : "\(value) \(unit)"), \(detail)")
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text(title).foregroundStyle(Obs.ink2) } icon: { Image(systemName: icon).foregroundStyle(color) }.font(.subheadline)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) { number; units }
                VStack(alignment: .leading, spacing: 4) { number; units }
            }
            Text(detail).font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var number: some View { Text(value).font(typeSize.isAccessibilitySize ? .title2 : Obs.serif(30,.regular)).monospacedDigit() }
    private var units: some View { Text(unit).font(.subheadline).foregroundStyle(.secondary) }
}

private struct HealthValueLine: View {
    let title: String
    let value: Double?
    let unit: String
    var decimals = 0
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) { Text(title); Spacer(); number }
            VStack(alignment: .leading, spacing: 4) { Text(title); number }
        }.font(.body).accessibilityElement(children: .combine)
    }
    private var number: some View {
        Text("\(HealthDisplay.value(value, decimals: decimals))\(value == nil ? "" : " \(unit)")")
            .foregroundStyle(.secondary).monospacedDigit()
    }
}

private struct HealthLinkLabel: View {
    let title: String
    let detail: String
    let icon: String
    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: icon).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
        }.frame(minHeight: 44).healthCard()
            .accessibilityElement(children: .combine)
    }
}

private struct HealthNotice: View {
    let title: String
    let message: String
    let icon: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.headline)
            Text(message).font(.body).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).healthCard()
    }
}

private struct HealthSyncStamp: View {
    let device: Device?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(device?.synced.map { "Last synced \(HealthDisplay.dateLabel($0)) \(device?.synced_hm ?? "")" } ?? "No ring sync saved yet")
        }.font(.footnote).foregroundStyle(.secondary)
    }
}

private extension View {
    func healthCard() -> some View {
        padding(.vertical,18).frame(maxWidth:.infinity,alignment:.leading)
            .overlay(alignment:.bottom){Rectangle().fill(Obs.rule).frame(height:0.7)}
    }
}

private extension VitalKind {
    var healthTitle: String {
        switch self {
        case .hrv: return "Heart Rate Variability"
        case .heartRate: return "Resting Heart Rate"
        case .temp: return "Skin Temperature"
        case .oxygen: return "Blood Oxygen"
        case .typicalHeartRate: return "Typical Heart Rate"
        }
    }
    var healthUnit: String { unit }
    var healthIcon: String {
        switch self {
        case .hrv: return "waveform.path.ecg"
        case .heartRate, .typicalHeartRate: return "heart.fill"
        case .temp: return "thermometer.medium"
        case .oxygen: return "drop.fill"
        }
    }
    var healthColor: Color {
        switch self {
        case .hrv: return Obs.good
        case .heartRate, .typicalHeartRate: return Obs.alert
        case .temp: return Obs.link
        case .oxygen: return Obs.light
        }
    }
}
