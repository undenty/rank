import Foundation

/// Live connection to ComfyUI's `/ws` event stream.
///
/// ComfyUI pushes queue status, per-node progress, sampler previews and errors
/// over this socket. Everything the Monitor screen shows comes from here; the
/// REST API is only used for snapshots and commands.
@MainActor
final class ComfySocket {
    enum State: Equatable {
        case idle
        case connecting
        case connected
        case waitingToRetry(attempt: Int)
        case failed(String)

        var isLive: Bool { self == .connected }
    }

    private(set) var state: State = .idle {
        didSet { if state != oldValue { onStateChange?(state) } }
    }

    var onEvent: ((ComfyEvent) -> Void)?
    var onStateChange: ((State) -> Void)?

    /// Stable per-install identity so ComfyUI routes our prompts' events back
    /// to us, and so reconnecting resumes the same client's stream.
    let clientID: String

    private var config: ServerConfig?
    private var task: URLSessionWebSocketTask?
    private var session: URLSession
    private var retryAttempt = 0
    private var retryWorkItem: Task<Void, Never>?
    private var shouldStayConnected = false
    /// Guards against a stale receive loop from a previous socket delivering
    /// events after we've moved on.
    private var generation = 0

    init(clientID: String = ComfySocket.persistentClientID) {
        self.clientID = clientID
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 0
        configuration.shouldUseExtendedBackgroundIdleMode = true
        self.session = URLSession(configuration: configuration)
    }

    static var persistentClientID: String {
        let key = "comfypocket.clientID"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let generated = UUID().uuidString
        UserDefaults.standard.set(generated, forKey: key)
        return generated
    }

    // MARK: Lifecycle

    func connect(to config: ServerConfig) {
        guard config.isConfigured else {
            disconnect()
            state = .failed("No server configured")
            return
        }
        if self.config == config, state == .connected || state == .connecting { return }
        self.config = config
        shouldStayConnected = true
        retryAttempt = 0
        openSocket()
    }

    func disconnect() {
        shouldStayConnected = false
        retryWorkItem?.cancel()
        retryWorkItem = nil
        generation &+= 1
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        state = .idle
    }

    /// Drops and immediately re-establishes the socket — used by pull-to-refresh
    /// and when returning from the background.
    func reconnect() {
        guard config != nil else { return }
        retryWorkItem?.cancel()
        generation &+= 1
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        retryAttempt = 0
        shouldStayConnected = true
        openSocket()
    }

    private func openSocket() {
        guard let config,
              let url = config.url(
                  path: "/ws",
                  query: [URLQueryItem(name: "clientId", value: clientID)],
                  webSocket: true
              )
        else {
            state = .failed("Invalid address")
            return
        }

        // Retire any socket still open from a previous address.
        task?.cancel(with: .goingAway, reason: nil)
        generation &+= 1
        let currentGeneration = generation
        state = .connecting

        let socket = session.webSocketTask(with: url)
        task = socket
        socket.resume()
        receive(on: socket, generation: currentGeneration)
    }

    private func receive(on socket: URLSessionWebSocketTask, generation currentGeneration: Int) {
        socket.receive { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.generation == currentGeneration else { return }
                switch result {
                case .success(let message):
                    // The first successful frame is our proof of connection.
                    if self.state != .connected {
                        self.state = .connected
                        self.retryAttempt = 0
                    }
                    self.handle(message)
                    self.receive(on: socket, generation: currentGeneration)
                case .failure(let error):
                    self.handleDrop(error)
                }
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        switch message {
        case .string(let text):
            if let event = ComfyEvent.decode(text: text) { onEvent?(event) }
        case .data(let data):
            if let image = ComfyEvent.decodePreview(binary: data) { onEvent?(.preview(image)) }
        @unknown default:
            break
        }
    }

    private func handleDrop(_ error: Error) {
        task = nil
        guard shouldStayConnected else {
            state = .idle
            return
        }
        retryAttempt += 1
        state = .waitingToRetry(attempt: retryAttempt)

        // 1s, 2s, 4s… capped, so a sleeping server doesn't get hammered while
        // a briefly-flaky Wi-Fi hop still recovers quickly.
        let delay = min(pow(2.0, Double(retryAttempt - 1)), 20)
        retryWorkItem?.cancel()
        retryWorkItem = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.shouldStayConnected else { return }
            if self.retryAttempt > 8 {
                self.state = .failed(ComfyError.from(error).localizedDescription)
                self.shouldStayConnected = false
                return
            }
            self.openSocket()
        }
    }
}
