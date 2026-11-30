import Foundation

/// Small device-local acceptance record. No raw streams, ring key or account credentials.
enum MetricAudit {
    static func save(_ s:Summary, importStatus:String) {
        let counts:[String:Int] = [
            "sleepStages":s.nights.filter(\.hasHypnogram).count,
            "timeAsleep":s.nights.filter{$0.asleepMinutes != nil}.count,
            "efficiency":s.nights.filter{$0.efficiency != nil}.count,
            "sleepScore":s.nights.filter{$0.sleep_score != nil}.count,
            "hrv":s.nights.filter{$0.hrv_ms != nil}.count,
            "restingHeartRate":s.nights.filter{$0.rhr != nil}.count,
            "temperature":s.nights.filter{$0.skin_temp != nil}.count,
            "oxygen":s.nights.filter{$0.spo2_mean != nil}.count,
            "breathing":s.nights.filter{$0.breath_rate != nil}.count,
            "activeEnergyDays":s.activity_daily.values.filter{$0.active_kcal != nil}.count,
            "workouts":s.workouts.count,"importedWorkouts":s.workouts.filter{$0.externalID != nil}.count,
            "completeSleepDebtDays":s.sleepDebt?.valid_days ?? 0,
            "vascularAge":s.cardio?.vascular_age == nil ? 0:1,
            "vo2Estimate":s.fitness?.vo2max == nil ? 0:1,
            "symptomRadar":s.symptomRadar?.available == true ? 1:0
        ]
        let workouts=s.workouts.filter{$0.externalID != nil}.map { ["start":$0.start,"end":$0.end,"label":$0.label] }
        let report:[String:Any] = ["generatedAt":ISO8601DateFormatter().string(from:Date()),
            "build":Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "?",
            "counts":counts,"importStatus":importStatus,"importedWorkouts":workouts,
            "sleepDebt": ["valid":s.sleepDebt?.valid ?? false,"debtMinutes":s.sleepDebt?.debt_min ?? 0,"baselineHours":s.sleepDebt?.need_h ?? 0,"personalAverageHours":s.sleepDebt?.personal_average_h as Any? ?? NSNull(),"baselineDays":s.sleepDebt?.baseline_days ?? 0,"historyCount":s.sleepDebt?.days.count ?? 0,"debtPoints":s.sleepDebt?.days.filter{$0.cumulative_debt_min != nil}.count ?? 0],
            "workoutCalorieRows":s.workouts.filter{$0.externalID != nil && $0.activeKcal != nil}.count,
            "workoutEnergy":Dictionary(uniqueKeysWithValues:s.activity_daily.keys.map{($0,s.workoutEnergy(on:$0))}),
            "otherActivityEnergy":Dictionary(uniqueKeysWithValues:s.activity_daily.keys.map{($0,s.otherEnergy(on:$0) as Any? ?? NSNull())}),
            "activeCalories":s.activity_daily.mapValues { entry -> Any in if let value=entry.active_kcal { return value }; return NSNull() },"energySources":s.energy_sources]
        guard let dir=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first,
              let data=try? JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]) else { return }
        try? data.write(to:dir.appendingPathComponent("metric-audit.json"),options:.atomic)
    }
}
