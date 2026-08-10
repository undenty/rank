import SwiftUI

/// Every editable input on one node, typed by the server's schema.
struct NodeEditorView: View {
    @Environment(WorkflowStore.self) private var store
    @Environment(ServerStore.self) private var server

    let workflowID: UUID
    let nodeID: String

    var body: some View {
        Group {
            if let workflow = store.workflow(id: workflowID),
               let node = workflow.node(withID: nodeID) {
                form(workflow: workflow, node: node)
            } else {
                EmptyStateView(
                    title: "Node not found",
                    message: "This node is no longer part of the workflow.",
                    systemImage: "cube.transparent"
                )
            }
        }
    }

    private func form(workflow: StoredWorkflow, node: GraphNode) -> some View {
        let schema = server.schema(for: node.classType)
        return Form {
            Section {
                ForEach(orderedWidgets(node: node, schema: schema), id: \.self) { name in
                    if let value = node.inputs[name] {
                        let ref = InputRef(nodeID: node.id, name: name)
                        InputControlView(
                            spec: spec(for: name, value: value, schema: schema),
                            value: value,
                            isPinned: workflow.isPinned(ref),
                            onChange: { newValue in
                                var updated = workflow
                                updated.setValue(newValue, at: ref)
                                store.update(updated)
                            },
                            onTogglePin: {
                                var updated = workflow
                                updated.togglePin(ref)
                                store.update(updated)
                            }
                        )
                    }
                }
            } header: {
                Text("Inputs")
            } footer: {
                if let tip = schema?.summary, !tip.isEmpty {
                    Text(tip)
                }
            }

            if !node.linkedInputNames.isEmpty {
                Section {
                    ForEach(node.linkedInputNames, id: \.self) { name in
                        LabeledContent(name.replacingOccurrences(of: "_", with: " ").capitalizedFirst) {
                            Text(linkDescription(node.inputs[name], in: workflow))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Connections")
                } footer: {
                    Text("Wiring is read-only here — rewire on the desktop and re-export.")
                }
            }

            Section("Node") {
                LabeledContent("Type", value: node.classType)
                LabeledContent("ID", value: node.id)
                if let category = schema?.category, !category.isEmpty {
                    LabeledContent("Category", value: category)
                }
            }
        }
        .navigationTitle(node.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Server order first (seed, steps, cfg…), then anything the schema didn't
    /// mention — usually inputs from a custom node the server has since dropped.
    private func orderedWidgets(node: GraphNode, schema: NodeSchema?) -> [String] {
        guard let schema else { return node.widgetInputNames }
        let widgets = Set(node.widgetInputNames)
        let ordered = schema.orderedInputNames.filter(widgets.contains)
        let extras = node.widgetInputNames.filter { !ordered.contains($0) }
        return ordered + extras
    }

    private func spec(for name: String, value: JSONValue, schema: NodeSchema?) -> InputSpec {
        if let spec = schema?.spec(for: name), spec.kind.isEditable {
            return spec
        }
        return InputSpec(
            name: name,
            kind: .inferred(from: value, name: name),
            isRequired: true,
            defaultValue: nil,
            tooltip: nil
        )
    }

    /// "from Checkpoint (#4) · output 1"
    private func linkDescription(_ value: JSONValue?, in workflow: StoredWorkflow) -> String {
        guard let fields = value?.arrayValue, fields.count == 2 else { return "—" }
        let sourceID = fields[0].stringValue ?? fields[0].displayText
        let slot = fields[1].intValue ?? 0
        let title = workflow.node(withID: sourceID)?.title ?? "Node"
        return "\(title) (#\(sourceID)) · output \(slot)"
    }
}
