import Foundation
import HealthKit
import SenseKit

/// Reads the heart rate the Apple Watch saves to Apple Health. During a workout on the watch
/// a reading lands every few seconds; at other times the watch samples every few minutes.
/// Readings reach the iPhone after a short delay, so this source is close to live, not instant.
@MainActor
final class HealthHeartRateReader: ObservableObject {
    /// The newest reading found in Health, from any time.
    @Published private(set) var latest: HRSample?
    @Published private(set) var latestDevice: String?
    @Published private(set) var isStreaming = false

    var onSamples: (([HRSample]) -> Void)?

    private let store: HKHealthStore
    private var query: HKAnchoredObjectQuery?
    private let unit = HKUnit.count().unitDivided(by: .minute())
    private let type = HKQuantityType(.heartRate)

    init(store: HKHealthStore) {
        self.store = store
    }

    /// Looks up the most recent heart-rate reading in Health.
    func refreshLatest() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        let type = self.type
        let unit = self.unit
        let store = self.store
        let result: (HRSample, String?)? = await withCheckedContinuation { cont in
            let q = HKSampleQuery(sampleType: type, predicate: nil, limit: 1, sortDescriptors: [sort]) { _, samples, _ in
                guard let s = samples?.first as? HKQuantitySample else { cont.resume(returning: nil); return }
                cont.resume(returning: (HRSample(time: s.endDate, bpm: s.quantity.doubleValue(for: unit)), Self.deviceName(s)))
            }
            store.execute(q)
        }
        if let result {
            latest = result.0
            latestDevice = result.1
        }
    }

    /// Streams readings taken from `start` on, as Health receives them.
    func startStreaming(from start: Date) {
        stopStreaming()
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: nil, options: .strictEndDate)
        let unit = self.unit
        let handle: @Sendable ([HKSample]?) -> Void = { [weak self] samples in
            let quantities = (samples ?? []).compactMap { $0 as? HKQuantitySample }
            guard !quantities.isEmpty else { return }
            let mapped = quantities.map { HRSample(time: $0.endDate, bpm: $0.quantity.doubleValue(for: unit)) }
            let device = quantities.last.flatMap(Self.deviceName)
            Task { @MainActor in self?.deliver(mapped, device: device) }
        }
        let q = HKAnchoredObjectQuery(type: type, predicate: predicate, anchor: nil, limit: HKObjectQueryNoLimit) { _, samples, _, _, _ in
            handle(samples)
        }
        q.updateHandler = { _, samples, _, _, _ in handle(samples) }
        store.execute(q)
        query = q
        isStreaming = true
    }

    func stopStreaming() {
        if let query { store.stop(query) }
        query = nil
        isStreaming = false
    }

    private func deliver(_ samples: [HRSample], device: String?) {
        if let newest = samples.max(by: { $0.time < $1.time }), newest.time > (latest?.time ?? .distantPast) {
            latest = newest
            latestDevice = device ?? latestDevice
        }
        onSamples?(samples)
    }

    nonisolated private static func deviceName(_ s: HKSample) -> String? {
        if let name = s.device?.name, !name.isEmpty { return name }
        return s.sourceRevision.source.name
    }
}
