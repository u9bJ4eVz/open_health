import Foundation

/// Presentation only: no scoring, baselines or health-data persistence.
enum HealthDisplay {
    static func value(_ value: Double?, decimals: Int = 0) -> String {
        guard let value, value.isFinite else { return "—" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = max(0, min(decimals, 3))
        formatter.maximumFractionDigits = formatter.minimumFractionDigits
        return formatter.string(from: NSNumber(value: value)) ?? "—"
    }

    static func fahrenheit(_ celsius: Double?) -> Double? {
        guard let celsius, celsius.isFinite else { return nil }
        return celsius * 1.8 + 32
    }
    static func fahrenheitDelta(_ celsius: Double?) -> Double? {
        guard let celsius, celsius.isFinite else { return nil }
        return celsius * 1.8
    }
    static func miles(_ metres: Double?) -> Double? {
        guard let metres, metres.isFinite else { return nil }
        return metres / 1609.344
    }
    static func sleepDuration(_ minutes: Double?) -> String {
        guard let minutes, minutes.isFinite, minutes >= 0, minutes < 100_000 else { return "—" }
        let total = Int(minutes.rounded())
        return "\(total / 60) h \(total % 60) min"
    }

    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let c = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private static func formatter() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd"
        f.isLenient = false
        return f
    }

    static func date(_ key: String) -> Date? {
        let f = formatter()
        guard let date = f.date(from: key), f.string(from: date) == key else { return nil }
        return date
    }

    static func window(ending end: String, days: Int) -> (start: String, end: String)? {
        guard days > 0, let date = date(end) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let start = calendar.date(byAdding: .day, value: -(days - 1), to: date) else { return nil }
        return (formatter().string(from: start), end)
    }

    /// Index groups for consecutive observed dates; invalid or missing days break a line.
    static func segments(dates: [String]) -> [[Int]] {
        var groups: [[Int]] = []
        var previous: Date?
        for (index, key) in dates.enumerated() {
            guard let current = date(key) else { previous = nil; continue }
            if let previous, current.timeIntervalSince(previous) == 86_400, !groups.isEmpty {
                groups[groups.count - 1].append(index)
            } else {
                groups.append([index])
            }
            previous = current
        }
        return groups
    }

    static func dateLabel(_ day: String) -> String {
        guard let date = date(day) else { return day }
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f.string(from: date)
    }
}

/// UI units only. Persist metres/kilograms to keep analysis and Apple Health unchanged.
struct USProfileMeasurements {
    var feet: Double
    var inches: Double
    var pounds: Double
    init(heightM: Double, weightKg: Double) {
        let totalInches = heightM / 0.0254
        feet = floor(totalInches / 12)
        inches = totalInches - feet * 12
        pounds = weightKg / 0.45359237
    }
    var heightM: Double { (feet * 12 + inches) * 0.0254 }
    var weightKg: Double { pounds * 0.45359237 }
    var isValid: Bool {
        feet.isFinite && inches.isFinite && pounds.isFinite && feet >= 0 && feet <= 8
            && inches >= 0 && inches < 12 && heightM >= 0.5 && heightM <= 2.75
            && weightKg >= 10 && weightKg <= 500
    }
}

/// One source of finite, dated plot observations; nil remains a gap, never zero.
struct DebtChartData {
    struct Point:Identifiable { let date:String;let value:Double;let index:Int;var id:String{date} }
    let points:[Point]
    let upper:Double
    init(debt:SleepDebtSummary,totalSleep:Bool) {
        points=debt.days.enumerated().compactMap { index,day in
            guard let value=totalSleep ? day.total_sleep_min : day.cumulative_debt_min,value.isFinite,value >= 0 else { return nil }
            return Point(date:day.date,value:value,index:index)
        }
        let highest=max(points.map(\.value).max() ?? 0,totalSleep ? (debt.days.map(\.sleep_need_min).filter(\.isFinite).max() ?? 0) : 0)
        upper=max(60,ceil(highest/60)*60+60)
    }
}
