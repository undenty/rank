import Foundation

/// A workflow exported from the ComfyUI web UI via **Export (API Format)**.
///
/// The graph is stored exactly as it arrived: a dictionary of node ID to node
/// object. We only ever rewrite the leaf values the user edits.
struct StoredWorkflow: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var updatedAt: Date
    var graph: [String: JSONValue]
    /// Re-roll every `seed`/`noise_seed` widget on each run, mirroring the web
    /// UI's "randomize" control-after-generate default.
    var randomizeSeeds: Bool
    /// Inputs surfaced on the run screen so the knobs you actually turn are one
    /// tap away instead of buried in a node.
    var pinned: [InputRef]

    init(
        id: UUID = UUID(),
        name: String,
        graph: [String: JSONValue],
        randomizeSeeds: Bool = true,
        pinned: [InputRef] = [],
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.graph = graph
        self.randomizeSeeds = randomizeSeeds
        self.pinned = pinned
        self.updatedAt = updatedAt
    }
}

/// Points at one editable widget on one node.
struct InputRef: Codable, Hashable, Identifiable, Sendable {
    var nodeID: String
    var name: String
    var id: String { "\(nodeID)/\(name)" }
}

/// A read-only view of a single node in the graph.
struct GraphNode: Identifiable, Hashable, Sendable {
    var id: String
    var classType: String
    /// The title the user gave the node in the web UI, if any.
    var customTitle: String?
    var inputs: [String: JSONValue]

    var title: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        return classType
    }

    /// Inputs the user can actually change — everything that isn't a wire from
    /// another node.
    var widgetInputNames: [String] {
        inputs.filter { !StoredWorkflow.isLink($0.value) }.keys.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    var linkedInputNames: [String] {
        inputs.filter { StoredWorkflow.isLink($0.value) }.keys.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }
}

// MARK: - Graph access

extension StoredWorkflow {
    /// `[nodeID, outputSlot]` — a wire, not a value the user can type into.
    static func isLink(_ value: JSONValue) -> Bool {
        guard case .array(let elements) = value, elements.count == 2 else { return false }
        let sourceIsNodeID: Bool
        switch elements[0] {
        case .string, .int: sourceIsNodeID = true
        default: sourceIsNodeID = false
        }
        let slotIsIndex: Bool
        switch elements[1] {
        case .int, .double: slotIsIndex = true
        default: slotIsIndex = false
        }
        return sourceIsNodeID && slotIsIndex
    }

    /// Node IDs in a stable, human order. ComfyUI numbers nodes, so sort
    /// numerically where possible rather than lexically ("10" after "9").
    var nodeIDs: [String] {
        graph.keys.sorted { lhs, rhs in
            switch (Int(lhs), Int(rhs)) {
            case let (l?, r?): return l < r
            default: return lhs.localizedStandardCompare(rhs) == .orderedAscending
            }
        }
    }

    var nodes: [GraphNode] {
        nodeIDs.compactMap(node(withID:))
    }

    /// Nodes with at least one editable widget — the only ones worth showing on
    /// a phone. Reroutes and pure plumbing drop out.
    var configurableNodes: [GraphNode] {
        nodes.filter { !$0.widgetInputNames.isEmpty }
    }

    var nodeCount: Int { graph.count }

    func node(withID id: String) -> GraphNode? {
        guard let raw = graph[id]?.objectValue else { return nil }
        guard let classType = raw["class_type"]?.stringValue else { return nil }
        return GraphNode(
            id: id,
            classType: classType,
            customTitle: raw["_meta"]?["title"]?.stringValue,
            inputs: raw["inputs"]?.objectValue ?? [:]
        )
    }

    func value(at ref: InputRef) -> JSONValue? {
        graph[ref.nodeID]?["inputs"]?[ref.name]
    }

    mutating func setValue(_ value: JSONValue, at ref: InputRef) {
        guard var node = graph[ref.nodeID]?.objectValue else { return }
        var inputs = node["inputs"]?.objectValue ?? [:]
        inputs[ref.name] = value
        node["inputs"] = .object(inputs)
        graph[ref.nodeID] = .object(node)
        updatedAt = .now
    }

    mutating func togglePin(_ ref: InputRef) {
        if let index = pinned.firstIndex(of: ref) {
            pinned.remove(at: index)
        } else {
            pinned.append(ref)
        }
        updatedAt = .now
    }

    func isPinned(_ ref: InputRef) -> Bool { pinned.contains(ref) }

    /// Every int widget that looks like a noise seed.
    var seedRefs: [InputRef] {
        var refs: [InputRef] = []
        for node in nodes {
            for name in node.widgetInputNames where Self.isSeedName(name) {
                if node.inputs[name]?.intValue != nil {
                    refs.append(InputRef(nodeID: node.id, name: name))
                }
            }
        }
        return refs
    }

    static func isSeedName(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return lowered == "seed" || lowered == "noise_seed" || lowered.hasSuffix("_seed")
    }

    /// A fresh copy with every seed re-rolled. ComfyUI's own range.
    func withRandomizedSeeds() -> StoredWorkflow {
        var copy = self
        for ref in seedRefs {
            copy.setValue(.int(Int.random(in: 0...0xFFFF_FFFF_FFFF)), at: ref)
        }
        return copy
    }

    /// The prompt text most likely to describe this run, for run history rows.
    var summaryPrompt: String? {
        let candidates = nodes.flatMap { node in
            node.widgetInputNames.compactMap { name -> (Int, String)? in
                guard let text = node.inputs[name]?.stringValue,
                      text.count > 3, text.contains(" ") else { return nil }
                // Prefer a node titled/typed like a positive prompt.
                let isTextEncode = node.classType.lowercased().contains("textencode")
                let priority = isTextEncode ? 0 : 1
                return (priority, text)
            }
        }
        return candidates.min { $0.0 < $1.0 }?.1
    }
}

// MARK: - Import

enum WorkflowImportError: LocalizedError {
    case notJSON
    case uiFormat
    case notAGraph

    var errorDescription: String? {
        switch self {
        case .notJSON:
            return "That file isn't valid JSON."
        case .uiFormat:
            return "This is a web-UI workflow, not an API workflow. In ComfyUI open the workflow menu and choose Export (API Format), then import that file."
        case .notAGraph:
            return "No ComfyUI nodes found in that file."
        }
    }
}

extension StoredWorkflow {
    /// Parses an exported file, rejecting the web-UI format with an actionable
    /// message rather than a decode failure.
    static func imported(from data: Data, name: String) throws -> StoredWorkflow {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            throw WorkflowImportError.notJSON
        }
        guard var object = root.objectValue else {
            throw WorkflowImportError.notJSON
        }

        // Some exports wrap the graph, e.g. {"prompt": {...}} from /history.
        if let inner = object["prompt"]?.objectValue, inner.values.contains(where: isNodeObject) {
            object = inner
        }

        if object["nodes"]?.arrayValue != nil && object["links"] != nil {
            throw WorkflowImportError.uiFormat
        }

        let graph = object.filter { isNodeObject($0.value) }
        guard !graph.isEmpty else {
            throw WorkflowImportError.notAGraph
        }
        return StoredWorkflow(name: name, graph: graph)
    }

    private static func isNodeObject(_ value: JSONValue) -> Bool {
        value.objectValue?["class_type"]?.stringValue != nil
    }
}
