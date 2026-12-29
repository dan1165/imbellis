import Foundation
import CImbellisPython

private func imbellisEmitCallback(_ pointer: UnsafePointer<CChar>?) {
    guard let pointer else { return }
    let text = String(cString: pointer)
    PythonEngine.shared.receive(Data(text.utf8))
}

private func imbellisCancelCallback() -> Int32 {
    PythonEngine.shared.requestedMode()
}

/// Owns the embedded CPython interpreter. Multiple host requests can run on
/// separate worker threads; CPython's GIL serializes Python bytecode while
/// network and FFmpeg I/O release it, and events/cancellation are routed to
/// the owning request through thread-local tokens.
final class PythonEngine: @unchecked Sendable {
    static let shared = PythonEngine()

    enum StopMode: Int32 {
        case cancel = 1
        case pause = 2
    }

    private final class RunContext {
        let requestId: String
        let handler: (Data) -> Void
        var mode: Int32 = 0
        var inFFmpeg = false

        init(requestId: String, handler: @escaping (Data) -> Void) {
            self.requestId = requestId
            self.handler = handler
        }
    }

    private let workerQueue = DispatchQueue(
        label: "com.junkfood.imbellis.python",
        qos: .userInitiated,
        attributes: .concurrent
    )
    private let initQueue = DispatchQueue(label: "com.junkfood.imbellis.python.init")
    private let lock = NSLock()
    private var contexts: [String: RunContext] = [:]
    private static let threadTokenKey = "imbellis.python.requestId"

    private var initialized = false
    private var initializationError: String?

    private init() {
        imbellis_python_set_emitter(imbellisEmitCallback)
        imbellis_python_set_cancel_checker(imbellisCancelCallback)
        imbellis_python_set_js_evaluator(imbellisJSEvaluateCallback)
    }

    func run(requestJSON: String, requestId: String, handler: @escaping (Data) -> Void) {
        let context = RunContext(requestId: requestId, handler: handler)
        lock.withLock {
            contexts[requestId] = context
        }

        workerQueue.async { [weak self] in
            guard let self else { return }
            self.initQueue.sync {
                self.initializeIfNeeded()
            }
            defer {
                Thread.current.threadDictionary.removeObject(forKey: Self.threadTokenKey)
                self.removeContext(requestId)
            }
            if let error = self.initializationError {
                self.deliver(Self.errorData(message: "The embedded yt-dlp runtime could not start.\n\n\(error)", requestId: requestId), to: context)
                return
            }
            Thread.current.threadDictionary[Self.threadTokenKey] = requestId
            _ = requestJSON.withCString { pointer in
                imbellis_python_run(pointer)
            }
        }
    }

    /// Requests a stop of one request. Cancel discards partial files; pause keeps
    /// them so yt-dlp can continue from the existing `.part` files.
    func cancel(requestId: String, mode: StopMode) {
        var shouldAbortFFmpeg = false
        lock.withLock {
            guard let context = contexts[requestId] else { return }
            switch mode {
            case .cancel:
                context.mode = StopMode.cancel.rawValue
            case .pause:
                if context.mode == 0 { context.mode = StopMode.pause.rawValue }
            }
            shouldAbortFFmpeg = context.inFFmpeg
        }
        if shouldAbortFFmpeg {
            imbellis_python_cancel_active()
        }
    }

    /// Cancels every running request. Used when a caller does not know which
    /// individual request IDs are active.
    func cancelAll() {
        var shouldAbortFFmpeg = false
        lock.withLock {
            for context in contexts.values {
                if context.mode == 0 || context.mode == StopMode.pause.rawValue {
                    context.mode = StopMode.cancel.rawValue
                }
                if context.inFFmpeg { shouldAbortFFmpeg = true }
            }
        }
        if shouldAbortFFmpeg {
            imbellis_python_cancel_active()
        }
    }

    func requestedMode() -> Int32 {
        let token = Thread.current.threadDictionary[Self.threadTokenKey] as? String
        guard let token else { return 0 }
        return lock.withLock {
            contexts[token]?.mode ?? 0
        }
    }

    fileprivate func receive(_ data: Data) {
        let token = Thread.current.threadDictionary[Self.threadTokenKey] as? String
        guard let token else { return }
        let context: RunContext? = lock.withLock {
            guard let context = contexts[token] else { return nil }
            if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               object["type"] as? String == "status",
               object["phase"] as? String == "postprocessing" {
                context.inFFmpeg = true
            }
            return context
        }
        if let context {
            deliver(data, to: context)
        }
    }

