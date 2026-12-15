import Foundation
import HealthKit
import SenseKit

/// Reads the heart rate the Apple Watch saves to Apple Health. During a workout on the watch
/// a reading lands every few seconds; at other times the watch samples every few minutes.
/// Readings reach the iPhone after a short delay, so this source is close to live, not instant.
@MainActor
final class HealthHeartRateReader: ObservableObject {
    /// Whether Sense can see heart rate in Health. HealthKit never says outright that reading
    /// was refused: a refused app just sees no data, so "no data at all" is the tell.
    enum Access: Equatable {
        case unknown
        case working
        case noData
        case failed(String)
    }

    /// The newest reading found in Health, from any time.
    @Published private(set) var latest: HRSample?
    @Published private(set) var latestDevice: String?
    @Published private(set) var isStreaming = false
    @Published private(set) var access: Access = .unknown

    var onSamples: (([HRSample]) -> Void)?

    private let store: HKHealthStore
    private var query: HKAnchoredObjectQuery?
    private var pollTimer: Timer?
    private var streamStart: Date?
    private let unit = HKUnit.count().unitDivided(by: .minute())
    private let type = HKQuantityType(.heartRate)

    init(store: HKHealthStore) {
        self.store = store
    }

    /// Looks up the most recent heart-rate reading in Health and updates `access`.
    @discardableResult
    func refreshLatest() async -> Access {
        guard HKHealthStore.isHealthDataAvailable() else {
            access = .failed("Apple Health isn't available on this device.")
            return access
        }
        let result = await fetch(since: nil, limit: 1, newestFirst: true)
        switch result {
        case .failure(let message):
            access = .failed(message)
        case .success(let samples, let device):
            if let s = samples.first {
                if s.time > (latest?.time ?? .distantPast) { latest = s }
                latestDevice = device ?? latestDevice
                access = .working
            } else {
                access = .noData
            }
        }
        return access
    }

    /// Streams readings taken from `start` on, as Health receives them. An anchored query
    /// delivers new readings as they arrive; a poll every 5 seconds backs it up.
    func startStreaming(from start: Date) {
        stopStreaming()
        guard HKHealthStore.isHealthDataAvailable() else { return }
        streamStart = start
        let predicate = HKQuery.predicateForSamples(withStart: start, end: nil, options: [])
        let unit = self.unit
        let handle: @Sendable ([HKSample]?, Error?) -> Void = { [weak self] samples, error in
            let quantities = (samples ?? []).compactMap { $0 as? HKQuantitySample }
            let mapped = quantities.map { HRSample(time: $0.endDate, bpm: $0.quantity.doubleValue(for: unit)) }
            let device = quantities.last.flatMap(Self.deviceName)
            let message = error.map(Self.describe)
            Task { @MainActor in
                if let message { self?.access = .failed(message) }
                if !mapped.isEmpty { self?.deliver(mapped, device: device) }
            }
        }
        let q = HKAnchoredObjectQuery(type: type, predicate: predicate, anchor: nil, limit: HKObjectQueryNoLimit) { _, samples, _, _, error in
            handle(samples, error)
        }
        q.updateHandler = { _, samples, _, _, error in handle(samples, error) }
        store.execute(q)
        query = q
        isStreaming = true
        pollTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.poll() }
        }
    }

    func stopStreaming() {
        if let query { store.stop(query) }
        query = nil
        pollTimer?.invalidate()
        pollTimer = nil
        streamStart = nil
        isStreaming = false
    }

    private func poll() async {
        guard let start = streamStart else { return }
        // Look a little before the newest reading so late-arriving ones are caught; repeats are dropped later.
        let since = max(start, (latest?.time ?? start).addingTimeInterval(-120))
        if case .success(let samples, let device) = await fetch(since: since, limit: HKObjectQueryNoLimit, newestFirst: false),
           !samples.isEmpty {
            deliver(samples, device: device)
        }
    }

    private enum FetchResult {
        case success([HRSample], String?)
        case failure(String)
    }

    private func fetch(since: Date?, limit: Int, newestFirst: Bool) async -> FetchResult {
        let predicate = since.map { HKQuery.predicateForSamples(withStart: $0, end: nil, options: []) }
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: !newestFirst)
        let type = self.type
        let unit = self.unit
        let store = self.store
        return await withCheckedContinuation { cont in
            let q = HKSampleQuery(sampleType: type, predicate: predicate, limit: limit, sortDescriptors: [sort]) { _, samples, error in
                if let error {
                    cont.resume(returning: .failure(Self.describe(error)))
                    return
                }
                let quantities = (samples ?? []).compactMap { $0 as? HKQuantitySample }
                let mapped = quantities.map { HRSample(time: $0.endDate, bpm: $0.quantity.doubleValue(for: unit)) }
                cont.resume(returning: .success(mapped, quantities.last.flatMap(Self.deviceName)))
            }
            store.execute(q)
        }
    }

    private func deliver(_ samples: [HRSample], device: String?) {
        access = .working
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

    nonisolated static func describe(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == HKErrorDomain {
            switch HKError.Code(rawValue: ns.code) {
            case .errorAuthorizationNotDetermined:
                return "Sense hasn't been given access to Health yet."
            case .errorAuthorizationDenied:
                return "Health access for Sense is turned off."
            case .errorDatabaseInaccessible:
                return "Health data is locked while your iPhone is locked. Unlock it to read heart rate."
            default: break
            }
        }
        let text = ns.localizedDescription
        if text.localizedCaseInsensitiveContains("entitlement") {
            return "This install of Sense isn't allowed to use Health. Reinstall it with Sideloadly and keep the app's capabilities on."
        }
        return text
    }
}
