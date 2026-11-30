import Foundation

struct ExternalWorkout: Codable {
    let id: String; let start: Date; let end: Date; let label: String; let source: String; let kcal: Double?
}
struct ExternalReading: Codable { let date: Date; let value: Double }

/// Display overlay persisted separately. Ring-only Summary remains the export input.
struct HealthOverlay: Codable {
    let energy: [String: Double]
    let workouts: [ExternalWorkout]
    let oxygen: [ExternalReading]
    let breathing: [ExternalReading]
    var energySamples: [ExternalEnergy]? = nil

    func applying(to original: Summary) -> Summary {
        var s = original
        let dayKey: (Date) -> String = { HealthDisplay.dayKey($0, calendar: original.calendar(at: $0)) }
        var seen = Set<String>()
        let candidates = workouts.filter { seen.insert($0.id).inserted && $0.end > $0.start }
            .sorted { lhs,rhs in
                let lp=lhs.source.localizedCaseInsensitiveContains("peloton"),rp=rhs.source.localizedCaseInsensitiveContains("peloton")
                if lp != rp { return lp }
                return lhs.start == rhs.start ? lhs.id < rhs.id : lhs.start < rhs.start
            }
        var unique:[ExternalWorkout]=[]
        for candidate in candidates {
            let overlaps=unique.filter { $0.label == candidate.label }.compactMap { w -> (Date,Date)? in
                let a=max(w.start,candidate.start),b=min(w.end,candidate.end)
                return b > a ? (a,b) : nil
            }.sorted { $0.0 < $1.0 }
            var covered:TimeInterval=0; var coveredEnd=candidate.start
            for (a,b) in overlaps { covered += max(0,b.timeIntervalSince(max(a,coveredEnd))); coveredEnd=max(coveredEnd,b) }
            if covered / candidate.end.timeIntervalSince(candidate.start) < 0.8 { unique.append(candidate) }
        }
        let stamp = DateFormatter(); stamp.calendar = Calendar(identifier: .gregorian)
        stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.dateFormat = "yyyy-MM-dd HH:mm"
        let hm = DateFormatter(); hm.dateFormat = "HH:mm"
        s.workouts.removeAll { old in
            if old.externalID != nil { return true }
            guard let start=stamp.date(from:old.start),
                  let sameDayEnd=stamp.date(from:"\(old.dayLabel) \(old.end)") else { return false }
            let end=sameDayEnd > start ? sameDayEnd : sameDayEnd.addingTimeInterval(86400)
            let ranges=unique.compactMap { w -> (Date,Date)? in
                let a=max(start,w.start),b=min(end,w.end);return b > a ? (a,b) : nil
            }.sorted { $0.0 < $1.0 }
            var covered:TimeInterval=0;var coveredEnd=start
            for (a,b) in ranges { covered += max(0,b.timeIntervalSince(max(a,coveredEnd)));coveredEnd=max(coveredEnd,b) }
            return covered / end.timeIntervalSince(start) >= 0.8
        }
        for w in unique {
            // Imported records retain their source. They are never presented as ring classification.
            stamp.timeZone = original.calendar(at: w.start).timeZone
            hm.timeZone = original.calendar(at: w.end).timeZone
            s.workouts.append(WorkoutSession(start: stamp.string(from:w.start), end:hm.string(from:w.end),
                durationMin:Int(w.end.timeIntervalSince(w.start)/60), label:"\(w.label) · \(w.source)", isWorkout:1, externalID:w.id,startUnix:w.start.timeIntervalSince1970,endUnix:w.end.timeIntervalSince1970,activeKcal:w.kcal.flatMap{$0.isFinite && $0 >= 0 ? $0 : nil}))
        }
        var supplied = energy.filter { $0.value.isFinite && $0.value >= 0 }
        // Minute-level fusion keeps ordinary ring activity outside workouts and takes
        // one energy value where sources overlap. Never add daily Health totals to ring totals.
        var ringEnergy: [Int64: Double] = [:], imported: [Int64: Double] = [:]
        for sample in original.activity_samples where sample.kcal.isFinite && sample.kcal >= 0 {
            ringEnergy[sample.unix / 60] = sample.kcal
        }
        var bySource:[String:[Int64:Double]]=[:]
        for sample in energySamples ?? [] where sample.kcal.isFinite && sample.kcal >= 0 {
            var allocated:[Int64:Double]=[:]
            distribute(start:sample.start,end:sample.end,kcal:sample.kcal,into:&allocated)
            for (m,kcal) in allocated { bySource[sample.source ?? "Health",default:[:]][m,default:0] += kcal }
        }
        for samples in bySource.values {
            for (m,kcal) in samples { imported[m]=max(imported[m] ?? 0,kcal) }
        }
        for w in unique {
            if let kcal=w.kcal, kcal.isFinite && kcal >= 0 {
                distribute(start:w.start,end:w.end,kcal:kcal,into:&imported)
            }
        }
        var fused=ringEnergy
        for (minute,kcal) in imported { fused[minute]=max(fused[minute] ?? 0,kcal) }
        // Attribute each overlapping minute to one workout, while preserving the
        // source-reported burn separately. The residual is ordinary activity.
        var workoutOwners:[Int64:(id:String,kcal:Double)]=[:]
        var contributions:[String:[String:Double]]=[:]
        for w in unique {
            guard let kcal=w.kcal,kcal.isFinite,kcal >= 0 else { continue }
            var allocated:[Int64:Double]=[:]
            distribute(start:w.start,end:w.end,kcal:kcal,into:&allocated)
            for (m,value) in allocated {
                let day=dayKey(Date(timeIntervalSince1970:Double(m*60)))
                contributions[w.id,default:[:]][day]=0
                if value > (workoutOwners[m]?.kcal ?? -1) { workoutOwners[m]=(w.id,value) }
            }
        }
        for (m,owner) in workoutOwners {
            let day=dayKey(Date(timeIntervalSince1970:Double(m*60)))
            contributions[owner.id,default:[:]][day,default:0] += min(fused[m] ?? 0,owner.kcal)
        }
        for i in s.workouts.indices {
            if let id=s.workouts[i].externalID { s.workouts[i].contributionByDay=contributions[id] }
        }
        var fusedDays:[String:Double]=[:]
        for (minute,kcal) in fused { fusedDays[dayKey(Date(timeIntervalSince1970:Double(minute*60))),default:0] += kcal }
        let timedDays=Set(bySource.values.flatMap { $0.keys }.map { dayKey(Date(timeIntervalSince1970:Double($0*60))) })
        for (day,kcal) in fusedDays {
            // Timestamped readings can be reconciled; cumulative daily sums cannot.
            // Use aggregates only when there are no timed external readings for a day.
            supplied[day]=timedDays.contains(day) ? kcal : max(supplied[day] ?? 0,kcal)
        }
        for (day,kcal) in supplied {
            let old=original.activity_daily[day]
            let resting=old.flatMap { row -> Double? in
                guard let total=row.total_kcal,let active=row.active_kcal else { return nil }
                return max(0,total-active)
            }
            s.activity_daily[day]=DailyStat(active_kcal:kcal,total_kcal:resting.map{$0+kcal},steps:old?.steps,distance_m:old?.distance_m)
            s.energy_sources[day]="Ring and Apple Health"
        }
        let weight=max(1,original.profile?.weight_kg ?? 75)
        var bins:[String:[Int:(sum:Double,count:Int)]]=[:]
        let ringSamples=Dictionary(original.activity_samples.map{($0.unix/60,$0)},uniquingKeysWith: { _,new in new })
        s.activity_samples=fused.keys.sorted().map { m in
            ActivitySample(unix:m*60,met:max(ringSamples[m]?.met ?? 1,(fused[m] ?? 0)*60/weight+1),kcal:fused[m] ?? 0,ringObserved:ringSamples[m]?.ringObserved ?? (ringSamples[m] != nil))
        }
        for (minute,kcal) in fused {
            let date=Date(timeIntervalSince1970:Double(minute*60)),day=HealthDisplay.dayKey(date)
            let c=original.calendar(at: date).dateComponents([.hour,.minute],from:date),bucket=((c.hour ?? 0)*60+(c.minute ?? 0))/15
            let old=bins[day]?[bucket] ?? (0,0)
            bins[day,default:[:]][bucket]=(old.sum+kcal*60/weight,old.count+1)
        }
        for (day,values) in bins {
            var profile=s.activity_profile[day] ?? Array(repeating:0,count:96)
            for (bucket,value) in values where profile.indices.contains(bucket) { profile[bucket]=value.sum/Double(value.count) }
            s.activity_profile[day]=profile
        }
        var peak:[String:Double]=[:]
        for sample in s.activity_samples {
            let day=dayKey(Date(timeIntervalSince1970:Double(sample.unix)))
            peak[day]=max(peak[day] ?? 1,sample.met)
        }
        for day in s.activity_daily.keys {
            let movement=s.movementTotal(for:day)
            s.activity_minutes[day]=ActivityMinutes(active_min:movement.active,light_min:movement.moving-movement.active,peak_met:peak[day] ?? 1)
        }
        for i in s.nights.indices {
            guard let start=s.nights[i].start_unix,let end=s.nights[i].end_unix else { continue }
            func average(_ readings:[ExternalReading]) -> Double? {
                let values=readings.filter { $0.date.timeIntervalSince1970 >= Double(start) && $0.date.timeIntervalSince1970 <= Double(end) && $0.value.isFinite }.map(\.value)
                return values.isEmpty ? nil : values.reduce(0,+)/Double(values.count)
            }
            if s.nights[i].spo2_mean == nil, let value=average(oxygen) { s.nights[i].spo2_mean=value; s.nights[i].oxygen_source="Apple Health" }
            if s.nights[i].breath_rate == nil { s.nights[i].breath_rate=average(breathing) }
        }
        return s
    }
}