    private func deliver(_ data: Data, to context: RunContext) {
        context.handler(data)
    }

    private func removeContext(_ requestId: String) {
        lock.withLock {
            _ = contexts.removeValue(forKey: requestId)
        }
    }

    // MARK: Initialization (initQueue only)

    private func initializeIfNeeded() {
        guard !initialized else { return }
        let resource = Bundle.main.resourceURL ?? Bundle.main.bundleURL
        let home = resource.appendingPathComponent("python").path
        let host = resource.appendingPathComponent("host").path
        let archive = Paths.activeYtdlpArchive.path
        let certs = resource.appendingPathComponent("cacert.pem").path
        let executable = Bundle.main.executableURL?.path ?? resource.appendingPathComponent("Imbellis").path
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0"

        // A development fallback: when running outside the .app layout (unit tests
        // or host runs), the repository's Runtime folder can supply the paths.
        var actualHome = home
        var actualHost = host
        var actualArchive = archive
        var actualCerts = certs
        if !FileManager.default.fileExists(atPath: actualHome) {
            if let repo = ProcessInfo.processInfo.environment["IMBELLIS_RUNTIME_DIR"] {
                let base = URL(fileURLWithPath: repo)
                actualHome = base.appendingPathComponent("python").path
                actualHost = base.appendingPathComponent("host").path
                actualArchive = base.appendingPathComponent("yt-dlp").path
                actualCerts = base.appendingPathComponent("cacert.pem").path
            }
        }

        let rc = imbellis_python_init(
            resource.path,
            actualHome,
            actualHost,
            actualArchive,
            actualCerts,
            executable,
            version
        )
        if rc == 0 {
            initialized = true
            initializationError = nil
        } else {
            let message = imbellis_python_last_error().map { String(cString: $0) } ?? "unknown error"
            initializationError = "\(message) (code \(rc))"
        }
    }

    static func errorData(message: String, requestId: String?) -> Data {
        var payload: [String: Any] = ["type": "error", "message": message]
        if let requestId { payload["requestId"] = requestId }
        return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{\"type\":\"error\",\"message\":\"Runtime error\"}".utf8)
    }
}

private final class OnceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var taken = false

    func take() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if taken { return false }
        taken = true
        return true
    }
}

/// Async front door to PythonEngine. Requests run concurrently and each one
/// carries its own requestId, so events and cancellation stay task-scoped.
final class PythonClient: @unchecked Sendable {
    static let shared = PythonClient(engine: .shared)

    private let engine: PythonEngine

    private init(engine: PythonEngine) {
        self.engine = engine
    }

    /// Cancels one request.
    func cancel(requestID: String, mode: PythonEngine.StopMode) {
        engine.cancel(requestId: requestID, mode: mode)
    }

    /// Requests cancellation of every running job.
    func cancelCurrent() {
        engine.cancelAll()
    }

    /// Runs one host request and returns its terminal event (`result`, `done`,
    /// `error`, `cancelled`, or `paused`). Non-terminal events go to `onEvent`
    /// on the Python worker thread; callers hop to the main actor as needed.
    func request(
        _ request: [String: Any],
        onEvent: @escaping (HostEvent) -> Void = { _ in }
    ) async -> HostEvent {
        var payload = request
        let requestId = (payload["requestId"] as? String) ?? UUID().uuidString
        payload["requestId"] = requestId
        if payload["ytdlpPath"] == nil {
            payload["ytdlpPath"] = Paths.activeYtdlpArchive.path
        }
        let json: String
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let text = String(data: data, encoding: .utf8) {
            json = text
        } else {
            return HostEvent(type: "error", requestId: requestId, message: "Could not encode the Python request.")
        }

        return await withCheckedContinuation { (continuation: CheckedContinuation<HostEvent, Never>) in
            let once = OnceBox()
            engine.run(requestJSON: json, requestId: requestId) { data in
                guard let event = try? JSONDecoder().decode(HostEvent.self, from: data) else { return }
                let isTerminal = ["result", "done", "error", "cancelled", "paused"].contains(event.type)
                if isTerminal {
                    if once.take() {
                        continuation.resume(returning: event)
                    }
                } else {
                    onEvent(event)
                }
            }
        }
    }
}
