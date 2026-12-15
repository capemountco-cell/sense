import Foundation
import WatchConnectivity
import SenseKit

/// The watch side of the iPhone ↔ Apple Watch link.
@MainActor
final class PhoneLink: NSObject, ObservableObject {
    weak var workout: WorkoutManager?
    @Published private(set) var reachable = false

    func activate() {
        guard WCSession.isSupported(), WCSession.default.activationState != .activated else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    private var ready: Bool { WCSession.isSupported() && WCSession.default.activationState == .activated }

    func sendHeartRate(id: UUID, bpm: Double, at: Date) {
        guard ready, WCSession.default.isReachable else { return }
        WCSession.default.sendMessage([WatchKey.type: WatchKey.Kind.heartRate, WatchKey.sessionID: id.uuidString,
                                       WatchKey.bpm: bpm, WatchKey.at: at.timeIntervalSince1970],
                                      replyHandler: nil, errorHandler: nil)
    }

    func sendState(running: Bool, id: UUID, start: Date) {
        guard ready else { return }
        let msg: [String: Any] = [WatchKey.type: WatchKey.Kind.state, WatchKey.running: running,
                                  WatchKey.sessionID: id.uuidString, WatchKey.start: start.timeIntervalSince1970]
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(msg, replyHandler: nil, errorHandler: nil)
        }
    }

    /// Delivered even if the iPhone is out of range now: WatchConnectivity queues it.
    func sendSession(_ s: SessionRecord) {
        guard let data = try? JSONEncoder().encode(s) else { return }
        send(kind: WatchKey.Kind.session, data: data)
    }

    func sendExercise(_ e: ExerciseRecord) {
        guard let data = try? JSONEncoder().encode(e) else { return }
        send(kind: WatchKey.Kind.exercise, data: data)
    }

    private func send(kind: String, data: Data) {
        if !ready { activate() }
        guard ready else {
            pending.append((kind, data))
            return
        }
        if data.count > 48_000 {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
            if (try? data.write(to: url)) != nil {
                WCSession.default.transferFile(url, metadata: [WatchKey.type: kind])
                return
            }
        }
        WCSession.default.transferUserInfo([WatchKey.type: kind, WatchKey.data: data])
    }

    private var pending: [(String, Data)] = []

    private func flush() {
        let items = pending
        pending = []
        for (k, d) in items { send(kind: k, data: d) }
    }

    fileprivate func handle(command: String, at: Double?) {
        guard let workout else { return }
        switch command {
        case WatchKey.Kind.startSession: Task { await workout.start() }
        case WatchKey.Kind.stopSession: Task { await workout.stop() }
        case WatchKey.Kind.standUp: workout.markStandUp(at: at.map { Date(timeIntervalSince1970: $0) } ?? Date())
        default: break
        }
    }
}

extension PhoneLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let ctx = session.receivedApplicationContext[WatchKey.settings] as? Data
        let reach = session.isReachable
        Task { @MainActor in
            reachable = reach
            if let ctx, let s = try? JSONDecoder().decode(AppSettings.self, from: ctx) { workout?.apply(settings: s) }
            flush()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reach = session.isReachable
        Task { @MainActor in reachable = reach }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let d = applicationContext[WatchKey.settings] as? Data, let s = try? JSONDecoder().decode(AppSettings.self, from: d) else { return }
        Task { @MainActor in workout?.apply(settings: s) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let cmd = message[WatchKey.type] as? String else { return }
        let at = message[WatchKey.at] as? Double
        Task { @MainActor in handle(command: cmd, at: at) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let cmd = userInfo[WatchKey.type] as? String else { return }
        let at = userInfo[WatchKey.at] as? Double
        // A queued start/stop from long ago shouldn't fire now.
        if cmd != WatchKey.Kind.standUp, let at, Date().timeIntervalSince1970 - at > 120 { return }
        Task { @MainActor in handle(command: cmd, at: at) }
    }
}
