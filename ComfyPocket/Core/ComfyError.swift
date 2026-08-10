import Foundation

enum ComfyError: LocalizedError {
    case notConfigured
    case badURL
    case transport(String)
    case httpStatus(Int, String?)
    case decoding(String)
    /// `/prompt` rejected the graph before queueing it.
    case validation(PromptRejection)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "No server configured. Add your ComfyUI address in Server."
        case .badURL:
            return "That host and port don't form a valid address."
        case .transport(let message):
            return message
        case .httpStatus(let code, let body):
            if let body, !body.isEmpty {
                return "Server returned HTTP \(code): \(body)"
            }
            return "Server returned HTTP \(code)."
        case .decoding(let message):
            return "Unexpected response from ComfyUI: \(message)"
        case .validation(let rejection):
            return rejection.summary
        }
    }

    /// Turns a URLSession failure into something worth showing a human.
    static func from(_ error: Error) -> ComfyError {
        if let error = error as? ComfyError { return error }
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else {
            return .transport(error.localizedDescription)
        }
        switch nsError.code {
        case NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost:
            return .transport("Can't reach that address. Is ComfyUI running, and did you start it with --listen?")
        case NSURLErrorTimedOut:
            return .transport("The server didn't respond in time.")
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
            return .transport("Network unavailable. Check that you're on the same Wi-Fi as the server.")
        case NSURLErrorAppTransportSecurityRequiresSecureConnection:
            return .transport("iOS blocked the plain-HTTP connection.")
        default:
            return .transport(nsError.localizedDescription)
        }
    }
}

/// The structured error ComfyUI returns when a graph fails validation.
struct PromptRejection: Hashable, Sendable {
    struct NodeIssue: Hashable, Identifiable, Sendable {
        var nodeID: String
        var nodeType: String?
        var messages: [String]
        var id: String { nodeID }
    }

    var message: String
    var details: String?
    var nodeIssues: [NodeIssue]

    var summary: String {
        var text = message
        if let details, !details.isEmpty, details != message {
            text += " — \(details)"
        }
        return text
    }

    /// `/prompt` 400 bodies look like:
    /// `{"error": {"type", "message", "details"}, "node_errors": {"3": {"class_type", "errors":[{"message","details"}]}}}`
    static func parse(_ data: Data) -> PromptRejection? {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data),
              let object = root.objectValue,
              object["error"] != nil || object["node_errors"] != nil else { return nil }

        let message = root["error", "message"]?.stringValue ?? "The server rejected this workflow."
        let details = root["error", "details"]?.stringValue

        var issues: [NodeIssue] = []
        if let nodeErrors = root["node_errors"]?.objectValue {
            for (nodeID, payload) in nodeErrors {
                let classType = payload["class_type"]?.stringValue
                let messages = (payload["errors"]?.arrayValue ?? []).compactMap { entry -> String? in
                    let text = entry["message"]?.stringValue
                    let extra = entry["details"]?.stringValue
                    switch (text, extra) {
                    case let (text?, extra?) where !extra.isEmpty: return "\(text): \(extra)"
                    case let (text?, _): return text
                    default: return nil
                    }
                }
                issues.append(NodeIssue(nodeID: nodeID, nodeType: classType, messages: messages))
            }
        }
        issues.sort { $0.nodeID.localizedStandardCompare($1.nodeID) == .orderedAscending }
        return PromptRejection(message: message, details: details, nodeIssues: issues)
    }
}
