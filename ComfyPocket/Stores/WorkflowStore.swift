import Foundation
import Observation

/// Persists imported workflows as a single JSON file in Application Support.
@MainActor
@Observable
final class WorkflowStore {
    private(set) var workflows: [StoredWorkflow] = []
    var lastImportError: String?

    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? WorkflowStore.defaultFileURL()
        load()
    }

    private static func defaultFileURL() -> URL {
        let base = (try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("workflows.json")
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([StoredWorkflow].self, from: data)
        else {
            workflows = []
            return
        }
        workflows = decoded.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Dragging a slider fires dozens of updates a second; coalesce them so the
    /// disk write happens once the user settles.
    private func save() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.writeNow()
        }
    }

    func writeNow() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        guard let data = try? encoder.encode(workflows) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: Mutations

    func workflow(id: UUID) -> StoredWorkflow? {
        workflows.first { $0.id == id }
    }

    func update(_ workflow: StoredWorkflow) {
        guard let index = workflows.firstIndex(where: { $0.id == workflow.id }) else { return }
        workflows[index] = workflow
        save()
    }

    func add(_ workflow: StoredWorkflow) {
        workflows.insert(workflow, at: 0)
        save()
    }

    func delete(atOffsets offsets: IndexSet) {
        workflows.remove(atOffsets: offsets)
        save()
    }

    func delete(id: UUID) {
        workflows.removeAll { $0.id == id }
        save()
    }

    func duplicate(_ workflow: StoredWorkflow) {
        var copy = workflow
        copy.id = UUID()
        copy.name = "\(workflow.name) copy"
        copy.updatedAt = .now
        add(copy)
    }

    func rename(id: UUID, to name: String) {
        guard let index = workflows.firstIndex(where: { $0.id == id }) else { return }
        workflows[index].name = name
        workflows[index].updatedAt = .now
        save()
    }

    // MARK: Import

    /// Imports from a document picker URL, handling the security scope dance.
    @discardableResult
    func importWorkflow(from url: URL) -> Bool {
        let needsScope = url.startAccessingSecurityScopedResource()
        defer { if needsScope { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let name = url.deletingPathExtension().lastPathComponent
            try importWorkflow(data: data, name: name.isEmpty ? "Workflow" : name)
            return true
        } catch {
            lastImportError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func importWorkflow(data: Data, name: String) throws {
        let workflow = try StoredWorkflow.imported(from: data, name: uniqueName(name))
        add(workflow)
        lastImportError = nil
    }

    /// Imports pasted JSON text, which is often quicker than moving a file onto
    /// the phone.
    @discardableResult
    func importWorkflow(text: String, name: String) -> Bool {
        guard let data = text.data(using: .utf8) else {
            lastImportError = "Couldn't read that text."
            return false
        }
        do {
            try importWorkflow(data: data, name: name)
            return true
        } catch {
            lastImportError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// Re-imports the graph behind a history entry, so a good result found in
    /// the gallery can become a starting point.
    func importFromHistory(_ entry: HistoryEntry) {
        guard !entry.graph.isEmpty else { return }
        add(StoredWorkflow(name: uniqueName("Run \(entry.number)"), graph: entry.graph))
    }

    func addSample() {
        add(StoredWorkflow(name: uniqueName("Text to Image"), graph: SampleWorkflow.textToImage))
    }

    private func uniqueName(_ proposed: String) -> String {
        let existing = Set(workflows.map(\.name))
        guard existing.contains(proposed) else { return proposed }
        var index = 2
        while existing.contains("\(proposed) \(index)") { index += 1 }
        return "\(proposed) \(index)"
    }
}
