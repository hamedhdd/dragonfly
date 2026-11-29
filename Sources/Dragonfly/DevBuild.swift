import Foundation

/// A build run from a checkout rather than installed from a release, so the two can run side by
/// side and be told apart. `scripts/build.sh` without `RELEASE=1` stamps `DragonflyDev` (branch and
/// commit) into Info.plist and gives the app its own bundle id (`ir.silversky.dragonfly.dev`): its own
/// settings, permissions, meeting records and log. `swift run` has no bundle at all.
enum DevBuild {
    /// Where it came from ("main @ 1b3d7f7"), "swift run", or nil for a release build.
    static let label: String? = {
        if let stamp = Bundle.main.object(forInfoDictionaryKey: "DragonflyDev") as? String { return stamp }
        if let stamp = Bundle.main.object(forInfoDictionaryKey: "LiveSubsDev") as? String { return stamp }
        return Bundle.main.bundleIdentifier == nil ? "swift run" : nil
    }()

    static var isDev: Bool { label != nil }

    /// Folder name under ~/Library/Application Support.
    static var supportFolder: String { isDev ? "Dragonfly Dev" : "Dragonfly" }

    /// `DRAGONFLY_DEBUG_CHANNEL=x` (set with `open --env`, and for `tools/lsctl`) gives one running copy
    /// its own remote control and log, so two dev builds can be tested side by side.
    static let channel = ProcessInfo.processInfo.environment["DRAGONFLY_DEBUG_CHANNEL"].flatMap { $0.isEmpty ? nil : $0 }
    static var debugChannel: String { "ir.silversky.dragonfly.debug" + (channel.map { "." + $0 } ?? "") }

    static var logPath: String {
        let base = isDev ? "/tmp/dragonfly-dev-debug" : "/tmp/dragonfly-debug"
        return base + (channel.map { "-" + $0 } ?? "") + ".log"
    }
}
