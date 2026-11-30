import Foundation

@main struct MovementOverlapChecks {
    static func main() throws {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        let day = "2026-10-12"
        func time(_ clock: String, on day: String = "2026-10-12") -> Double {
            f.date(from: day + " " + clock)!.timeIntervalSince1970
        }
        func period(_ start: String, _ end: String, _ minutes: Int) -> MovementPeriod {
            MovementPeriod(day: day, start: start, end: end, duration_min: minutes, mean_met: 2, source: "met_estimate")
        }
        func workout(_ start: String, _ end: String, _ minutes: Int) -> WorkoutSession {
            WorkoutSession(start: day + " " + start, end: end, durationMin: minutes, label: "Walking · Health", isWorkout: 1,
                externalID: start, startUnix: time(start), endUnix: time(end), activeKcal: 300)
        }
        var s = Summary()
        s.workouts = [workout("10:00", "11:00", 60)]
        s.movement_periods = [period("09:30", "09:40", 10), period("09:50", "10:10", 20),
                              period("10:20", "10:40", 20), period("10:55", "11:10", 15)]
        let other = s.movementPeriodsOutsideWorkouts(on: day)
        precondition(other.map(\.start) == ["09:30", "09:50", "11:00"])
        precondition(other.map(\.end) == ["09:40", "10:00", "11:10"])
        precondition(other.map(\.duration_min) == [10, 10, 10], "Preserve partial tails, even below the detector's minimum bout length")
        precondition(s.movement_periods.count == 4, "Preserve the original ring detections")
        s.movement_periods = [period("09:50", "10:00", 10), period("11:00", "11:10", 10)]
        precondition(s.movementPeriodsOutsideWorkouts(on: day).map(\.duration_min) == [10, 10], "Touching endpoints do not overlap")
        s.movement_periods = [period("10:55", "11:05", 10)]
        s.activity_samples = (0..<5).map { ActivitySample(unix: Int64(time("11:00")) + Int64($0 * 60), met: 3.5, kcal: 1) }
        let short = s.movementPeriodsOutsideWorkouts(on: day)
        precondition(short.first?.duration_min == 5 && short.first?.mean_met == 3.5)
        s.movement_periods = [period("10:50", "11:10", 20)]
        precondition(s.movementPeriodsOutsideWorkouts(on: day).first?.duration_min == 10)
        s.workouts.append(workout("10:30", "11:30", 60))
        s.movement_periods = [period("09:50", "11:40", 110)]
        precondition(s.movementPeriodsOutsideWorkouts(on: day).map(\.duration_min) == [10, 10], "Union overlapping workout windows")
        s.workouts = [WorkoutSession(start: "2026-10-11 23:50", end: "00:10", durationMin: 20, label: "Walking", isWorkout: 1,
            externalID: "midnight", startUnix: time("23:50", on: "2026-10-11"), endUnix: time("00:10"))]
        s.movement_periods = [period("00:00", "00:20", 20)]
        precondition(s.movementPeriodsOutsideWorkouts(on: day).first?.start == "00:10")
        s.workouts = []; precondition(s.movementPeriodsOutsideWorkouts(on: day).first?.duration_min == 20)

        var ring = Summary()
        let start = time("10:00")
        ring.activity_samples = (0..<80).map { ActivitySample(unix: Int64(start) - 600 + Int64($0 * 60), met: 2, kcal: 1) }
        ring.movement_periods = [period("09:50", "11:10", 80)]
        let imported = ExternalWorkout(id: "test", start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: start + 3600), label: "Walking", source: "Health", kcal: 300)
        let merged = HealthOverlay(energy: [:], workouts: [imported, imported], oxygen: [], breathing: []).applying(to: ring)
        precondition(merged.movementTotal(for: day).moving == 80, "Sixty workout minutes already covered by ring movement cannot be added twice")
        precondition(abs(merged.activity_daily[day]!.active_kcal! - 320) < 0.001, "Keep only 20 non-workout ring calories plus 300 workout calories")
        precondition(abs(merged.workoutEnergy(on: day) - 300) < 0.001 && abs(merged.otherEnergy(on: day)! - 20) < 0.001)
        precondition(merged.movementPeriodsOutsideWorkouts(on: day).map(\.duration_min) == [10, 10])
        // A cached wall-clock label must not override the actual workout timestamp
        // when the recorded day is in a different timezone from this computer.
        var travel = Summary()
        f.timeZone = TimeZone(identifier: "America/Los_Angeles")
        let awayStart = time("10:00")
        travel.calendar_offsets = [.init(from: Int64(awayStart) - 86400, until: Int64(awayStart) + 86400, seconds: -25200, zone: "America/Los_Angeles")]
        travel.workouts = [WorkoutSession(start: day + " 13:00", end: "14:00", durationMin: 60, label: "Walking", isWorkout: 1,
            externalID: "travel", startUnix: awayStart, endUnix: awayStart + 3600)]
        travel.movement_periods = [period("09:50", "11:10", 80)]
        precondition(travel.movementPeriodsOutsideWorkouts(on: day).map(\.duration_min) == [10, 10])
        precondition(travel.movementTotal(for: day).moving == 60)
        print("Movement overlap checks passed: full/partial/adjacent/multiple/midnight intervals, unique time and reconciled calories")
    }
}
