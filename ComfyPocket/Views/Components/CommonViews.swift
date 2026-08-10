import SwiftUI
import UIKit

/// Connection state as a compact coloured pill, used in navigation bars.
struct ConnectionPill: View {
    let state: ComfySocket.State
    let address: String

    private var color: Color {
        switch state {
        case .connected: return .green
        case .connecting, .waitingToRetry: return .orange
        case .failed: return .red
        case .idle: return .secondary
        }
    }

    private var label: String {
        switch state {
        case .connected: return address
        case .connecting: return "Connecting…"
        case .waitingToRetry: return "Reconnecting…"
        case .failed: return "Offline"
        case .idle: return "Not connected"
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Connection: \(label)")
    }
}

/// Loads an image from the server's `/view` endpoint.
struct RemoteImage: View {
    @Environment(ServerStore.self) private var server
    let ref: ImageRef
    var contentMode: ContentMode = .fit

    var body: some View {
        if let url = server.client.imageURL(for: ref) {
            AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.15))) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(contentMode: contentMode)
                case .failure:
                    placeholder(systemImage: "exclamationmark.triangle")
                case .empty:
                    placeholder(systemImage: "photo")
                @unknown default:
                    placeholder(systemImage: "photo")
                }
            }
        } else {
            placeholder(systemImage: "questionmark")
        }
    }

    private func placeholder(systemImage: String) -> some View {
        ZStack {
            Rectangle().fill(.quaternary)
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
        }
    }
}

/// Raw bytes straight from the socket — used for live sampler previews, which
/// never touch disk or the HTTP API.
struct LivePreviewImage: View {
    let data: Data

    var body: some View {
        if let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .transition(.opacity)
        } else {
            Color.clear
        }
    }
}

struct EmptyStateView: View {
    let title: String
    let message: String
    let systemImage: String
    var action: (title: String, handler: () -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        } actions: {
            if let action {
                Button(action.title, action: action.handler)
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

/// A labelled horizontal bar for VRAM/RAM style readouts.
struct UsageBar: View {
    let title: String
    let detail: String
    let fraction: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: min(max(fraction ?? 0, 0), 1))
                .tint(tint)
        }
    }

    private var tint: Color {
        switch fraction ?? 0 {
        case ..<0.75: return .accentColor
        case ..<0.92: return .orange
        default: return .red
        }
    }
}

struct StatusBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}

extension RunRecord.Status {
    var tint: Color {
        switch self {
        case .queued: return .secondary
        case .running: return .accentColor
        case .finished: return .green
        case .failed: return .red
        case .interrupted: return .orange
        }
    }
}
