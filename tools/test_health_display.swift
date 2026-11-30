import Foundation

@main
struct HealthDisplayChecks {
    static func main() {
        precondition(HealthDisplay.value(nil) == "—", "Missing values must not become zero")
        precondition(HealthDisplay.value(0) == "0", "Measured zero must remain zero")
        precondition(HealthDisplay.value(.nan) == "—")
        precondition(HealthDisplay.value(.infinity) == "—")
        precondition(HealthDisplay.value(36.25, decimals: 1).contains("36"))
        let leapWindow = HealthDisplay.window(ending: "2024-03-01", days: 3)
        precondition(leapWindow?.start == "2024-02-28", "Windows are inclusive and handle leap days")
        precondition(leapWindow?.end == "2024-03-01")
        precondition(HealthDisplay.window(ending: "2024-02-30", days: 7) == nil)
        precondition(HealthDisplay.window(ending: "2024-03-01", days: 0) == nil)
        precondition(HealthDisplay.segments(dates: []) == [])
        precondition(HealthDisplay.segments(dates: ["2026-10-20"]) == [[0]])
        precondition(HealthDisplay.segments(dates: ["2026-10-20", "2026-10-21", "2026-10-24"]) == [[0, 1], [2]], "Do not draw through missing nights")
        precondition(HealthDisplay.segments(dates: ["2026-10-20", "bad", "2026-10-21"]) == [[0], [2]])
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: -4 * 3600)!
        let midnightUTC = Date(timeIntervalSince1970: 1792886400) // 2026-10-25 00:00 UTC
        precondition(HealthDisplay.dayKey(midnightUTC, calendar: cal) == "2026-10-24", "Today follows the phone calendar")
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = cal.timeZone
        guard HealthDisplay.dayKey(midnightUTC, calendar: buddhist) == "2026-10-24" else {
            print("FAIL: phone calendar preference must not change Gregorian ring date keys")
            exit(1)
        }
        print("Health display checks passed (missing values, finite numbers, date windows, sparse history, local calendar)")
    }
}
