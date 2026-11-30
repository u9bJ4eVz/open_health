import Foundation

/// Private calendar policy beside the database. No location is collected. IANA
/// zones preserve historical daylight-saving and fractional-hour offsets.
enum CalendarHistory {
    struct Visit: Codable {
        var from: String
        var through: String
        var zone: String
    }
    struct Observation: Codable {
        var unix: Double
        var zone: String
    }
    struct Policy: Codable {
        var homeZone: String
        var visits: [Visit]
        var observations: [Observation]

        func timeZone(at date: Date) -> TimeZone {
            let home = TimeZone(identifier: homeZone) ?? .current
            var cal = Calendar(identifier: .gregorian); cal.timeZone = home
            let c = cal.dateComponents([.year, .month, .day], from: date)
            let day = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
            if let visit = visits.last(where: { $0.from <= day && day <= $0.through }),
               let zone = TimeZone(identifier: visit.zone) { return zone }
            if let observation = observations.filter({ $0.unix <= date.timeIntervalSince1970 }).max(by: { $0.unix < $1.unix }),
               let zone = TimeZone(identifier: observation.zone) { return zone }
            return home
        }
    }
    struct Span: Codable, Equatable {
        var from: Int64
        var until: Int64
        var seconds: Int
        var zone: String
    }

    static func spans(policy: Policy, from: Int64, until: Int64) -> [Span] {
        guard until > from else { return [] }
        // All modern civil offset transitions lie on a quarter-hour grid. Keep the
        // actual identifier too, rather than permanently projecting today's offset.
        var result: [Span] = []
        for t in stride(from: from, to: until, by: 900) {
            let date = Date(timeIntervalSince1970: Double(t)), zone = policy.timeZone(at: date)
            let seconds = zone.secondsFromGMT(for: date), end = min(t + 900, until)
            if let last = result.last, last.seconds == seconds && last.zone == zone.identifier {
                result[result.count - 1].until = end
            } else { result.append(Span(from: t, until: end, seconds: seconds, zone: zone.identifier)) }
        }
        return result
    }

    static func prepare(dbPath: String, now: Date = Date(), current: TimeZone = .current) throws {
        let directory = URL(fileURLWithPath: dbPath).deletingLastPathComponent()
        let policyURL = directory.appendingPathComponent("sleep_calendar.json")
        var policy: Policy
        if FileManager.default.fileExists(atPath: policyURL.path) {
            policy = try JSONDecoder().decode(Policy.self, from: Data(contentsOf: policyURL))
        } else { policy = Policy(homeZone: current.identifier, visits: [], observations: []) }
        if policy.observations.max(by: { $0.unix < $1.unix })?.zone != current.identifier {
            policy.observations.append(Observation(unix: now.timeIntervalSince1970, zone: current.identifier))
            try JSONEncoder().encode(policy).write(to: policyURL, options: .atomic)
        }
        let day = Int64(now.timeIntervalSince1970 / 86400)
        let ranges = spans(policy: policy, from: (day - 400) * 86400, until: (day + 3) * 86400)
        let data = try JSONEncoder().encode(ranges)
        let url = directory.appendingPathComponent("calendar_offsets.json")
        if (try? Data(contentsOf: url)) != data { try data.write(to: url, options: .atomic) }
    }
}
