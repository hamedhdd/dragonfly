import ActivityKit
import Foundation

/// on the lock screen and in the Dynamic Island. Compiled into the app and into the
/// DragonflyLive extension (ios/LiveActivity), which draws it; the app only starts, feeds and ends it.
struct ListenActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// The newest translated line and what was said.
        var line: String
        var source: String
        /// Distinct voices so far.
        var people: Int
        /// on the lock screen: the microphone is off until .
        var paused = false
    }

    var startedAt: Date
    /// → .
    var pair: String
}
