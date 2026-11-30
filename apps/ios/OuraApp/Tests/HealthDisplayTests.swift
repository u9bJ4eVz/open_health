import XCTest
@testable import OuraApp

final class HealthDisplayTests: XCTestCase {
    func testUSUnitsPreserveSourceMeasurements() {
        XCTAssertEqual(HealthDisplay.fahrenheit(0), 32)
        XCTAssertEqual(HealthDisplay.fahrenheitDelta(1), 1.8)
        XCTAssertNil(HealthDisplay.fahrenheit(nil))
        let p = USProfileMeasurements(heightM: 1.778, weightKg: 81.6466266)
        XCTAssertEqual(p.heightM, 1.778, accuracy: 0.000001)
        XCTAssertEqual(p.weightKg, 81.6466266, accuracy: 0.000001)
        XCTAssertEqual(HealthDisplay.sleepDuration(535), "8 h 55 min")
    }

    func testUnknownAndMeasuredZeroRemainDifferent() {
        XCTAssertEqual(HealthDisplay.value(nil), "—")
        XCTAssertEqual(HealthDisplay.value(0), "0")
        XCTAssertEqual(HealthDisplay.value(.nan), "—")
        XCTAssertEqual(HealthDisplay.value(.infinity), "—")
    }

    func testSparseHistoryKeepsGapsAndSingletons() {
        XCTAssertEqual(HealthDisplay.segments(dates: ["2026-10-20", "2026-10-21", "2026-10-24"]), [[0, 1], [2]])
        XCTAssertEqual(HealthDisplay.segments(dates: ["2026-10-20"]), [[0]])
        XCTAssertEqual(HealthDisplay.segments(dates: []), [])
    }

    func testCalendarWindowsIncludeTheLastDayAndLeapDay() {
        XCTAssertEqual(HealthDisplay.window(ending: "2024-03-01", days: 3)?.start, "2024-02-28")
        XCTAssertNil(HealthDisplay.window(ending: "2024-02-30", days: 7))
    }

    func testMissingMainSleepDoesNotBorrowANapMetric() {
        var main = NightRow()
        main.wake_ymd = "2026-10-24"; main.in_bed_h = 8
        var nap = NightRow()
        nap.wake_ymd = "2026-10-24"; nap.in_bed_h = 1; nap.hrv_ms = 70
        XCTAssertTrue(Summary(nights: [nap, main]).nightlySeries(\.hrv_ms).isEmpty)
        main.hrv_ms = .nan
        XCTAssertTrue(Summary(nights: [main, nap]).nightlySeries(\.hrv_ms).isEmpty)
    }

    func testHistorySelectsMainSleepByWakeDate() {
        var night = NightRow()
        night.ymd = "2026-10-23"; night.wake_ymd = "2026-10-24"
        night.in_bed_h = 8; night.hrv_ms = 50
        var nap = NightRow()
        nap.ymd = "2026-10-24"; nap.wake_ymd = "2026-10-24"
        nap.in_bed_h = 1; nap.hrv_ms = 70
        let summary = Summary(nights: [nap, night])
        XCTAssertEqual(summary.night(forDay: "2026-10-24")?.hrv_ms, 50)
        XCTAssertNil(summary.night(forDay: "2026-10-25"))
        XCTAssertEqual(summary.nightlySeries(\.hrv_ms).map(\.value), [50])
    }
}