struct ExternalEnergy: Codable { let start: Date; let end: Date; let kcal: Double; var source:String? = nil }

private func distribute(start:Date,end:Date,kcal:Double,into values:inout [Int64:Double]) {
    let a=start.timeIntervalSince1970,b=end.timeIntervalSince1970
    guard b > a, b-a < 172800 else { return }
    for m in Int64(floor(a/60))..<Int64(ceil(b/60)) {
        let fraction=max(0,min(b,Double(m+1)*60)-max(a,Double(m)*60))/(b-a)
        values[m]=max(values[m] ?? 0,kcal*fraction)
    }
}
extension HealthOverlay {
    static var cacheURL: URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("health-import.json")
    }
    static func load(from url:URL = cacheURL) -> HealthOverlay? {
        guard let data=try? Data(contentsOf:url) else { return nil }
        return try? JSONDecoder().decode(Self.self,from:data)
    }
    func save(to url:URL = cacheURL) throws {
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(self).write(to:url,options:.atomic)
    }
    func retainingMissing(from old:HealthOverlay?) -> HealthOverlay {
        guard let old else { return self }
        // HealthKit intentionally returns [] for denied reads and can be temporarily
        // unavailable while locked. Disconnect explicitly removes the saved overlay.
        return HealthOverlay(energy:energy.isEmpty ? old.energy : energy,
            workouts:workouts.isEmpty ? old.workouts : workouts,
            oxygen:oxygen.isEmpty ? old.oxygen : oxygen,breathing:breathing.isEmpty ? old.breathing : breathing,
            energySamples:energySamples?.isEmpty == false ? energySamples : old.energySamples)
    }
    static func cachedDisplay(_ summary:Summary?) -> Summary? {
        guard let summary else { return nil }
        guard UserDefaults.standard.bool(forKey:"health.import.enabled"),let overlay=load() else { return summary }
        return overlay.applying(to:summary)
    }
}
extension Summary {
    func movementPeriodsOutsideWorkouts(on day: String) -> [MovementPeriod] {
        let periods = movement_periods.filter { $0.day == day }
        let covered = workoutMinuteRanges(forDay: day)
        guard !covered.isEmpty else { return periods }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar(forDay: day).timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        guard let first = formatter.date(from: day + " 00:00"),
              let last = calendar(forDay: day).date(byAdding: .day, value: 2, to: first) else { return [] }
        let lower = Int64(first.timeIntervalSince1970), upper = Int64(last.timeIntervalSince1970)
        let clock = DateFormatter(); clock.locale = formatter.locale
        clock.timeZone = formatter.timeZone; clock.dateFormat = "HH:mm"
        let readings = Dictionary(activity_samples.filter { $0.unix >= lower && $0.unix < upper && $0.met.isFinite && $0.ringObserved != false }
            .map { ($0.unix / 60, $0.met) }, uniquingKeysWith: { _, latest in latest })
        var result: [MovementPeriod] = []
        for period in periods {
            guard let start = formatter.date(from: day + " " + period.start), period.duration_min > 0 else { continue }
            var cursor = Int64(start.timeIntervalSince1970 / 60)
            let end = cursor + Int64(period.duration_min)
            var fragments: [Range<Int64>] = []
            for workout in covered {
                if workout.upperBound <= cursor { continue }
                if workout.lowerBound >= end { break }
                if workout.lowerBound > cursor { fragments.append(cursor..<min(workout.lowerBound, end)) }
                cursor = max(cursor, workout.upperBound)
                if cursor >= end { break }
            }
            if cursor < end { fragments.append(cursor..<end) }
            for fragment in fragments {
                // Keep a short remainder: the original bout already satisfied the
                // detector's minimum length before the workout portion was removed.
                var row = period
                row.start = clock.string(from: Date(timeIntervalSince1970: Double(fragment.lowerBound * 60)))
                row.end = clock.string(from: Date(timeIntervalSince1970: Double(fragment.upperBound * 60)))
                row.duration_min = Int(fragment.count)
                let measured = fragment.compactMap { readings[$0] }
                if !measured.isEmpty { row.mean_met = measured.reduce(0, +) / Double(measured.count) }
                result.append(row)
            }
        }
        return result
    }

