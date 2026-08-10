import Foundation

/// Thin async wrapper over ComfyUI's HTTP API.
struct ComfyClient: Sendable {
    let config: ServerConfig
    private let session: URLSession

    init(config: ServerConfig, session: URLSession = .comfy) {
        self.config = config
        self.session = session
    }

    // MARK: Reads

    func systemStats() async throws -> SystemStats {
        SystemStats.parse(try await getJSON("/system_stats"))
    }

    func objectInfo() async throws -> [String: NodeSchema] {
        let root = try await getJSON("/object_info")
        return NodeSchema.parseCatalogue(root.objectValue ?? [:])
    }

    func queue() async throws -> QueueSnapshot {
        QueueSnapshot.parse(try await getJSON("/queue"))
    }

    func history(limit: Int = 60) async throws -> [HistoryEntry] {
        HistoryEntry.parse(try await getJSON("/history", query: [
            URLQueryItem(name: "max_items", value: String(limit))
        ]))
    }

    /// A direct URL for `/view`, suitable for handing to an image loader.
    func imageURL(for ref: ImageRef) -> URL? {
        url(for: "/view", query: [
            URLQueryItem(name: "filename", value: ref.filename),
            URLQueryItem(name: "subfolder", value: ref.subfolder),
            URLQueryItem(name: "type", value: ref.type)
        ])
    }

    func imageData(for ref: ImageRef) async throws -> Data {
        guard let url = imageURL(for: ref) else { throw ComfyError.badURL }
        do {
            let (data, response) = try await session.data(from: url)
            try Self.check(response, body: data)
            return data
        } catch {
            throw ComfyError.from(error)
        }
    }

    // MARK: Writes

    /// Queues a graph. Throws `.validation` with per-node detail when ComfyUI
    /// refuses it, which is the common case worth showing carefully.
    func submit(graph: [String: JSONValue], clientID: String) async throws -> PromptAccepted {
        let body = try JSONEncoder().encode(PromptRequest(prompt: graph, client_id: clientID))
        let data = try await post("/prompt", body: body)
        guard let accepted = PromptAccepted.parse(try decode(data)) else {
            throw ComfyError.decoding("no prompt_id in the /prompt response")
        }
        return accepted
    }

    /// Stops the currently executing prompt. Anything queued behind it runs next.
    func interrupt() async throws {
        _ = try await post("/interrupt", body: Data())
    }

    func cancelQueued(promptIDs: [String]) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["delete": promptIDs])
        _ = try await post("/queue", body: body)
    }

    func clearQueue() async throws {
        let body = try JSONSerialization.data(withJSONObject: ["clear": true])
        _ = try await post("/queue", body: body)
    }

    func clearHistory() async throws {
        let body = try JSONSerialization.data(withJSONObject: ["clear": true])
        _ = try await post("/history", body: body)
    }

    /// Asks the server to drop cached models and free VRAM.
    func freeMemory(unloadModels: Bool = true) async throws {
        let body = try JSONSerialization.data(withJSONObject: [
            "unload_models": unloadModels,
            "free_memory": true
        ])
        _ = try await post("/free", body: body)
    }

    // MARK: Plumbing

    private func url(for path: String, query: [URLQueryItem] = []) -> URL? {
        config.url(path: path, query: query)
    }

    private func getJSON(_ path: String, query: [URLQueryItem] = []) async throws -> JSONValue {
        guard config.isConfigured else { throw ComfyError.notConfigured }
        guard let url = url(for: path, query: query) else { throw ComfyError.badURL }
        do {
            let (data, response) = try await session.data(from: url)
            try Self.check(response, body: data)
            return try decode(data)
        } catch {
            throw ComfyError.from(error)
        }
    }

    @discardableResult
    private func post(_ path: String, body: Data) async throws -> Data {
        guard config.isConfigured else { throw ComfyError.notConfigured }
        guard let url = url(for: path) else { throw ComfyError.badURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        do {
            let (data, response) = try await session.data(for: request)
            try Self.check(response, body: data)
            return data
        } catch {
            throw ComfyError.from(error)
        }
    }

    private func decode(_ data: Data) throws -> JSONValue {
        guard !data.isEmpty else { return .null }
        do {
            return try JSONDecoder().decode(JSONValue.self, from: data)
        } catch {
            throw ComfyError.decoding(String(data: data.prefix(200), encoding: .utf8) ?? "unreadable body")
        }
    }

    private static func check(_ response: URLResponse, body: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            if let rejection = PromptRejection.parse(body) {
                throw ComfyError.validation(rejection)
            }
            let text = String(data: body.prefix(300), encoding: .utf8)
            throw ComfyError.httpStatus(http.statusCode, text)
        }
    }
}

extension URLSession {
    /// Short timeouts: a LAN box either answers immediately or isn't there.
    static let comfy: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 60
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()
}
