import ActivityKit
import Foundation

/// Keep exercise names, weights, and the user's identity off the lock screen.
struct RestAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let start: Date
        let end: Date
    }
}
