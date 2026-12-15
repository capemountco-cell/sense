import Foundation
import Security
import SenseKit

/// Optional cloud backup through the `sense-sync` Supabase edge function.
/// Each install has a random device id and secret (kept in the Keychain); the server stores
/// only a hash of the secret. No API keys live on the device.
@MainActor
final class CloudSync: ObservableObject {
    static let endpoint = URL(string: "https://qxicmbqqyedtggaowvrr.supabase.co/functions/v1/sense-sync")!

    @Published private(set) var isSyncing = false
    @Published private(set) var lastError: String?

    private let store: DataStore
    private var debounce: Task<Void, Never>?

    init(store: DataStore) {
        self.store = store
    }

    var lastSynced: Date? { store.syncState.lastSynced }

    // MARK: Credentials

    private static let service = "com.capemount.sense.backup"

    var credentials: (id: String, secret: String) {
        if let id = Keychain.read(Self.service, "deviceId"), let secret = Keychain.read(Self.service, "deviceSecret") {
            return (id, secret)
        }
        let id = UUID().uuidString.lowercased()
        let secret = Self.randomSecret()
        Keychain.write(Self.service, "deviceId", id)
        Keychain.write(Self.service, "deviceSecret", secret)
        return (id, secret)
    }

    /// The code that restores this backup on another phone.
    var recoveryCode: String {
        let c = credentials
        return "\(c.id).\(c.secret)"
    }

    /// Switches to the backup a recovery code points at, then downloads it.
    func restore(code: String) async -> Bool {
        let parts = code.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0].count >= 16, parts[1].count >= 24 else {
            lastError = "That recovery code isn't complete."
            return false
        }
        let old = credentials
        Keychain.write(Self.service, "deviceId", parts[0])
        Keychain.write(Self.service, "deviceSecret", parts[1])
        store.resetSyncCursor()
        let ok = await sync()
        if !ok {
            Keychain.write(Self.service, "deviceId", old.id)
            Keychain.write(Self.service, "deviceSecret", old.secret)
        }
        return ok
    }

    func deleteBackup() async -> Bool {
        let c = credentials
        do {
            _ = try await post(["action": "delete", "deviceId": c.id, "deviceSecret": c.secret])
            Keychain.delete(Self.service, "deviceId")
            Keychain.delete(Self.service, "deviceSecret")
            store.resetSyncCursor()
            store.settings.cloudBackup = false
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    // MARK: Sync

    /// Syncs a few seconds after the last change, so a burst of edits is one request.
    func scheduleSync() {
        guard store.settings.cloudBackup else { return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            _ = await self?.sync()
        }
    }

    @discardableResult
    func sync() async -> Bool {
        guard !isSyncing else { return false }
        isSyncing = true
        defer { isSyncing = false }
        let c = credentials
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        do {
            var more = true
            var rounds = 0
            while more && rounds < 20 {
                rounds += 1
                let changes = store.pendingChanges(limit: 200)
                let body: [String: Any] = [
                    "action": "sync",
                    "deviceId": c.id,
                    "deviceSecret": c.secret,
                    "since": store.syncState.cursor ?? NSNull(),
                    "changes": try changes.map { ch -> [String: Any] in
                        [
                            "id": ch.id.uuidString.lowercased(),
                            "kind": ch.kind.rawValue,
                            "payload": try JSONSerialization.jsonObject(with: ch.payload),
                            "updatedAt": iso.string(from: ch.updatedAt),
                            "deleted": ch.deleted,
                        ]
                    },
                ]
                let response = try await post(body)
                if let items = response["items"] as? [[String: Any]] {
                    for item in items {
                        guard let kindRaw = item["kind"] as? String, let kind = DataStore.Kind(rawValue: kindRaw),
                              let payload = item["payload"],
                              let data = try? JSONSerialization.data(withJSONObject: payload) else { continue }
                        store.applyRemote(kind: kind, payload: data)
                    }
                    store.finishApplyingRemote()
                }
                store.markSynced(changes, cursor: response["cursor"] as? String)
                more = store.pendingCount > 0 && !changes.isEmpty
            }
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    private struct SyncError: LocalizedError {
        var errorDescription: String?
    }

    private func post(_ body: [String: Any]) async throws -> [String: Any] {
        var req = URLRequest(url: Self.endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 30
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200, json["ok"] as? Bool == true else {
            throw SyncError(errorDescription: json["error"] as? String ?? "Backup is unavailable right now.")
        }
        return json
    }

    private static func randomSecret() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            return (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "")
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

/// Minimal Keychain wrapper for the backup credentials.
enum Keychain {
    static func read(_ service: String, _ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func write(_ service: String, _ account: String, _ value: String) {
        delete(service, account)
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecValueData as String: Data(value.utf8),
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        SecItemAdd(q as CFDictionary, nil)
    }

    static func delete(_ service: String, _ account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }
}
