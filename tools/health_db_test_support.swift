import Foundation
enum DB {
 static var url: URL { fatalError("No private DB in host tests") }
 static func readPath() -> String { fatalError("No private DB in host tests") }
}
