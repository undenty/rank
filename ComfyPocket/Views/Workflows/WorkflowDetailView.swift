import SwiftUI

/// One workflow: pinned quick controls, the node list, and the Run button.
struct WorkflowDetailView: View {
    @Environment(WorkflowStore.self) private var store
    @Environment(ServerStore.self) private var server
    @Environment(RunMonitor.self) private var monitor

    let workflowID: UUID
    @State private var searchText = ""
    @State private var showRunError = false

    var body: some View {
        Group {
            if let workflow = store.workflow(id: workflowID) {
                content(workflow)
            } else {
                EmptyStateView(
                    title: "Workflow removed",
                    message: "This workflow is no longer on the device.",
                    systemImage: "questionmark.folder"
                )
            }
        }
    }

    private func content(_ workflow: StoredWorkflow) -> some View {
        List {
            if let run = activeRun {
                Section("Running now") {
                    RunProgressCard(run: run, preview: monitor.previewImage)
                }
            }

            if !workflow.pinned.isEmpty {
                Section {
                    ForEach(workflow.pinned) { ref in
                        pinnedControl(ref)
                    }
                    .onDelete { offsets in
                        var updated = workflow
                        updated.pinned.remove(atOffsets: offsets)
                        store.update(updated)
                    }
                } header: {
                    Text("Quick controls")
                } footer: {
                    Text("Long-press any input inside a node to pin it here.")
                }
            }

            Section {
                ForEach(filteredNodes(workflow)) { node in
                    NavigationLink {
                        NodeEditorView(workflowID: workflowID, nodeID: node.id)
                    } label: {
                        NodeRow(node: node, schema: server.schema(for: node.classType))
                    }
                }
            } header: {
                Text("Nodes")
            } footer: {
                if server.schemas.isEmpty {
                    Text("Node definitions aren't loaded, so inputs fall back to plain text and number fields. Connect to the server to get sliders, ranges and model lists.")
                }
            }

            Section("Options") {
                Toggle("Randomise seeds each run", isOn: Binding(
                    get: { workflow.randomizeSeeds },
                    set: { newValue in
                        var updated = workflow
                        updated.randomizeSeeds = newValue
                        store.update(updated)
                    }
                ))
                .disabled(workflow.seedRefs.isEmpty)

                LabeledContent("Nodes", value: "\(workflow.nodeCount)")
                LabeledContent("Seeds found", value: "\(workflow.seedRefs.count)")
            }
        }
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Find a node")
        .navigationTitle(workflow.name)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { runBar(workflow) }
        .alert("Couldn't queue this workflow", isPresented: $showRunError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(monitor.lastError ?? "Unknown error")
        }
    }

    // MARK: Pieces

    private var activeRun: RunRecord? {
        guard let run = monitor.activeRun,
              run.workflowName == store.workflow(id: workflowID)?.name else { return nil }
        return run
    }

    private func filteredNodes(_ workflow: StoredWorkflow) -> [GraphNode] {
        let nodes = workflow.configurableNodes
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return nodes }
        return nodes.filter { node in
            node.title.lowercased().contains(query)
                || node.classType.lowercased().contains(query)
                || node.id == query
                || node.widgetInputNames.contains { $0.lowercased().contains(query) }
        }
    }

    @ViewBuilder
    private func pinnedControl(_ ref: InputRef) -> some View {
        if let workflow = store.workflow(id: workflowID),
           let node = workflow.node(withID: ref.nodeID),
           let value = node.inputs[ref.name] {
            InputControlView(
                spec: resolvedSpec(node: node, name: ref.name, value: value),
                value: value,
                caption: node.title,
                onChange: { newValue in
                    var updated = workflow
                    updated.setValue(newValue, at: ref)
                    store.update(updated)
                }
            )
        }
    }

    /// Uses the server's schema when we have it, and infers a control from the
    /// stored value when we don't.
    private func resolvedSpec(node: GraphNode, name: String, value: JSONValue) -> InputSpec {
        if let spec = server.schema(for: node.classType)?.spec(for: name), spec.kind.isEditable {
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

    private func runBar(_ workflow: StoredWorkflow) -> some View {
        VStack(spacing: 8) {
            if let run = monitor.activeRun {
                ProgressView(value: run.overallProgress)
                    .tint(.accentColor)
            }
            HStack(spacing: 12) {
                Button {
                    Task {
                        let ok = await monitor.submit(workflow)
                        showRunError = !ok
                    }
                } label: {
                    HStack {
                        if monitor.isSubmitting {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "play.fill")
                        }
                        Text(monitor.queueRemaining > 0 ? "Queue (\(monitor.queueRemaining) ahead)" : "Run")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(monitor.isSubmitting || !server.config.isConfigured)

                if monitor.activeRun != nil {
                    Button(role: .destructive) {
                        Task { await monitor.interrupt() }
                    } label: {
                        Image(systemName: "stop.fill")
                            .padding(.vertical, 6)
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

// MARK: - Rows

private struct NodeRow: View {
    let node: GraphNode
    let schema: NodeSchema?

    /// A one-line preview of what's set on this node, so scanning the list
    /// answers "what are the steps?" without opening anything.
    private var summary: String {
        let names = orderedWidgetNames.prefix(4)
        return names.compactMap { name in
            guard let value = node.inputs[name] else { return nil }
            let text = value.displayText
            let trimmed = text.count > 22 ? String(text.prefix(22)) + "…" : text
            return "\(name) \(trimmed)"
        }
        .joined(separator: " · ")
    }

    private var orderedWidgetNames: [String] {
        guard let schema else { return node.widgetInputNames }
        let widgets = Set(node.widgetInputNames)
        let ordered = schema.orderedInputNames.filter(widgets.contains)
        let extras = node.widgetInputNames.filter { !ordered.contains($0) }
        return ordered + extras
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(node.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if node.customTitle?.isEmpty == false {
                    Text(schema?.displayName ?? node.classType)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer()
                Text("#\(node.id)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            if !summary.isEmpty {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Compact live status for the run in flight, embedded in the workflow screen.
struct RunProgressCard: View {
    let run: RunRecord
    var preview: Data?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                StatusBadge(text: run.status.label, color: run.status.tint)
                Text(run.currentNodeTitle ?? run.currentNodeID.map { "Node \($0)" } ?? "Preparing…")
                    .font(.subheadline)
                    .lineLimit(1)
                Spacer()
                Text(run.duration.runClock)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ProgressView(value: run.overallProgress)

            if let stepProgress = run.stepProgress {
                HStack {
                    ProgressView(value: stepProgress)
                        .tint(.secondary)
                    Text("\(run.stepValue)/\(run.stepMax)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if let preview {
                LivePreviewImage(data: preview)
                    .frame(maxHeight: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(.vertical, 4)
    }
}
