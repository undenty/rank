import SwiftUI

struct RootView: View {
    @Environment(ServerStore.self) private var server
    @Environment(RunMonitor.self) private var monitor
    @State private var selection: Tab = .workflows
    @State private var showOnboarding = false

    enum Tab: Hashable {
        case workflows, monitor, queue, gallery, server
    }

    var body: some View {
        TabView(selection: $selection) {
            WorkflowListView()
                .tabItem { Label("Workflows", systemImage: "slider.horizontal.3") }
                .tag(Tab.workflows)

            MonitorView()
                .tabItem { Label("Monitor", systemImage: "waveform.path.ecg") }
                .tag(Tab.monitor)

            QueueView()
                .tabItem { Label("Queue", systemImage: "list.bullet.indent") }
                .badge(monitor.queueRemaining)
                .tag(Tab.queue)

            GalleryView()
                .tabItem { Label("Gallery", systemImage: "photo.on.rectangle.angled") }
                .tag(Tab.gallery)

            ServerView()
                .tabItem { Label("Server", systemImage: "server.rack") }
                .tag(Tab.server)
        }
        .task {
            if !server.config.isConfigured {
                showOnboarding = true
            } else {
                monitor.start()
                await server.refresh()
            }
        }
        .sheet(isPresented: $showOnboarding) {
            OnboardingView()
        }
        // Jump to the live view when a run actually starts, so hitting Run and
        // pocketing the phone lands you somewhere useful.
        .onChange(of: monitor.activeRun?.promptID) { _, newValue in
            if newValue != nil, selection == .workflows { selection = .monitor }
        }
    }
}
