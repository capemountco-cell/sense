import Foundation
import SenseKit

enum SenseShared {
    /// Read from Info.plist so a build re-packaged under another bundle ID (for sideloading
    /// with a free Apple ID) uses the matching App Group.
    static let appGroup = (Bundle.main.object(forInfoDictionaryKey: "SenseAppGroup") as? String) ?? "group.com.capemount.sense"
    static let widgetKind = "SenseStatus"
    static let urlScheme = "sense"
}

/// Keys for messages between the iPhone and Apple Watch apps.
enum WatchKey {
    static let type = "t"
    static let sessionID = "id"
    static let bpm = "bpm"
    static let at = "at"
    static let start = "start"
    static let running = "running"
    static let data = "data"
    static let settings = "settings"

    enum Kind {
        static let heartRate = "hr"
        static let state = "state"
        static let session = "session"
        static let exercise = "exercise"
        static let startSession = "startSession"
        static let stopSession = "stopSession"
        static let standUp = "standUp"
    }
}

/// Reads and writes the widget's snapshot in the shared app-group container.
enum WidgetStore {
    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SenseShared.appGroup)?
            .appendingPathComponent("widget.json")
    }

    static func write(_ snapshot: WidgetSnapshot) {
        guard let url, let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func read() -> WidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }
}
