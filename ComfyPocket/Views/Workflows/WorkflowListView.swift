import SwiftUI
import UniformTypeIdentifiers

struct WorkflowListView: View {
    @Environment(WorkflowStore.self) private var store
    @Environment(ServerStore.self) private var server
    @Environment(RunMonitor.self) private var monitor

    @State private var isImporting = false
    @State private var isPasting = false
    @State private var renaming: StoredWorkflow?
    @State private var importAlert: String?

    var body: some View {
        NavigationStack {
            Group {
                if store.workflows.isEmpty {
                    EmptyStateView(
                        title: "No workflows yet",
                        message: "In ComfyUI, open the workflow menu and choose Export (API Format), then bring that file here. Or start from the built-in text-to-image graph.",
                        systemImage: "square.stack.3d.up.slash",
                        action: ("Add sample workflow", { store.addSample() })
                    )
                } else {
                    list
                }
            }
            .navigationTitle("Workflows")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionPill(state: monitor.socketState, address: server.config.displayName)
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Import API JSON…", systemImage: "square.and.arrow.down") {
                            isImporting = true
                        }
                        Button("Paste JSON…", systemImage: "doc.on.clipboard") {
                            isPasting = true
                        }
                        Button("Add sample workflow", systemImage: "sparkles") {
                            store.addSample()
                        }
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                }
            }
            .fileImporter(
                isPresented: $isImporting,
                allowedContentTypes: [.json, .item],
                allowsMultipleSelection: true
            ) { result in
                handleImport(result)
            }
            .sheet(isPresented: $isPasting) {
                PasteWorkflowView()
            }
            .sheet(item: $renaming) { workflow in
                RenameWorkflowView(workflow: workflow)
            }
            .alert(
                "Couldn't import",
                isPresented: Binding(get: { importAlert != nil }, set: { if !$0 { importAlert = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importAlert ?? "")
            }
        }
    }

    private var list: some View {
        List {
            ForEach(store.workflows) { workflow in
                NavigationLink(value: workflow.id) {
                    WorkflowRow(workflow: workflow)
                }
                .contextMenu {
                    Button("Rename", systemImage: "pencil") { renaming = workflow }
                    Button("Duplicate", systemImage: "plus.square.on.square") {
                        store.duplicate(workflow)
                    }
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        store.delete(id: workflow.id)
                    }
                }
            }
            .onDelete { store.delete(atOffsets: $0) }
        }
        .navigationDestination(for: UUID.self) { id in
            WorkflowDetailView(workflowID: id)
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            for url in urls where !store.importWorkflow(from: url) {
                importAlert = store.lastImportError
            }
        case .failure(let error):
            importAlert = error.localizedDescription
        }
    }
}

private struct WorkflowRow: View {
    let workflow: StoredWorkflow

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(workflow.name)
                .font(.headline)
                .lineLimit(1)
            if let prompt = workflow.summaryPrompt {
                Text(prompt)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            HStack(spacing: 10) {
                Label("\(workflow.nodeCount)", systemImage: "cube")
                if !workflow.pinned.isEmpty {
                    Label("\(workflow.pinned.count)", systemImage: "pin")
                }
                Text(workflow.updatedAt, style: .relative) + Text(" ago")
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
}

/// Pasting is usually faster than getting a file onto the phone.
private struct PasteWorkflowView: View {
    @Environment(WorkflowStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = "Pasted workflow"
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Name", text: $name)
                }
                Section("API-format JSON") {
                    TextEditor(text: $text)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(minHeight: 220)
                }
                if let error {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            }
            .navigationTitle("Paste workflow")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") {
                        if store.importWorkflow(text: text, name: name.isEmpty ? "Pasted workflow" : name) {
                            dismiss()
                        } else {
                            error = store.lastImportError
                        }
                    }
                    .disabled(text.isEmpty)
                }
            }
        }
    }
}

private struct RenameWorkflowView: View {
    @Environment(WorkflowStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let workflow: StoredWorkflow
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
            }
            .navigationTitle("Rename")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.rename(id: workflow.id, to: name)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { name = workflow.name }
        }
    }
}
