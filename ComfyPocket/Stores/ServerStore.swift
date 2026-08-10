import Foundation
import Observation

/// Owns the server address, the reachability check, and the node catalogue.
@MainActor
@Observable
final class ServerStore {
    enum Reachability: Equatable {
        case unknown
        case checking
        case online
        case offline(String)

        var isOnline: Bool { self == .online }
    }

    /// Mutated only through `update(_:)` so every change is persisted — the
    /// Observation macro doesn't play well with `didSet` on stored properties.
    private(set) var config: ServerConfig

    private(set) var reachability: Reachability = .unknown
    private(set) var stats: SystemStats?
    private(set) var schemas: [String: NodeSchema] = [:]
    private(set) var schemaLoadFailed = false

    var client: ComfyClient { ComfyClient(config: config) }

    private let defaultsKey = "comfypocket.server"

    init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode(ServerConfig.self, from: data) {
            config = decoded
        } else {
            config = .empty
        }
    }

    func update(_ change: (inout ServerConfig) -> Void) {
        let previous = config
        var updated = config
        change(&updated)
        guard updated != previous else { return }
        config = updated
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
        // A different box means a different set of installed models.
        if updated.normalizedHost != previous.normalizedHost {
            schemas = [:]
            stats = nil
        }
    }

    /// Pings `/system_stats` and, on success, refreshes the node catalogue.
    /// Both are cheap enough to redo whenever the app comes forward.
    @discardableResult
    func refresh(loadSchemas: Bool = true) async -> Bool {
        guard config.isConfigured else {
            reachability = .offline("No server configured")
            return false
        }
        reachability = .checking
        do {
            stats = try await client.systemStats()
            reachability = .online
            if loadSchemas, schemas.isEmpty { await loadSchemaCatalogue() }
            return true
        } catch {
            reachability = .offline(ComfyError.from(error).localizedDescription)
            return false
        }
    }

    /// `/object_info` is large (megabytes on a modded install) but it's what
    /// turns raw JSON values into typed sliders and dropdowns, so it's worth
    /// fetching once per session.
    func loadSchemaCatalogue() async {
        do {
            schemas = try await client.objectInfo()
            schemaLoadFailed = schemas.isEmpty
        } catch {
            schemaLoadFailed = true
        }
    }

    func schema(for classType: String) -> NodeSchema? { schemas[classType] }

    /// Applies an address the user typed, splitting out a pasted `host:port`.
    func apply(hostText: String, portText: String? = nil) {
        update { config in
            config.host = hostText
            if let portText, let value = Int(portText), (1...65535).contains(value) {
                config.port = value
            }
            // A port pasted into the host field is the more specific intent,
            // so it wins over whatever the port field held.
            if let embeddedPort = config.portFromHostField {
                config.port = embeddedPort
            }
            config.host = config.normalizedHost
        }
    }
}
