import Foundation
import Observation

/// The live view of the server: socket state, queue depth, the run in flight,
/// sampler previews, and a rolling event log.
@MainActor
@Observable
final class RunMonitor {
    struct LogLine: Identifiable, Hashable {
        enum Level { case info, good, warning, bad }
        var id = UUID()
        var timestamp = Date()
        var text: String
        var level: Level = .info
    }

    // Live state
    private(set) var socketState: ComfySocket.State = .idle
    private(set) var queueRemaining = 0
    private(set) var activeRun: RunRecord?
    private(set) var recentRuns: [RunRecord] = []
    private(set) var previewImage: Data?
    private(set) var log: [LogLine] = []

    // Snapshots
    private(set) var queue: QueueSnapshot = .empty
    private(set) var history: [HistoryEntry] = []
    private(set) var isLoadingHistory = false
    var lastError: String?

    /// Non-nil while a submission is in flight, to disable the Run button.
    private(set) var isSubmitting = false

    @ObservationIgnored private let socket = ComfySocket()
    @ObservationIgnored private let server: ServerStore
    /// Graph snapshots keyed by prompt, so progress events can name the node
    /// that's running instead of showing a bare ID.
    @ObservationIgnored private var submittedGraphs: [String: StoredWorkflow] = [:]

    var clientID: String { socket.clientID }
    var isConnected: Bool { socketState.isLive }

    init(server: ServerStore) {
        self.server = server
        socket.onEvent = { [weak self] event in self?.handle(event) }
        socket.onStateChange = { [weak self] state in self?.handle(state) }
    }

    // MARK: Connection

    func start() {
        socket.connect(to: server.config)
    }

    func stop() {
        socket.disconnect()
    }

    func reconnect() {
        socket.connect(to: server.config)
        socket.reconnect()
    }

    private func handle(_ state: ComfySocket.State) {
        socketState = state
        switch state {
        case .connected:
            append("Connected to \(server.config.displayName)", level: .good)
            Task { await refreshSnapshots() }
        case .failed(let message):
            append(message, level: .bad)
        case .waitingToRetry(let attempt):
            append("Connection lost — retrying (attempt \(attempt))", level: .warning)
        default:
            break
        }
    }

    // MARK: Events

    private func handle(_ event: ComfyEvent) {
        switch event {
        case .status(let remaining):
            queueRemaining = remaining
            // Someone else's prompt can drain the queue too; keep the list fresh.
            if remaining == 0, activeRun == nil {
                Task { await refreshQueue() }
            }

        case .executionStart(let promptID):
            guard let promptID else { return }
            promote(promptID: promptID)
            mutateActive(promptID) { $0.status = .running; $0.startedAt = Date() }
            append("Started \(shortID(promptID))")

        case .executing(let node, let promptID):
            guard let promptID else { return }
            promote(promptID: promptID)
            if let node {
                mutateActive(promptID) { run in
                    if let previous = run.currentNodeID { run.executedNodes.insert(previous) }
                    run.currentNodeID = node
                    run.currentNodeTitle = self.title(of: node, in: promptID)
                    run.stepValue = 0
                    run.stepMax = 0
                    run.status = .running
                }
            } else {
                finish(promptID: promptID, status: .finished)
            }

        case .progress(let value, let max, let node, let promptID):
            let target = promptID ?? activeRun?.promptID
            guard let target else { return }
            mutateActive(target) { run in
                run.status = .running
                run.stepValue = value
                run.stepMax = max
                if let node, node != run.currentNodeID {
                    if let previous = run.currentNodeID { run.executedNodes.insert(previous) }
                    run.currentNodeID = node
                    run.currentNodeTitle = self.title(of: node, in: target)
                }
            }

        case .executed(let node, let promptID, let images):
            let target = promptID ?? activeRun?.promptID
            guard let target else { return }
            mutateActive(target) { run in
                run.executedNodes.insert(node)
                for image in images where !image.isTemporary {
                    if !run.images.contains(image) { run.images.append(image) }
                }
            }
            if !images.isEmpty {
                previewImage = nil
                append("Produced \(images.count) image\(images.count == 1 ? "" : "s")", level: .good)
            }

        case .cached(let nodes, let promptID):
            guard let promptID else { return }
            mutateActive(promptID) { $0.executedNodes.formUnion(nodes) }
            if !nodes.isEmpty {
                append("Reused \(nodes.count) cached node\(nodes.count == 1 ? "" : "s")")
            }

        case .executionError(let failure):
            let target = failure.promptID ?? activeRun?.promptID
            append("\(failure.headline): \(failure.message)", level: .bad)
            if let target {
                mutateActive(target) { $0.failure = failure }
                finish(promptID: target, status: .failed(failure.message))
            }
            lastError = "\(failure.headline)\n\(failure.message)"

        case .interrupted(let promptID):
            let target = promptID ?? activeRun?.promptID
            append("Interrupted", level: .warning)
            if let target { finish(promptID: target, status: .interrupted) }

        case .success(let promptID):
            let target = promptID ?? activeRun?.promptID
            if let target { finish(promptID: target, status: .finished) }

        case .preview(let data):
            previewImage = data

        case .other:
            break
        }
    }

