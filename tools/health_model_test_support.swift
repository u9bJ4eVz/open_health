import Foundation

// Host-only compilation shims for dependencies outside the subject under test.
// The real Models.swift is compiled unchanged. Any accidental dependency use fails.
struct StageAutonomic: Codable {}
enum Sleep {
    static func isOuraStaging(_ source: String?) -> Bool { fatalError("Sleep staging is outside this host check") }
    static func smooth(_ stages: [Int], _ width: Int) -> [Int] { fatalError("Sleep staging is outside this host check") }
}
enum DB {
    static var url: URL { fatalError("Host model checks must not open a health database") }
    static func readPath() -> String { fatalError("Host model checks must not open a health database") }
}
