import SwiftUI

/// Connection settings plus the health readout: what hardware the box has and
/// how much of it is currently spoken for.
struct ServerView: View {
    @Environment(ServerStore.self) private var server
    @Environment(RunMonitor.self) private var monitor

    @State private var hostText = ""
    @State private var portText = ""
    @State private var isWorking = false
    @State private var confirmFreeMemory = false

    var body: some View {
        NavigationStack {
            Form {
                addressSection
                statusSection
                if let stats = server.stats {
                    hardwareSection(stats)
                }
                maintenanceSection
                aboutSection
            }
            .navigationTitle("Server")
            .refreshable {
                await server.refresh()
                await monitor.refreshQueue()
            }
            .onAppear {
                hostText = server.config.host
                portText = String(server.config.port)
            }
        }
    }

    // MARK: Sections

    private var addressSection: some View {
        Section {
            LabeledContent("Host") {
                TextField("192.168.1.10", text: $hostText)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .onSubmit(applyAddress)
            }
            LabeledContent("Port") {
                TextField("8188", text: $portText)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numberPad)
                    .onSubmit(applyAddress)
            }
            Toggle("Use HTTPS", isOn: Binding(
                get: { server.config.useTLS },
                set: { newValue in
                    server.update { $0.useTLS = newValue }
                    reconnect()
                }
            ))
            Button("Apply & reconnect", action: applyAddress)
                .disabled(!hasAddressChanges)
        } header: {
            Text("Address")
        } footer: {
            Text("ComfyUI must be started with `--listen` to accept connections from your phone.")
        }
    }

    private var statusSection: some View {
        Section("Status") {
            LabeledContent("Connection") {
                ConnectionPill(state: monitor.socketState, address: server.config.displayName)
            }
            if case .offline(let message) = server.reachability {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            LabeledContent("Queue", value: "\(monitor.queueRemaining)")
            if let version = server.stats?.comfyVersion {
                LabeledContent("ComfyUI", value: version)
            }
            if let python = server.stats?.pythonVersion {
                LabeledContent("Python", value: python)
            }
            LabeledContent("Node types", value: server.schemas.isEmpty ? "not loaded" : "\(server.schemas.count)")
            Button("Reconnect") { reconnect() }
        }
    }

    private func hardwareSection(_ stats: SystemStats) -> some View {
        Section("Hardware") {
            if let os = stats.os {
                LabeledContent("OS", value: os)
            }
            UsageBar(
                title: "System RAM",
                detail: "\(ByteFormat.string(stats.ramTotal.map { $0 - (stats.ramFree ?? 0) })) / \(ByteFormat.string(stats.ramTotal))",
                fraction: stats.ramUsedFraction
            )
            ForEach(stats.devices) { device in
                VStack(alignment: .leading, spacing: 8) {
                    Text(device.name)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                    UsageBar(
                        title: "VRAM",
                        detail: "\(ByteFormat.string(device.vramTotal.map { $0 - (device.vramFree ?? 0) })) / \(ByteFormat.string(device.vramTotal))",
                        fraction: device.vramUsedFraction
                    )
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var maintenanceSection: some View {
        Section("Maintenance") {
            Button("Reload node definitions") {
                Task {
                    isWorking = true
                    await server.loadSchemaCatalogue()
                    isWorking = false
                }
            }
            .disabled(isWorking)

            Button("Free VRAM & unload models", role: .destructive) {
                confirmFreeMemory = true
            }
            .confirmationDialog(
                "Unload models from VRAM?",
                isPresented: $confirmFreeMemory,
                titleVisibility: .visible
            ) {
                Button("Unload", role: .destructive) {
                    Task { await monitor.freeMemory() }
                }
            } message: {
                Text("The next render will reload them, which takes longer.")
            }
        }
    }

    private var aboutSection: some View {
        Section {
            LabeledContent("Client ID", value: String(monitor.clientID.prefix(8)))
            Link(destination: URL(string: "https://github.com/comfyanonymous/ComfyUI")!) {
                Label("ComfyUI on GitHub", systemImage: "arrow.up.right.square")
            }
        } header: {
            Text("About")
        } footer: {
            Text("Progress events only arrive for prompts queued from this device. Runs started on the desktop still show up in the queue and gallery.")
        }
    }

    // MARK: Actions

    private var hasAddressChanges: Bool {
        hostText != server.config.host || portText != String(server.config.port)
    }

    private func applyAddress() {
        server.apply(hostText: hostText, portText: portText)
        hostText = server.config.host
        portText = String(server.config.port)
        reconnect()
    }

    private func reconnect() {
        monitor.reconnect()
        Task { await server.refresh() }
    }
}