    // MARK: Run bookkeeping

    /// Makes `promptID` the active run, filing away whatever was active before.
    private func promote(promptID: String) {
        if let current = activeRun, current.promptID == promptID { return }
        if let current = activeRun {
            archive(current)
        }
        if let queued = recentRuns.first(where: { $0.promptID == promptID && !$0.status.isTerminal }) {
            recentRuns.removeAll { $0.promptID == promptID }
            activeRun = queued
        } else {
            activeRun = RunRecord(
                promptID: promptID,
                workflowName: submittedGraphs[promptID]?.name ?? "External run",
                startedAt: Date(),
                totalNodes: submittedGraphs[promptID]?.nodeCount ?? 0
            )
        }
    }

    private func mutateActive(_ promptID: String, _ change: (inout RunRecord) -> Void) {
        if activeRun?.promptID == promptID {
            var run = activeRun!
            change(&run)
            activeRun = run
        } else if let index = recentRuns.firstIndex(where: { $0.promptID == promptID }) {
            change(&recentRuns[index])
        }
    }

    private func finish(promptID: String, status: RunRecord.Status) {
        guard var run = activeRun, run.promptID == promptID else {
            if let index = recentRuns.firstIndex(where: { $0.promptID == promptID }) {
                recentRuns[index].status = status
                recentRuns[index].endedAt = Date()
            }
            return
        }
        if case .finished = status {
            run.executedNodes.formUnion(run.currentNodeID.map { [$0] } ?? [])
        }
        run.status = status
        run.endedAt = Date()
        run.currentNodeID = nil
        run.currentNodeTitle = nil
        run.stepMax = 0
        activeRun = nil
        previewImage = nil
        archive(run)

        switch status {
        case .finished:
            append("Finished \(shortID(promptID)) in \(run.duration.runClock)", level: .good)
            RunNotifier.shared.runFinished(name: run.workflowName, duration: run.duration)
        case .failed(let message):
            RunNotifier.shared.runFailed(name: run.workflowName, message: message)
        default:
            break
        }

        Task {
            // Give the server a beat to write outputs before re-reading history.
            try? await Task.sleep(for: .milliseconds(400))
            await refreshHistory()
            await refreshQueue()
        }
    }

    private func archive(_ run: RunRecord) {
        recentRuns.removeAll { $0.promptID == run.promptID }
        recentRuns.insert(run, at: 0)
        if recentRuns.count > 30 { recentRuns.removeLast(recentRuns.count - 30) }
    }

    private func title(of nodeID: String, in promptID: String) -> String? {
        guard let workflow = submittedGraphs[promptID],
              let node = workflow.node(withID: nodeID) else { return nil }
        if node.customTitle?.isEmpty == false { return node.customTitle }
        return server.schema(for: node.classType)?.displayName ?? node.classType
    }

