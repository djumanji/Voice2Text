import Foundation
import Network
import OSLog

/// A tiny HTTP/1.1 server on Network.framework: one request per connection, then close.
/// Everything runs on the main queue; request bodies are small enough (≤ 50 MB) to buffer.
@Observable
final class HTTPServer {
    static let defaultPort: UInt16 = 47800
    static let bonjourType = "_voice2text._tcp"

    enum State: Equatable {
        case stopped
        case starting
        case running
        case failed(String)
    }

    private(set) var state: State = .stopped
    let port: UInt16

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var connections: [ObjectIdentifier: HTTPConnection] = [:]
    @ObservationIgnored private let router: APIRouter
    @ObservationIgnored private let log = Logger(subsystem: "com.cemreuludag.Voice2Text", category: "Server")

    init(router: APIRouter, port: UInt16 = HTTPServer.defaultPort) {
        self.router = router
        self.port = port
    }

    func start() {
        guard listener == nil else { return }
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port)!)
            listener.service = NWListener.Service(type: Self.bonjourType)
            listener.stateUpdateHandler = { [weak self] newState in
                MainActor.assumeIsolated { self?.listenerChanged(newState) }
            }
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            state = .starting
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            state = .failed(error.localizedDescription)
            log.error("Could not create listener: \(error.localizedDescription)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.cancel() }
        connections.removeAll()
        state = .stopped
    }

    private func listenerChanged(_ newState: NWListener.State) {
        switch newState {
        case .ready:
            state = .running
            log.info("Listening on port \(self.port)")
        case .failed(let error):
            state = .failed(error.localizedDescription)
            log.error("Listener failed: \(error.localizedDescription)")
            listener?.cancel()
            listener = nil
        case .cancelled:
            if case .failed = state {} else { state = .stopped }
        default:
            break
        }
    }

    private func accept(_ nwConnection: NWConnection) {
        let connection = HTTPConnection(connection: nwConnection, router: router)
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.onClose = { [weak self] in self?.connections[id] = nil }
        connection.start()
    }
}

/// One client connection: buffer bytes until a full request is parsed, answer, close.
final class HTTPConnection {
    /// Generous: the watch allows up to 120 s for a dictation.
    static let timeout: Duration = .seconds(180)

    var onClose: (() -> Void)?

    private let connection: NWConnection
    private let router: APIRouter
    private var buffer = Data()
    private var sentContinue = false
    private var responded = false
    private var closed = false

    init(connection: NWConnection, router: APIRouter) {
        self.connection = connection
        self.router = router
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed, .cancelled: self?.finish()
                default: break
                }
            }
        }
        connection.start(queue: .main)
        receive()
        Task { [weak self] in
            try? await Task.sleep(for: Self.timeout)
            self?.cancel()
        }
    }

    func cancel() {
        connection.cancel()
        finish()
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        onClose?()
        onClose = nil
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                self?.received(data: data, isComplete: isComplete, error: error)
            }
        }
    }

    private func received(data: Data?, isComplete: Bool, error: NWError?) {
        guard !responded else { return }
        if let data { buffer.append(data) }

        switch HTTPRequestParser.parse(buffer) {
        case .complete(var request):
            responded = true
            request.remoteAddress = Self.remoteAddress(of: connection)
            Task {
                let response = await router.handle(request)
                send(response)
            }
            return
        case .failure(let parseError):
            responded = true
            send(.error(Self.apiError(for: parseError)))
            return
        case .incomplete(let head):
            if let head, head.expectsContinue, !sentContinue {
                sentContinue = true
                connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .idempotent)
            }
        }

        if error != nil || isComplete {
            cancel()
        } else {
            receive()
        }
    }

    private func send(_ response: HTTPResponse) {
        connection.send(content: response.serialized(), completion: .contentProcessed { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        })
    }

    /// The peer's IP as text (e.g. "127.0.0.1" or "::1"), without any interface suffix.
    static func remoteAddress(of connection: NWConnection) -> String? {
        let endpoint = connection.currentPath?.remoteEndpoint ?? connection.endpoint
        guard case .hostPort(let host, _) = endpoint else { return nil }
        switch host {
        case .ipv4(let address): return "\(address)".components(separatedBy: "%")[0]
        case .ipv6(let address): return "\(address)".components(separatedBy: "%")[0]
        case .name(let name, _): return name
        @unknown default: return nil
        }
    }

    static func apiError(for error: HTTPParseError) -> APIError {
        switch error {
        case .bodyTooLarge: .badRequest("The audio is larger than 50 MB.", status: 413)
        case .headerTooLarge: .badRequest("Request headers are too large.")
        case .unsupportedTransferEncoding: .badRequest("Send the body with a Content-Length (chunked encoding is not supported).")
        case .malformed(let reason): .badRequest("Malformed request: \(reason).")
        }
    }
}
