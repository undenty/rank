import Foundation

// MARK: - System stats

struct SystemStats: Hashable, Sendable {
    struct Device: Hashable, Identifiable, Sendable {
        var name: String
        var type: String
        var index: Int
        var vramTotal: Int64?
        var vramFree: Int64?
        var torchVRAMTotal: Int64?
        var torchVRAMFree: Int64?
        /// Multi-GPU boxes report the same name twice, so key on the index.
        var id: String { "\(index)-\(name)" }

        var vramUsedFraction: Double? {
            guard let vramTotal, vramTotal > 0, let vramFree else { return nil }
            return Double(vramTotal - vramFree) / Double(vramTotal)
        }
    }

    var os: String?
    var comfyVersion: String?
    var pythonVersion: String?
    var ramTotal: Int64?
    var ramFree: Int64?
    var devices: [Device]

    var ramUsedFraction: Double? {
        guard let ramTotal, ramTotal > 0, let ramFree else { return nil }
        return Double(ramTotal - ramFree) / Double(ramTotal)
    }

    static func parse(_ root: JSONValue) -> SystemStats {
        let system = root["system"]
        let devices = (root["devices"]?.arrayValue ?? []).enumerated().map { offset, entry in
            Device(
                name: entry["name"]?.stringValue ?? "Device",
                type: entry["type"]?.stringValue ?? "",
                index: entry["index"]?.intValue ?? offset,
                vramTotal: entry["vram_total"]?.intValue.map(Int64.init),
                vramFree: entry["vram_free"]?.intValue.map(Int64.init),
                torchVRAMTotal: entry["torch_vram_total"]?.intValue.map(Int64.init),
                torchVRAMFree: entry["torch_vram_free"]?.intValue.map(Int64.init)
            )
        }
        return SystemStats(
            os: system?["os"]?.stringValue,
            comfyVersion: system?["comfyui_version"]?.stringValue,
            pythonVersion: system?["python_version"]?.stringValue?
                .components(separatedBy: " ").first,
            ramTotal: system?["ram_total"]?.intValue.map(Int64.init),
            ramFree: system?["ram_free"]?.intValue.map(Int64.init),
            devices: devices
        )
    }
}

// MARK: - Images

/// Identifies a file in ComfyUI's output/temp/input directories.
struct ImageRef: Hashable, Identifiable, Sendable, Codable {
    var filename: String
    var subfolder: String
    var type: String

    var id: String { "\(type)/\(subfolder)/\(filename)" }

    static func parse(_ value: JSONValue) -> ImageRef? {
        guard let filename = value["filename"]?.stringValue else { return nil }
        return ImageRef(
            filename: filename,
            subfolder: value["subfolder"]?.stringValue ?? "",
            type: value["type"]?.stringValue ?? "output"
        )
    }

    /// Images that only exist for the duration of a run aren't worth keeping in
    /// the gallery.
    var isTemporary: Bool { type == "temp" }
}

// MARK: - Queue

struct QueueItem: Hashable, Identifiable, Sendable {
    var number: Int
    var promptID: String
    var nodeCount: Int
    /// Best-effort description pulled out of the queued graph.
    var caption: String?
    var id: String { promptID }
}

struct QueueSnapshot: Hashable, Sendable {
    var running: [QueueItem] = []
    var pending: [QueueItem] = []

    var total: Int { running.count + pending.count }
    var isEmpty: Bool { total == 0 }

    static let empty = QueueSnapshot()

    static func parse(_ root: JSONValue) -> QueueSnapshot {
        QueueSnapshot(
            running: parseList(root["queue_running"]),
            pending: parseList(root["queue_pending"]).sorted { $0.number < $1.number }
        )
    }

    /// Entries are positional arrays: `[number, prompt_id, prompt, extra_data, outputs]`.
    private static func parseList(_ value: JSONValue?) -> [QueueItem] {
        (value?.arrayValue ?? []).compactMap { entry in
            guard let fields = entry.arrayValue, fields.count >= 3,
                  let promptID = fields[1].stringValue else { return nil }
            let graph = fields[2].objectValue ?? [:]
            return QueueItem(
                number: fields[0].intValue ?? 0,
                promptID: promptID,
                nodeCount: graph.count,
                caption: caption(from: graph)
            )
        }
    }

    /// Pulls the longest positive-prompt-looking string out of a queued graph so
    /// the queue rows say something more useful than a UUID.
    static func caption(from graph: [String: JSONValue]) -> String? {
        var best: String?
        for (_, node) in graph {
            guard let classType = node["class_type"]?.stringValue,
                  classType.lowercased().contains("textencode"),
                  let inputs = node["inputs"]?.objectValue else { continue }
            for (_, value) in inputs {
                guard let text = value.stringValue, text.count > 3 else { continue }
                if best == nil || text.count > (best?.count ?? 0) { best = text }
            }
        }
        return best
    }
}

// MARK: - History

struct HistoryEntry: Hashable, Identifiable, Sendable {
    var promptID: String
    var number: Int
    var images: [ImageRef]
    var statusText: String
    var succeeded: Bool
    var caption: String?
    /// The API-format graph that produced this run, so it can be re-imported.
    var graph: [String: JSONValue]
    var id: String { promptID }

    static func parse(_ root: JSONValue) -> [HistoryEntry] {
        guard let object = root.objectValue else { return [] }
        var entries: [HistoryEntry] = []
        for (promptID, payload) in object {
            let promptFields = payload["prompt"]?.arrayValue ?? []
            let number = promptFields.first?.intValue ?? 0
            let graph = promptFields.count > 2 ? (promptFields[2].objectValue ?? [:]) : [:]

            var images: [ImageRef] = []
            for (_, nodeOutput) in payload["outputs"]?.objectValue ?? [:] {
                for key in ["images", "gifs"] {
                    for candidate in nodeOutput[key]?.arrayValue ?? [] {
                        if let ref = ImageRef.parse(candidate), !ref.isTemporary {
                            images.append(ref)
                        }
                    }
                }
            }

            let statusText = payload["status", "status_str"]?.stringValue ?? "unknown"
            entries.append(
                HistoryEntry(
                    promptID: promptID,
                    number: number,
                    images: images,
                    statusText: statusText,
                    succeeded: statusText == "success",
                    caption: QueueSnapshot.caption(from: graph),
                    graph: graph
                )
            )
        }
        // History arrives as an unordered map; the queue number is the clock.
        return entries.sorted { $0.number > $1.number }
    }
}

// MARK: - Prompt submission

struct PromptAccepted: Hashable, Sendable {
    var promptID: String
    var number: Int

    static func parse(_ root: JSONValue) -> PromptAccepted? {
        guard let promptID = root["prompt_id"]?.stringValue else { return nil }
        return PromptAccepted(promptID: promptID, number: root["number"]?.intValue ?? 0)
    }
}

/// Request body for `POST /prompt`.
struct PromptRequest: Encodable {
    var prompt: [String: JSONValue]
    var client_id: String
}

// MARK: - Formatting helpers

enum ByteFormat {
    static func string(_ bytes: Int64?) -> String {
        guard let bytes else { return "—" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
    }
}