    private func shortID(_ promptID: String) -> String {
        String(promptID.prefix(8))
    }

    private func append(_ text: String, level: LogLine.Level = .info) {
        log.insert(LogLine(text: text, level: level), at: 0)
        if log.count > 200 { log.removeLast(log.count - 200) }
    }

    func clearLog() { log.removeAll() }

    // MARK: Commands

    /// Queues a workflow, re-rolling seeds first when the workflow asks for it.
    @discardableResult
    func submit(_ workflow: StoredWorkflow) async -> Bool {
        guard !isSubmitting else { return false }
        isSubmitting = true
        defer { isSubmitting = false }

        let outgoing = workflow.randomizeSeeds ? workflow.withRandomizedSeeds() : workflow
        do {
            let accepted = try await server.client.submit(
                graph: outgoing.graph,
                clientID: socket.clientID
            )
            submittedGraphs[accepted.promptID] = outgoing
            trimGraphCache()

            let record = RunRecord(
                promptID: accepted.promptID,
                workflowName: workflow.name,
                startedAt: Date(),
                totalNodes: outgoing.nodeCount
            )
            if activeRun == nil {
                activeRun = record
            } else {
                recentRuns.insert(record, at: 0)
            }
            append("Queued “\(workflow.name)” as #\(accepted.number)", level: .good)
            lastError = nil
            await refreshQueue()
            return true
        } catch {
            let comfyError = ComfyError.from(error)
            lastError = comfyError.localizedDescription
            append(comfyError.localizedDescription, level: .bad)
            return false
        }
    }

    /// The seed values actually sent for a run, so the UI can show what
    /// produced the image after a randomised submit.
    func submittedWorkflow(for promptID: String) -> StoredWorkflow? {
        submittedGraphs[promptID]
    }

    private func trimGraphCache() {
        guard submittedGraphs.count > 40 else { return }
        let keep = Set(recentRuns.map(\.promptID) + [activeRun?.promptID].compactMap { $0 })
        submittedGraphs = submittedGraphs.filter { keep.contains($0.key) }
    }

    func interrupt() async {
        do {
            try await server.client.interrupt()
            append("Interrupt sent", level: .warning)
        } catch {
            lastError = ComfyError.from(error).localizedDescription
        }
    }

    func cancel(promptIDs: [String]) async {
        do {
            try await server.client.cancelQueued(promptIDs: promptIDs)
            recentRuns.removeAll { promptIDs.contains($0.promptID) && !$0.status.isTerminal }
            await refreshQueue()
        } catch {
            lastError = ComfyError.from(error).localizedDescription
        }
    }

    func clearQueue() async {
        do {
            try await server.client.clearQueue()
            append("Cleared pending queue", level: .warning)
            await refreshQueue()
        } catch {
            lastError = ComfyError.from(error).localizedDescription
        }
    }

    func freeMemory() async {
        do {
            try await server.client.freeMemory()
            append("Asked the server to unload models", level: .warning)
            await server.refresh(loadSchemas: false)
        } catch {
            lastError = ComfyError.from(error).localizedDescription
        }
    }

    func clearHistory() async {
        do {
            try await server.client.clearHistory()
            history = []
        } catch {
            lastError = ComfyError.from(error).localizedDescription
        }
    }

    // MARK: Snapshots

    func refreshSnapshots() async {
        await refreshQueue()
        await refreshHistory()
    }

    func refreshQueue() async {
        guard server.config.isConfigured else { return }
        do {
            queue = try await server.client.queue()
            queueRemaining = queue.total
        } catch {
            // A failed poll isn't worth an alert; the socket state already
            // tells the user whether the server is there.
        }
    }

    func refreshHistory() async {
        guard server.config.isConfigured else { return }
        isLoadingHistory = true
        defer { isLoadingHistory = false }
        do {
            history = try await server.client.history()
        } catch {
            lastError = ComfyError.from(error).localizedDescription
        }
    }
}
