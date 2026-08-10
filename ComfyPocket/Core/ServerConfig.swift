import Foundation

/// Where the ComfyUI instance lives. Deliberately minimal: a LAN host and a
/// port, which is how ComfyUI is reachable on a home network.
struct ServerConfig: Codable, Hashable, Sendable {
    var host: String
    var port: Int
    var useTLS: Bool

    static let empty = ServerConfig(host: "", port: 8188, useTLS: false)
    static let placeholder = ServerConfig(host: "192.168.1.10", port: 8188, useTLS: false)

    var isConfigured: Bool {
        !normalizedHost.isEmpty && (1...65535).contains(port)
    }

    /// Accepts sloppy input — `http://192.168.1.10:8188/`, `comfy.local`, a
    /// bare IP — and reduces it to a hostname we can build URLs from.
    var normalizedHost: String {
        var value = host.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://", "wss://", "ws://"] {
            if value.lowercased().hasPrefix(prefix) {
                value = String(value.dropFirst(prefix.count))
                break
            }
        }
        if let slash = value.firstIndex(of: "/") {
            value = String(value[value.startIndex..<slash])
        }
        // Strip a trailing :port that the user pasted along with the host.
        // IPv6 literals keep their brackets and colons.
        if !value.hasPrefix("["), let colon = value.lastIndex(of: ":"),
           value.filter({ $0 == ":" }).count == 1,
           Int(value[value.index(after: colon)...]) != nil {
            value = String(value[value.startIndex..<colon])
        }
        return value
    }

    /// A host+port the user pasted together, so "10.0.0.5:8189" fills in both
    /// fields instead of silently dropping the port.
    var portFromHostField: Int? {
        let value = host.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")
        guard !value.hasPrefix("["), value.filter({ $0 == ":" }).count == 1,
              let colon = value.lastIndex(of: ":") else { return nil }
        let tail = value[value.index(after: colon)...].prefix(while: \.isNumber)
        return Int(tail)
    }

    /// Builds an endpoint URL. Assembled from components rather than by
    /// appending path strings, so a leading slash never turns into `//path`.
    func url(path: String, query: [URLQueryItem] = [], webSocket: Bool = false) -> URL? {
        guard isConfigured else { return nil }
        var components = URLComponents()
        components.scheme = webSocket
            ? (useTLS ? "wss" : "ws")
            : (useTLS ? "https" : "http")
        components.host = normalizedHost
        components.port = port
        components.path = path.hasPrefix("/") ? path : "/" + path
        if !query.isEmpty { components.queryItems = query }
        return components.url
    }

    var displayName: String {
        isConfigured ? "\(normalizedHost):\(port)" : "Not configured"
    }
}
