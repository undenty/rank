import SwiftUI

@main
struct ComfyPocketApp: App {
    @State private var server: ServerStore
    @State private var workflows: WorkflowStore
    @State private var monitor: RunMonitor
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let server = ServerStore()
        _server = State(initialValue: server)
        _workflows = State(initialValue: WorkflowStore())
        _monitor = State(initialValue: RunMonitor(server: server))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(server)
                .environment(workflows)
                .environment(monitor)
                .task {
                    await RunNotifier.shared.requestAuthorizationIfNeeded()
                }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                // iOS tears the socket down in the background, so treat every
                // return to the foreground as a fresh connection.
                monitor.start()
                Task { await server.refresh() }
            case .background:
                monitor.stop()
            default:
                break
            }
        }
    }
}
