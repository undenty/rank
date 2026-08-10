import SwiftUI

/// The live screen: what the server is doing right now, at a glance.
struct MonitorView: View {
    @Environment(ServerStore.self) private var server
    @Environment(RunMonitor.self) private var monitor
    @State private var showLog = false

    var body: some View {
        NavigationStack {
            List {
                if let run = monitor.activeRun {
                    Section("Now rendering") {
                        ActiveRunView(run: run, preview: monitor.previewImage)
                        Button(role: .destructive) {
                            Task { await monitor.interrupt() }
                        } label: {
                            Label("Interrupt", systemImage: "stop.fill")
                        }
                    }
                } else {
                    Section {
                        IdleCard(
                            socketState: monitor.socketState,
                            queueRemaining: monitor.queueRemaining,
                            address: server.config.displayName
                        )
                    }
                }

                if !monitor.recentRuns.isEmpty {
                    Section("Recent") {
                        ForEach(monitor.recentRuns.prefix(8)) { run in
                            RecentRunRow(run: run)
                        }
                    }
                }

                Section {
                    DisclosureGroup("Event log", isExpanded: $showLog) {
                        if monitor.log.isEmpty {
                            Text("Nothing yet.")
                                .foregroundStyle(.secondary)
                                .font(.callout)
                        } else {
                            ForEach(monitor.log.prefix(60)) { line in
                                LogRow(line: line)
                            }
                            Button("Clear log") { monitor.clearLog() }
                        }
                    }
                }
            }
            .navigationTitle("Monitor")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionPill(state: monitor.socketState, address: server.config.displayName)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Reconnect", systemImage: "arrow.clockwise") {
                        monitor.reconnect()
                    }
                }
            }
            .refreshable {
                monitor.reconnect()
                await monitor.refreshSnapshots()
                await server.refresh(loadSchemas: false)
            }
        }
    }
}

// MARK: - Active run

private struct ActiveRunView: View {
    let run: RunRecord
    var preview: Data?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(run.workflowName)
                        .font(.headline)
                        .lineLimit(1)
                    Text(run.currentNodeTitle
                        ?? run.currentNodeID.map { "Node \($0)" }
                        ?? "Waiting for the server…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                // A ticking clock is the clearest signal that the socket is
                // still alive between progress events.
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(run.duration.runClock)
                        .font(.title3.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: run.overallProgress)
                HStack {
                    Text("\(run.executedNodes.count)/\(run.totalNodes) nodes")
                    Spacer()
                    if run.stepMax > 0 {
                        Text("step \(run.stepValue)/\(run.stepMax)")
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            if run.stepMax > 0, let stepProgress = run.stepProgress {
                ProgressView(value: stepProgress)
                    .tint(.secondary)
            }

            if let preview {
                LivePreviewImage(data: preview)
                    .frame(maxWidth: .infinity)
                    .frame(maxHeight: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(alignment: .topLeading) {
                        StatusBadge(text: "Live preview", color: .accentColor)
                            .padding(8)
                    }
            } else if !run.images.isEmpty, let last = run.images.last {
                RemoteImage(ref: last)
                    .frame(maxHeight: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(.vertical, 4)
    }
}

private struct IdleCard: View {
    let socketState: ComfySocket.State
    let queueRemaining: Int
    let address: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch socketState {
            case .connected:
                Label(
                    queueRemaining > 0
                        ? "\(queueRemaining) prompt\(queueRemaining == 1 ? "" : "s") queued"
                        : "Idle",
                    systemImage: queueRemaining > 0 ? "hourglass" : "checkmark.circle"
                )
                .font(.headline)
                Text(queueRemaining > 0
                     ? "Something is queued. If it was started elsewhere, only the queue count updates here."
                     : "Connected to \(address) and waiting for work.")
                .font(.callout)
                .foregroundStyle(.secondary)

            case .connecting:
                Label("Connecting…", systemImage: "antenna.radiowaves.left.and.right")
                    .font(.headline)

            case .waitingToRetry(let attempt):
                Label("Reconnecting (attempt \(attempt))", systemImage: "arrow.clockwise")
                    .font(.headline)
                Text("The server stopped responding. Retrying with a backoff.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

            case .failed(let message):
                Label("Not connected", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)

            case .idle:
                Label("Not connected", systemImage: "moon.zzz")
                    .font(.headline)
                Text("Set your server address in the Server tab.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct RecentRunRow: View {
    let run: RunRecord

    var body: some View {
        HStack(spacing: 12) {
            if let image = run.images.first {
                RemoteImage(ref: image, contentMode: .fill)
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                RoundedRectangle(cornerRadius: 6)
                    .fill(.quaternary)
                    .frame(width: 44, height: 44)
                    .overlay {
                        Image(systemName: run.status == .interrupted ? "stop.circle" : "photo")
                            .foregroundStyle(.secondary)
                    }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(run.workflowName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    StatusBadge(text: run.status.label, color: run.status.tint)
                    Text(run.duration.runClock)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if case .failed(let message) = run.status {
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }
            Spacer()
        }
        .padding(.vertical, 2)
    }
}

private struct LogRow: View {
    let line: RunMonitor.LogLine

    private var color: Color {
        switch line.level {
        case .info: return .secondary
        case .good: return .green
        case .warning: return .orange
        case .bad: return .red
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(line.timestamp, format: .dateTime.hour().minute().second())
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
            Text(line.text)
                .font(.caption)
                .foregroundStyle(color)
        }
    }
}
