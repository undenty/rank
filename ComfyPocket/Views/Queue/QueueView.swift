import SwiftUI

/// The server-side queue, including prompts started from other machines.
struct QueueView: View {
    @Environment(RunMonitor.self) private var monitor
    @Environment(ServerStore.self) private var server
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            Group {
                if monitor.queue.isEmpty {
                    EmptyStateView(
                        title: "Queue is empty",
                        message: "Nothing is running or waiting on \(server.config.displayName).",
                        systemImage: "tray"
                    )
                } else {
                    list
                }
            }
            .navigationTitle("Queue")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionPill(state: monitor.socketState, address: server.config.displayName)
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(role: .destructive) {
                            Task { await monitor.interrupt() }
                        } label: {
                            Label("Interrupt current", systemImage: "stop.circle")
                        }
                        .disabled(monitor.queue.running.isEmpty)

                        Button(role: .destructive) {
                            confirmClear = true
                        } label: {
                            Label("Clear pending", systemImage: "trash")
                        }
                        .disabled(monitor.queue.pending.isEmpty)
                    } label: {
                        Label("Actions", systemImage: "ellipsis.circle")
                    }
                }
            }
            .refreshable { await monitor.refreshQueue() }
            .confirmationDialog(
                "Clear everything waiting in the queue?",
                isPresented: $confirmClear,
                titleVisibility: .visible
            ) {
                Button("Clear \(monitor.queue.pending.count) pending", role: .destructive) {
                    Task { await monitor.clearQueue() }
                }
            }
            .task { await monitor.refreshQueue() }
        }
    }

    private var list: some View {
        List {
            if !monitor.queue.running.isEmpty {
                Section("Running") {
                    ForEach(monitor.queue.running) { item in
                        QueueRow(item: item, isRunning: true, progress: progress(for: item))
                    }
                }
            }
            if !monitor.queue.pending.isEmpty {
                Section("Pending") {
                    ForEach(monitor.queue.pending) { item in
                        QueueRow(item: item, isRunning: false, progress: nil)
                            .swipeActions {
                                Button(role: .destructive) {
                                    Task { await monitor.cancel(promptIDs: [item.promptID]) }
                                } label: {
                                    Label("Cancel", systemImage: "xmark")
                                }
                            }
                    }
                }
            }
        }
    }

    /// Only prompts we submitted report progress, so this is nil for a run
    /// started on the desktop.
    private func progress(for item: QueueItem) -> Double? {
        guard let active = monitor.activeRun, active.promptID == item.promptID else { return nil }
        return active.overallProgress
    }
}

private struct QueueRow: View {
    let item: QueueItem
    let isRunning: Bool
    let progress: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                StatusBadge(
                    text: isRunning ? "Running" : "#\(item.number)",
                    color: isRunning ? .accentColor : .secondary
                )
                Text(item.caption ?? "Prompt \(item.promptID.prefix(8))")
                    .font(.subheadline)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text("\(item.nodeCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            if let progress {
                ProgressView(value: progress)
            }
        }
        .padding(.vertical, 2)
    }
}