    private func workoutMinuteRanges(forDay day: String) -> [Range<Int64>] {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar(forDay: day).timeZone; formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let ranges = workoutsOn(day).compactMap { w -> Range<Int64>? in
            let start = w.startUnix.flatMap { $0.isFinite ? Date(timeIntervalSince1970: $0) : nil }
                ?? formatter.date(from: w.start)
            guard let start, w.durationMin > 0 else { return nil }
            // Use the displayed whole-minute workout duration for both the list
            // subtraction and totals; absolute timestamps preserve travel dates.
            let a = Int64(start.timeIntervalSince1970 / 60)
            return a..<(a + Int64(w.durationMin))
        }.sorted { $0.lowerBound < $1.lowerBound }
        var merged: [Range<Int64>] = []
        for range in ranges {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else { merged.append(range) }
        }
        return merged
    }

    func movementTotal(for day:String) -> MovementTotal {
        var moving=Set<Int64>(),inactive=Set<Int64>(),active=Set<Int64>()
        let sleepRanges=nights.compactMap { n -> (Int64,Int64)? in
            guard let a=n.start_unix,let b=n.end_unix else { return nil };return (a/60,b/60)
        }
        let formatter=DateFormatter();formatter.locale=Locale(identifier:"en_US_POSIX");formatter.dateFormat="yyyy-MM-dd HH:mm"
        let cal = calendar(forDay: day); formatter.timeZone = cal.timeZone
        guard let startOfDay=formatter.date(from:day+" 00:00"),let endOfDay=cal.date(byAdding:.day,value:1,to:startOfDay) else { return MovementTotal(moving:0,inactive:0,active:0) }
        let lower=Int64(startOfDay.timeIntervalSince1970),upper=Int64(endOfDay.timeIntervalSince1970)
        for sample in activity_samples where sample.unix >= lower && sample.unix < upper {
            let m=sample.unix/60
            guard !sleepRanges.contains(where:{$0.0 <= m && m < $0.1}) else { continue }
            if sample.met >= 1.5 { moving.insert(m);if sample.met >= 3 { active.insert(m) } } else if sample.ringObserved != false { inactive.insert(m) }
        }
        for range in workoutMinuteRanges(forDay: day) {
            let a = max(range.lowerBound, lower / 60), b = min(range.upperBound, upper / 60)
            guard b > a else { continue }
            for m in a..<b { moving.insert(m);active.insert(m);inactive.remove(m) }
        }
        return MovementTotal(moving:moving.count,inactive:inactive.count,active:active.count)
    }
}
struct HealthGoals: Codable {
    var sleepHours:Double=8; var steps:Double=10000; var activeCalories:Double=500
    var isValid:Bool { sleepHours.isFinite && (1...16).contains(sleepHours) && steps.isFinite && (100...100000).contains(steps) && activeCalories.isFinite && (10...10000).contains(activeCalories) }
    static func load(defaults:UserDefaults = .standard) -> Self {
        guard let data=defaults.data(forKey:"health.goals"),let value=try? JSONDecoder().decode(Self.self,from:data),value.isValid else { return Self() };return value
    }
    func save(defaults:UserDefaults = .standard) { guard isValid,let data=try? JSONEncoder().encode(self) else { return };defaults.set(data,forKey:"health.goals") }
}

