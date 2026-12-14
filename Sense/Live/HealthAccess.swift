import Foundation
import HealthKit

/// HealthKit on the iPhone: used to wake the watch app straight into a session.
@MainActor
final class HealthAccess: ObservableObject {
    let store = HKHealthStore()
    lazy var heartRate = HealthHeartRateReader(store: store)

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    @discardableResult
    func requestAuthorization() async -> Bool {
        guard isAvailable else { return false }
        do {
            try await store.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [HKQuantityType(.heartRate)])
            return true
        } catch {
            return false
        }
    }

    /// Opens Sense on the paired Apple Watch and starts a session there.
    func startWatchApp() async throws {
        let config = HKWorkoutConfiguration()
        config.activityType = .mindAndBody
        config.locationType = .indoor
        let store = self.store
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            store.startWatchApp(with: config) { ok, error in
                if ok { cont.resume() } else { cont.resume(throwing: error ?? CocoaError(.featureUnsupported)) }
            }
        }
    }
}
