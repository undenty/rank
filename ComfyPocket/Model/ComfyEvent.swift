import Foundation

/// A message from ComfyUI's `/ws` stream, normalised across server versions.
enum ComfyEvent: Sendable {
    /// How many prompts are left in the queue, including the running one.
    case status(queueRemaining: Int)
    case executionStart(promptID: String?)
    /// `node == nil` means the prompt finished.
    case executing(node: String?, promptID: String?)
    case progress(value: Int, max: Int, node: String?, promptID: String?)
    case executed(node: String, promptID: String?, images: [ImageRef])
    case cached(nodes: [String], promptID: String?)
    case executionError(ExecutionFailure)
    case interrupted(promptID: String?)
    case success(promptID: String?)
    /// A live sampler preview frame (JPEG/PNG/WebP bytes).
    case preview(Data)
    case other(String)
}

struct ExecutionFailure: Hashable, Sendable {
    var promptID: String?
    var nodeID: String?
    var nodeType: String?
    var message: String
    var traceback: String?

    var headline: String {
        if let nodeType, let nodeID {
            return "\(nodeType) (node \(nodeID)) failed"
        }
        return "Execution failed"
    }
}

extension ComfyEvent {
    /// Decodes a `{"type": …, "data": {…}}` text frame.
    static func decode(text: String) -> ComfyEvent? {
        guard let data = text.data(using: .utf8),
              let root = try? JSONDecoder().decode(JSONValue.self, from: data),
              let type = root["type"]?.stringValue else { return nil }
        let payload = root["data"]
        let promptID = payload?["prompt_id"]?.stringValue

        switch type {
        case "status":
            let remaining = payload?["status", "exec_info", "queue_remaining"]?.intValue
                ?? payload?["exec_info", "queue_remaining"]?.intValue
                ?? 0
            return .status(queueRemaining: remaining)

        case "execution_start":
            return .executionStart(promptID: promptID)

        case "executing":
            return .executing(node: payload?["node"]?.stringValue, promptID: promptID)

        case "progress":
            return .progress(
                value: payload?["value"]?.intValue ?? 0,
                max: payload?["max"]?.intValue ?? 0,
                node: payload?["node"]?.stringValue,
                promptID: promptID
            )

        case "progress_state":
            // Newer servers batch per-node progress. Collapse to whichever node
            // is actually running so the UI stays a single bar.
            guard let nodes = payload?["nodes"]?.objectValue else { return .other(type) }
            let active = nodes.first { entry in
                entry.value["state"]?.stringValue == "running"
            } ?? nodes.first { entry in
                let value = entry.value["value"]?.doubleValue ?? 0
                let max = entry.value["max"]?.doubleValue ?? 0
                return max > 0 && value < max
            }
            guard let active else { return .other(type) }
            return .progress(
                value: active.value["value"]?.intValue ?? 0,
                max: active.value["max"]?.intValue ?? 0,
                node: active.value["display_node_id"]?.stringValue ?? active.key,
                promptID: promptID
            )

        case "executed":
            let node = payload?["node"]?.stringValue ?? ""
            var images: [ImageRef] = []
            for key in ["images", "gifs"] {
                for candidate in payload?["output", key]?.arrayValue ?? [] {
                    if let ref = ImageRef.parse(candidate) { images.append(ref) }
                }
            }
            return .executed(node: node, promptID: promptID, images: images)

        case "execution_cached":
            let nodes = (payload?["nodes"]?.arrayValue ?? []).map(\.displayText)
            return .cached(nodes: nodes, promptID: promptID)

        case "execution_error":
            return .executionError(
                ExecutionFailure(
                    promptID: promptID,
                    nodeID: payload?["node_id"]?.displayText,
                    nodeType: payload?["node_type"]?.stringValue,
                    message: payload?["exception_message"]?.stringValue ?? "Unknown error",
                    traceback: (payload?["traceback"]?.arrayValue?.map(\.displayText))?
                        .joined(separator: "\n")
                        ?? payload?["traceback"]?.stringValue
                )
            )

        case "execution_interrupted":
            return .interrupted(promptID: promptID)

        case "execution_success":
            return .success(promptID: promptID)

        default:
            return .other(type)
        }
    }

    /// Extracts image bytes from a binary preview frame.
    ///
    /// The frame is prefixed with a small binary header whose layout has
    /// changed across ComfyUI releases, so instead of trusting the header we
    /// scan the first bytes for an image signature — that works for every
    /// variant, including the metadata-carrying frames.
    static func decodePreview(binary: Data) -> Data? {
        let signatures: [[UInt8]] = [
            [0xFF, 0xD8, 0xFF],             // JPEG
            [0x89, 0x50, 0x4E, 0x47],       // PNG
            [0x52, 0x49, 0x46, 0x46]        // RIFF (WebP)
        ]
        let searchWindow = min(binary.count, 512)
        guard searchWindow > 4 else { return nil }
        let bytes = [UInt8](binary.prefix(searchWindow))

        for offset in 0..<(searchWindow - 4) {
            for signature in signatures where offset + signature.count <= searchWindow {
                if Array(bytes[offset..<(offset + signature.count)]) == signature {
                    return binary.subdata(in: (binary.startIndex + offset)..<binary.endIndex)
                }
            }
        }
        return nil
    }
}
