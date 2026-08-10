import SwiftUI
import Photos
import UIKit

/// One output image, plus the settings that produced it.
struct ImageDetailView: View {
    @Environment(ServerStore.self) private var server
    @Environment(WorkflowStore.self) private var workflows

    let entry: HistoryEntry
    let image: ImageRef

    @State private var zoom: CGFloat = 1
    @State private var committedZoom: CGFloat = 1
    @State private var shareURL: URL?
    @State private var saveMessage: String?
    @State private var messageIsError = false
    @State private var isWorking = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                RemoteImage(ref: image)
                    .scaleEffect(zoom)
                    .gesture(
                        MagnifyGesture()
                            .onChanged { value in
                                zoom = min(max(committedZoom * value.magnification, 1), 6)
                            }
                            .onEnded { _ in committedZoom = zoom }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.snappy) {
                            zoom = zoom > 1 ? 1 : 2.5
                            committedZoom = zoom
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .clipped()

                if let message = saveMessage {
                    Label(
                        message,
                        systemImage: messageIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                    )
                    .font(.callout)
                    .foregroundStyle(messageIsError ? .orange : .green)
                    .padding(.horizontal)
                }

                settings
                    .padding(.horizontal)
            }
            .padding(.vertical)
        }
        .navigationTitle(image.filename)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let shareURL {
                    ShareLink(item: shareURL)
                } else {
                    Button("Share", systemImage: "square.and.arrow.up") {
                        Task { await prepareShare() }
                    }
                    .disabled(isWorking)
                }
                Menu {
                    Button("Save to Photos", systemImage: "square.and.arrow.down") {
                        Task { await saveToPhotos() }
                    }
                    if !entry.graph.isEmpty {
                        Button("Import workflow", systemImage: "slider.horizontal.3") {
                            workflows.importFromHistory(entry)
                            report("Workflow added to your list", isError: false)
                        }
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        .task { await prepareShare() }
    }

    /// Pulls the interesting widget values out of the graph that produced this
    /// image, so a good result is reproducible.
    private var settings: some View {
        let workflow = StoredWorkflow(name: "", graph: entry.graph)
        return VStack(alignment: .leading, spacing: 12) {
            if let caption = entry.caption {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Prompt").font(.caption).foregroundStyle(.secondary)
                    Text(caption).font(.callout)
                        .textSelection(.enabled)
                }
            }

            HStack(spacing: 12) {
                StatusBadge(text: entry.statusText, color: entry.succeeded ? .green : .red)
                Text("Run #\(entry.number)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(interestingNodes(workflow), id: \.id) { node in
                VStack(alignment: .leading, spacing: 3) {
                    Text(node.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(describe(node))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func interestingNodes(_ workflow: StoredWorkflow) -> [GraphNode] {
        workflow.configurableNodes.filter { node in
            let interesting = ["KSampler", "EmptyLatentImage", "CheckpointLoaderSimple", "LoraLoader"]
            return interesting.contains { node.classType.hasPrefix($0) }
        }
    }

    private func describe(_ node: GraphNode) -> String {
        node.widgetInputNames.compactMap { name in
            guard let value = node.inputs[name] else { return nil }
            return "\(name): \(value.displayText)"
        }
        .joined(separator: "   ")
    }

    // MARK: Actions

    private func prepareShare() async {
        guard shareURL == nil, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let data = try await server.client.imageData(for: image)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(image.filename)
            try data.write(to: url, options: .atomic)
            shareURL = url
        } catch {
            report(ComfyError.from(error).localizedDescription, isError: true)
        }
    }

    private func saveToPhotos() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            report("Photos access denied — enable it in Settings.", isError: true)
            return
        }
        do {
            let data = try await server.client.imageData(for: image)
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: data, options: nil)
            }
            report("Saved to Photos", isError: false)
        } catch {
            report(ComfyError.from(error).localizedDescription, isError: true)
        }
    }

    private func report(_ message: String, isError: Bool) {
        saveMessage = message
        messageIsError = isError
    }
}