extension NightRow {
    func stageMinutes(_ stage:Int) -> Double? {
        guard stagingComplete,!analysisStages.isEmpty else { return nil }
        return Double(analysisStages.filter{$0 == stage}.count) / Double(analysisStages.count) * durationS / 60
    }
    var wakeClock:String? {
        guard stagingComplete, let start = start_unix,
              let last = analysisStages.lastIndex(where: { (1...3).contains($0) }), !analysisStages.isEmpty else { return nil }
        return sleepClock(at: Double(start) + Double(last + 1) / Double(analysisStages.count) * durationS)
    }
    private func sleepClock(at unix: Double) -> String {
        let f = DateFormatter(); f.dateFormat = "h:mm a"
        if let timezone_id { f.timeZone = TimeZone(identifier: timezone_id) }
        return f.string(from: Date(timeIntervalSince1970: unix))
    }
    var sleepOnsetClock:String? {
        guard stagingComplete,let start=start_unix,let index=analysisStages.firstIndex(where:{(1...3).contains($0)}),!analysisStages.isEmpty else { return nil }
        return sleepClock(at: Double(start)+Double(index)/Double(analysisStages.count)*durationS)
    }
}

extension Summary {
    func workoutEnergy(on day:String) -> Double {
        workouts.reduce(0) { $0 + max(0,$1.contributionByDay?[day] ?? 0) }
    }
    func otherEnergy(on day:String) -> Double? {
        activity_daily[day]?.active_kcal.map { max(0,$0-workoutEnergy(on:day)) }
    }
}
