import SwiftUI

/// First-launch setup: just the address, plus the two things that most often
/// go wrong on a LAN (`--listen`, same Wi-Fi).
struct OnboardingView: View {
    @Environment(ServerStore.self) private var server
    @Environment(RunMonitor.self) private var monitor
    @Environment(\.dismiss) private var dismiss

    @State private var host = ""
    @State private var port = "8188"
    @State private var isTesting = false
    @State private var result: String?
    @State private var didSucceed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("192.168.1.10", text: $host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("8188", text: $port)
                        .keyboardType(.numberPad)
                } header: {
                    Text("ComfyUI address")
                } footer: {
                    Text("The address you'd type into a browser on your computer. You can paste host and port together.")
                }

                Section {
                    Button {
                        Task { await test() }
                    } label: {
                        HStack {
                            Text("Test connection")
                            Spacer()
                            if isTesting { ProgressView() }
                        }
                    }
                    .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty || isTesting)

                    if let result {
                        Label(result, systemImage: didSucceed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(didSucceed ? .green : .orange)
                            .font(.callout)
                    }
                }

                Section("If it can't connect") {
                    Label("Start ComfyUI with `--listen 0.0.0.0` so it accepts connections from other devices.", systemImage: "terminal")
                    Label("Keep this iPhone on the same Wi-Fi network as the machine running ComfyUI.", systemImage: "wifi")
                    Label("Allow the local network prompt when iOS asks for it.", systemImage: "lock.shield")
                }
                .font(.callout)
            }
            .navigationTitle("Connect")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { save(); dismiss() }
                        .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                host = server.config.host
                port = String(server.config.port)
            }
        }
        .interactiveDismissDisabled(!server.config.isConfigured)
    }

    private func save() {
        server.apply(hostText: host, portText: port)
        host = server.config.host
        port = String(server.config.port)
        monitor.start()
    }

    private func test() async {
        save()
        isTesting = true
        defer { isTesting = false }

        let ok = await server.refresh()
        didSucceed = ok
        if ok {
            let version = server.stats?.comfyVersion.map { "ComfyUI \($0)" } ?? "ComfyUI"
            let device = server.stats?.devices.first?.name ?? "unknown device"
            result = "Connected — \(version) on \(device)"
        } else if case .offline(let message) = server.reachability {
            result = message
        } else {
            result = "Couldn't reach that address."
        }
    }
}
