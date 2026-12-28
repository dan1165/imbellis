import Foundation
import BackgroundTasks

/// Bridges an active download to iOS 26's Continuous Background Task
/// (`BGContinuedProcessingTask`). The task starts while Imbellis is in the
/// foreground and keeps running when the user switches away, showing system
/// progress UI that the user can cancel. On older iOS versions the coordinator
/// is inert and AppModel falls back to `beginBackgroundTask`.
@MainActor
final class BackgroundExecutionCoordinator {
    static let shared = BackgroundExecutionCoordinator()
    static let identifier = "com.dan1165.imbellis.continuedProcessing"

    private var registered = false
    private var currentTask: AnyObject?
    private var pendingRequest = false
    private var expireHandler: (@MainActor () -> Void)?

    private init() {}

    /// True once the system has adopted the submitted request as a running
    /// BGContinuedProcessingTask. While active, the legacy background-task
    /// expiry handler must not cancel the download.
    var isActive: Bool { currentTask != nil }

    /// True between successful submission and adoption, or while active.
    var hasSystemContinuation: Bool { currentTask != nil || pendingRequest }

    /// Registers the launch handler once. BGContinuedProcessingTask handlers are
    /// exempt from the "register before launch finishes" rule, but registering
    /// once avoids the system killing the app for duplicate registration.
    func registerIfNeeded() {
        guard #available(iOS 26.0, *) else { return }
        guard !registered else { return }
        registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.identifier,
            using: nil
        ) { [weak self] task in
            guard let continued = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor [weak self] in
                self?.adopt(continued)
            }
        }
        if !registered {
            NSLog("Imbellis: BGContinuedProcessingTask registration failed (check BGTaskSchedulerPermittedIdentifiers)")
        }
    }

    /// Submits a continued-processing request for a just-started foreground job.
    func start(title: String, subtitle: String, onExpire: @escaping @MainActor () -> Void) {
        guard #available(iOS 26.0, *) else { return }
        registerIfNeeded()
        expireHandler = onExpire
        let request = BGContinuedProcessingTaskRequest(
            identifier: Self.identifier,
            title: String(title.prefix(60)),
            subtitle: String(subtitle.prefix(90))
        )
        // Queue briefly if the system is busy, then run as soon as possible.
        request.strategy = .queue
        pendingRequest = true
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            pendingRequest = false
            NSLog("Imbellis: could not submit continued processing task: \(error.localizedDescription)")
        }
    }

    @available(iOS 26.0, *)
    private func adopt(_ task: BGContinuedProcessingTask) {
        guard currentTask == nil else {
            task.setTaskCompleted(success: false)
            return
        }
        pendingRequest = false
        currentTask = task
        task.progress.totalUnitCount = 1000
        task.progress.completedUnitCount = 0
        task.expirationHandler = { [weak self, weak task] in
            guard let task else { return }
            Task { @MainActor [weak self] in
                self?.expireHandler?()
                task.setTaskCompleted(success: false)
                if self?.currentTask === task {
                    self?.currentTask = nil
                    self?.pendingRequest = false
                    self?.expireHandler = nil
                }
            }
        }
    }

    func update(progress: Double, subtitle: String) {
        guard #available(iOS 26.0, *) else { return }
        guard let task = currentTask as? BGContinuedProcessingTask else { return }
        let clamped = max(0, min(1, progress))
        task.progress.completedUnitCount = Int64(clamped * 1000)
        let text = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            task.updateTitle(task.title, subtitle: String(text.prefix(90)))
        }
    }

    func finish(success: Bool) {
        guard #available(iOS 26.0, *) else { return }
        guard let task = currentTask as? BGContinuedProcessingTask else {
            // The download finished before the system adopted the request.
            // Withdraw it so a stale Live Activity cannot appear later.
            if pendingRequest {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier)
                pendingRequest = false
                expireHandler = nil
            }
            return
        }
        if success {
            task.progress.completedUnitCount = task.progress.totalUnitCount
        }
        task.setTaskCompleted(success: success)
        currentTask = nil
        pendingRequest = false
        expireHandler = nil
    }
}
