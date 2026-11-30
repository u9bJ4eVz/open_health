import Foundation

@main struct Health49Checks {
    static func main() throws {
        func night(_ day: Int, startHour: Int = 0, hours: Double = 8, complete: Bool = true) -> NightRow {
            var n = NightRow()
            n.wake_ymd = String(format: "2026-10-%02d", day)
            n.start_unix = 1_791_158_400 + Int64(day * 86400 + startHour * 3600)
            n.end_unix = n.start_unix! + Int64(hours * 3600)
            n.in_bed_h = hours; n.staging_source = "ring"
            n.stages_full = complete ? Array(repeating: 2, count: Int(hours * 120)) : nil
            n.staging_complete = complete
            return n
        }
        let main = (1...14).map { night($0) }
        let naps = (1...14).map { night($0, startHour: 14, hours: 0.5, complete: false) }
        let debt = Summary(nights: main + naps).stagedSleepDebt()
        precondition(debt?.valid_days == 14, "Unstaged naps must not erase recorded main sleep")
        let overlap = Summary(nights: main + [night(14, startHour: 1, hours: 2)]).stagedSleepDebt()!
        precondition(overlap.days.last?.total_sleep_min == 480, "Overlapping sessions cannot count sleep twice")
        let policy = CalendarHistory.Policy(homeZone: "America/New_York", visits: [], observations: [])
        let iso = ISO8601DateFormatter()
        let before = iso.date(from: "2026-11-01T05:59:00Z")!, after = iso.date(from: "2026-11-01T06:00:00Z")!
        precondition(policy.timeZone(at: before).secondsFromGMT(for: before) == -14400)
        precondition(policy.timeZone(at: after).secondsFromGMT(for: after) == -18000)
        let nepal = CalendarHistory.Policy(homeZone: "Asia/Kathmandu", visits: [], observations: [])
        precondition(nepal.timeZone(at: after).secondsFromGMT(for: after) == 20700)
        let travel = CalendarHistory.Policy(homeZone: "America/New_York", visits: [.init(from: "2026-10-05", through: "2026-10-08", zone: "America/Los_Angeles")], observations: [])
        let away = iso.date(from: "2026-10-07T15:00:00Z")!
        precondition(travel.timeZone(at: away).identifier == "America/Los_Angeles")
        precondition(travel.timeZone(at: after).identifier == "America/New_York")
        var timed = night(1); timed.timezone_id = "America/Los_Angeles"
        timed.start_unix = Int64(away.timeIntervalSince1970); timed.end_unix = timed.start_unix! + 3600
        timed.stages_full = [2,2,4,4]; timed.in_bed_h = 1
        let renderedWake = timed.wakeClock ?? "unavailable"
        precondition(renderedWake.hasPrefix("8:30") || renderedWake.hasPrefix("08:30"), "Wake is last sleep epoch, in that night's zone: \(renderedWake)")
        let span = CalendarHistory.spans(policy: policy, from: Int64(before.timeIntervalSince1970 / 900) * 900, until: Int64(after.timeIntervalSince1970) + 900)
        precondition(span.count == 2 && span[0].seconds == -14400 && span[1].seconds == -18000)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var dst = NightRow(); dst.timezone_id = "America/New_York"; dst.start_ds = 100000
        dst.start_unix = Int64(iso.date(from: "2026-11-01T03:00:00Z")!.timeIntervalSince1970)
        dst.start = "23:00"
        let db = directory.appendingPathComponent("test.db").path
        try BedtimeOverrideStore.set(startHM: "23:00", endHM: "07:00", forNightKey: "dst", night: dst, dbPath: db)
        let entry = BedtimeOverrideStore.load(dbPath: db)["dst"]!
        precondition(entry.end_ds - entry.start_ds == 9 * 36000, "Adjustment across fall-back uses elapsed time, not eight wall-clock hours")
        try BedtimeOverrideStore.clear(forNightKey: "dst", night: dst, dbPath: db)
        precondition(BedtimeOverrideStore.load(dbPath: db).isEmpty)
        print("Build49 main-sleep, overlap, timezone, DST and wake-clock regressions passed")
    }
}
