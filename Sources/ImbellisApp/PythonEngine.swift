import Foundation
import CImbellisPython

private func imbellisEmitCallback(_ pointer: UnsafePointer<CChar>?) {
    guard let pointer else { return }
    let text = String(cString: pointer)
    PythonEngine.shared.receive(Data(text.utf8))
}

private func imbellisCancelCallback() -> Int32 {
    PythonEngine.shared.isCancelRequested() ? 1 : 0
}

/// Owns the single embedded CPython interpreter. All Python calls are serialized
/// on a private queue; events emitted from Python are forwarded synchronously to
/// the active handler on that queue.
final class PythonEngine: @unchecked Sendable {
    static let shared = PythonEngine()

    private let queue = DispatchQueue(label: "com.junkfood.imbellis.python", qos: .userInitiated)
    private let lock = NSLock()
    private var handler: ((Data) -> Void)?
    private var handlerToken: UUID?
    private var cancelFlag = false

    private var initialized = false
    private var initializationError: String?

    private init() {
        imbellis_python_set_emitter(imbellisEmitCallback)
        imbellis_python_set_cancel_checker(imbellisCancelCallback)
        imbellis_python_set_js_evaluator(imbellisJSEvaluateCallback)
    }

    func run(requestJSON: String, handler: @escaping (Data) -> Void) {
        let token = UUID()
        lock.lock()
        self.handler = handler
        self.handlerToken = token
        self.cancelFlag = false
        lock.unlock()

        queue.async { [weak self] in
            guard let self else { return }
            if !self.initialized {
                self.initializeIfNeeded()
            }
            if let error = self.initializationError {
                self.deliver(Self.errorData(message: "The embedded yt-dlp runtime could not start.\n\n\(error)", requestId: nil))
            } else {
                _ = requestJSON.withCString { pointer in
                    imbellis_python_run(pointer)
                }
            }
            // A resumed continuation may already have queued the next request
            // and replaced the handler; only clear our own registration.
            self.lock.lock()
            if self.handlerToken == token {
                self.handler = nil
                self.handlerToken = nil
            }
            self.lock.unlock()
        }
    }

    /// Asks the running Python job to stop at its next progress/cancel check and
    /// aborts an in-process FFmpeg/ffprobe execution if one is active.
    func cancelCurrent() {
        lock.lock()
        cancelFlag = true
        lock.unlock()
        imbellis_python_cancel_active()
    }

    func isCancelRequested() -> Bool {
        lock.lock()
        let value = cancelFlag
        lock.unlock()
        return value
    }

    fileprivate func receive(_ data: Data) {
        lock.lock()
        let current = handler
        lock.unlock()
        current?(data)
    }

    private func deliver(_ data: Data) {
        receive(data)
    }

    // MARK: Initialization (queue only)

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

/// Async, serialized front door to PythonEngine. Only one host request runs at a
/// time; later requests wait in FIFO order. Cancellation targets the active job.
final class PythonClient: @unchecked Sendable {
    static let shared = PythonClient(engine: .shared)

    private let engine: PythonEngine
    private let lock = NSLock()
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private init(engine: PythonEngine) {
        self.engine = engine
    }

    /// Requests cancellation of the currently running job.
    func cancelCurrent() {
        engine.cancelCurrent()
    }

    /// Runs one host request and returns its terminal event (`result`, `done`,
    /// `error`, or `cancelled`). Non-terminal events go to `onEvent` on the
    /// Python queue; callers are responsible for hopping to the main actor.
    func request(
        _ request: [String: Any],
        onEvent: @escaping (HostEvent) -> Void = { _ in }
    ) async -> HostEvent {
        await acquire()
        defer { release() }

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
            engine.run(requestJSON: json) { data in
                guard let event = try? JSONDecoder().decode(HostEvent.self, from: data) else { return }
                let isTerminal = ["result", "done", "error", "cancelled"].contains(event.type)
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

    private func tryAcquire() -> Bool {
        lock.withLock {
            if busy { return false }
            busy = true
            return true
        }
    }

    /// Atomically either queues the waiter (busy) or hands it ownership (idle).
    private func addWaiter(_ continuation: CheckedContinuation<Void, Never>) -> Bool {
        lock.withLock {
            if busy {
                waiters.append(continuation)
                return false
            }
            busy = true
            return true
        }
    }

    private func acquire() async {
        if tryAcquire() { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            if addWaiter(continuation) {
                continuation.resume()
            }
        }
    }

    private func release() {
        let next: CheckedContinuation<Void, Never>? = lock.withLock {
            if waiters.isEmpty {
                busy = false
                return nil
            }
            // Keep `busy` true; ownership passes to the next waiter.
            return waiters.removeFirst()
        }
        next?.resume()
    }
}
