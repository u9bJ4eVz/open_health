import Foundation

@main
struct HealthModelChecks {
    static func main() {
        var main = NightRow()
        main.ymd = "2026-10-23"; main.wake_ymd = "2026-10-24"; main.in_bed_h = 8
        var nap = NightRow()
        nap.ymd = "2026-10-24"; nap.wake_ymd = "2026-10-24"; nap.in_bed_h = 1; nap.hrv_ms = 70
        var summary = Summary(nights: [nap, main])
        guard summary.nightlySeries(\.hrv_ms).isEmpty else {
            print("FAIL: a nap must not substitute for missing main-sleep HRV")
            exit(1)
        }
        main.hrv_ms = .nan
        summary = Summary(nights: [main, nap])
        guard summary.nightlySeries(\.hrv_ms).isEmpty else {
            print("FAIL: a nap must not substitute for nonfinite main-sleep HRV")
            exit(1)
        }
        main.hrv_ms = 50
        summary = Summary(nights: [nap, main])
        precondition(summary.nightlySeries(\.hrv_ms).map(\.value) == [50])
        precondition(summary.night(forDay: "2026-10-24")?.hrv_ms == 50)
        precondition(summary.night(forDay: "2026-10-25") == nil)
        print("Health model checks passed (main sleep, missing/nonfinite metrics, nap ordering and wake dates)")
    }
}
