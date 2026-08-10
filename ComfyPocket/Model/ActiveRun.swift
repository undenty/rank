import Foundation

/// One submitted prompt, tracked from queue to output.
struct RunRecord: Identifiable, Hashable, Sendable {
    enum Status: Hashable, Sendable {
        case queued
        case running
        case finished
        case failed(String)
        case interrupted

        var label: String {
            switch self {
            case .queued: return "Queued"
            case .running: return "Running"
            case .finished: return "Done"
            case .failed: return "Failed"
            case .interrupted: return "Stopped"
            }
        }

        var isTerminal: Bool {
            switch self {
            case .queued, .running: return false
            default: return true
            }
        }
    }

    var promptID: String
    var workflowName: String
    var startedAt: Date
    var endedAt: Date?
    var status: Status = .queued
    /// Total nodes in the submitted graph, used for coarse progress.
    var totalNodes: Int
    var executedNodes: Set<String> = []
    var currentNodeID: String?
    var currentNodeTitle: String?
    /// Step progress within the current node (e.g. sampler steps).
    var stepValue: Int = 0
    var stepMax: Int = 0
    var images: [ImageRef] = []
    var failure: ExecutionFailure?

    var id: String { promptID }

    var duration: TimeInterval {
        (endedAt ?? Date()).timeIntervalSince(startedAt)
    }

    /// Blends "nodes done" with "steps done inside the current node" so the bar
    /// keeps moving during a long sample instead of sitting still.
    var overallProgress: Double {
        guard totalNodes > 0 else { return status.isTerminal ? 1 : 0 }
        if status == .finished { return 1 }
        let completed = Double(executedNodes.count)
        var withinCurrent = 0.0
        if stepMax > 0, currentNodeID != nil {
            withinCurrent = min(Double(stepValue) / Double(stepMax), 1)
        }
        return min((completed + withinCurrent) / Double(totalNodes), 1)
    }

    var stepProgress: Double? {
        guard stepMax > 0 else { return nil }
        return min(Double(stepValue) / Double(stepMax), 1)
    }
}

extension TimeInterval {
    /// "12s" / "1:04" — compact enough for a status line.
    var runClock: String {
        let total = Int(rounded())
        if total < 60 { return "\(total)s" }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
