import Foundation
import WatchConnectivity
import SenseKit

/// The iPhone side of the iPhone ↔ Apple Watch link.
@MainActor
final class WatchBridge: NSObject, ObservableObject {
    @Published private(set) var isPaired = false
    @Published private(set) var isAppInstalled = false
    @Published private(set) var isReachable = false
    @Published private(set) var watchRunning = false
    @Published private(set) var lastHeard: Date?

    var onHeartRate: ((UUID, Double, Date) -> Void)?
    var onState: ((Bool, UUID?, Date?) -> Void)?
    var onSession: ((SessionRecord) -> Void)?
    var onExercise: ((ExerciseRecord) -> Void)?

    private var pendingSettings: AppSettings?

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(settings: AppSettings) {
        guard WCSession.isSupported() else { return }
        let s = WCSession.default
        guard s.activationState == .activated else {
            pendingSettings = settings
            return
        }
        guard s.isPaired, s.isWatchAppInstalled, let data = try? JSONEncoder().encode(settings) else { return }
        try? s.updateApplicationContext([WatchKey.settings: data])
    }

    func send(command: String, extra: [String: Any] = [:]) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        var msg = extra
        msg[WatchKey.type] = command
        if msg[WatchKey.at] == nil { msg[WatchKey.at] = Date().timeIntervalSince1970 }
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(msg, replyHandler: nil) { _ in
                Task { @MainActor in
                    if WCSession.default.activationState == .activated { WCSession.default.transferUserInfo(msg) }
                }
            }
        } else {
            WCSession.default.transferUserInfo(msg)
        }
    }

    private func refresh(_ s: WCSession) {
        isPaired = s.isPaired
        isAppInstalled = s.isWatchAppInstalled
        isReachable = s.isReachable
    }

    /// A message from the watch, already decoded off the main thread.
    enum Incoming: Sendable {
        case heartRate(UUID, Double, Date)
        case state(Bool, UUID?, Date?)
        case session(SessionRecord)
        case exercise(ExerciseRecord)
    }

    nonisolated static func decode(_ msg: [String: Any]) -> Incoming? {
        guard let type = msg[WatchKey.type] as? String else { return nil }
        let id = (msg[WatchKey.sessionID] as? String).flatMap(UUID.init(uuidString:))
        switch type {
        case WatchKey.Kind.heartRate:
            guard let id, let bpm = msg[WatchKey.bpm] as? Double, let at = msg[WatchKey.at] as? Double else { return nil }
            return .heartRate(id, bpm, Date(timeIntervalSince1970: at))
        case WatchKey.Kind.state:
            let running = msg[WatchKey.running] as? Bool ?? false
            let start = (msg[WatchKey.start] as? Double).map { Date(timeIntervalSince1970: $0) }
            return .state(running, id, start)
        case WatchKey.Kind.session:
            guard let d = msg[WatchKey.data] as? Data, let s = try? JSONDecoder().decode(SessionRecord.self, from: d) else { return nil }
            return .session(s)
        case WatchKey.Kind.exercise:
            guard let d = msg[WatchKey.data] as? Data, let e = try? JSONDecoder().decode(ExerciseRecord.self, from: d) else { return nil }
            return .exercise(e)
        default:
            return nil
        }
    }

    private func handle(_ incoming: Incoming) {
        lastHeard = Date()
        switch incoming {
        case let .heartRate(id, bpm, at):
            watchRunning = true
            onHeartRate?(id, bpm, at)
        case let .state(running, id, start):
            watchRunning = running
            onState?(running, id, start)
        case let .session(s):
            onSession?(s)
        case let .exercise(e):
            onExercise?(e)
        }
    }
}

extension WatchBridge: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            refresh(session)
            if let s = pendingSettings {
                pendingSettings = nil
                send(settings: s)
            }
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // Switching watches: activate again for the new one.
        WCSession.default.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in refresh(session) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in refresh(session) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let m = Self.decode(message) else { return }
        Task { @MainActor in handle(m) }
    }

    /// Long sessions arrive as a file rather than a message.
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard let type = file.metadata?[WatchKey.type] as? String, let data = try? Data(contentsOf: file.fileURL),
              let m = Self.decode([WatchKey.type: type, WatchKey.data: data]) else { return }
        Task { @MainActor in handle(m) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let m = Self.decode(userInfo) else { return }
        Task { @MainActor in handle(m) }
    }
}
