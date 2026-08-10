import SwiftUI

/// Outputs from the server's history, newest first.
struct GalleryView: View {
    @Environment(RunMonitor.self) private var monitor
    @Environment(ServerStore.self) private var server
    @Environment(WorkflowStore.self) private var workflows

    @State private var selected: GalleryItem?
    @State private var confirmClear = false

    struct GalleryItem: Identifiable, Hashable {
        let entry: HistoryEntry
        let image: ImageRef
        var id: String { "\(entry.promptID)/\(image.id)" }
    }

    private var items: [GalleryItem] {
        monitor.history.flatMap { entry in
            entry.images.map { GalleryItem(entry: entry, image: $0) }
        }
    }

    private let columns = [GridItem(.adaptive(minimum: 110), spacing: 4)]

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    EmptyStateView(
                        title: monitor.isLoadingHistory ? "Loading…" : "No outputs yet",
                        message: "Images from finished runs show up here, including runs started on the desktop.",
                        systemImage: "photo.on.rectangle.angled"
                    )
                } else {
                    grid
                }
            }
            .navigationTitle("Gallery")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ConnectionPill(state: monitor.socketState, address: server.config.displayName)
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Refresh", systemImage: "arrow.clockwise") {
                            Task { await monitor.refreshHistory() }
                        }
                        Button(role: .destructive) {
                            confirmClear = true
                        } label: {
                            Label("Clear server history", systemImage: "trash")
                        }
                    } label: {
                        Label("Actions", systemImage: "ellipsis.circle")
                    }
                }
            }
            .refreshable { await monitor.refreshHistory() }
            .task {
                if monitor.history.isEmpty { await monitor.refreshHistory() }
            }
            .confirmationDialog(
                "Clear ComfyUI's run history?",
                isPresented: $confirmClear,
                titleVisibility: .visible
            ) {
                Button("Clear history", role: .destructive) {
                    Task { await monitor.clearHistory() }
                }
            } message: {
                Text("This clears the server's history list. The image files on disk are left alone.")
            }
            .navigationDestination(item: $selected) { item in
                ImageDetailView(entry: item.entry, image: item.image)
            }
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(items) { item in
                    Button {
                        selected = item
                    } label: {
                        RemoteImage(ref: item.image, contentMode: .fill)
                            .frame(height: 110)
                            .frame(maxWidth: .infinity)
                            .clipped()
                            .overlay(alignment: .bottomTrailing) {
                                if !item.entry.succeeded {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                        .padding(4)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Open", systemImage: "arrow.up.left.and.arrow.down.right") {
                            selected = item
                        }
                        if !item.entry.graph.isEmpty {
                            Button("Import this workflow", systemImage: "square.and.arrow.down") {
                                workflows.importFromHistory(item.entry)
                            }
                        }
                    }
                }
            }
            .padding(2)
        }
    }
}
