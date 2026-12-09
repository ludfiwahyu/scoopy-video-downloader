import Foundation

/// Schedules downloads: limits concurrency, keeps order, and supports pause/resume/cancel.
///
/// Pausing cancels the running task but keeps partial data, so `resume` continues
/// where it stopped. Events are delivered on `events` (single consumer).
public actor DownloadQueue {
    public nonisolated let events: AsyncStream<DownloadEvent>
    private let continuation: AsyncStream<DownloadEvent>.Continuation

    private let http: any HTTPClient
    private let transcoderProvider: @Sendable () -> (any Transcoder)?
    private let externalBackendProvider: @Sendable () -> YtDlpBackend?

    private var maxConcurrentDownloads: Int
    private var delayBetweenDownloads: Duration
    private var jobs: [UUID: DownloadJob] = [:]
    private var waiting: [UUID] = []
    private var running: [UUID: Task<Void, Never>] = [:]
    /// Why a running task was cancelled, so its completion can be reported correctly.
    private var stopReasons: [UUID: DownloadPhase] = [:]
    private var isStartingNext = false

    public init(
        http: any HTTPClient,
        maxConcurrentDownloads: Int = 3,
        delayBetweenDownloads: Duration = .zero,
        transcoderProvider: @escaping @Sendable () -> (any Transcoder)?,
        externalBackendProvider: @escaping @Sendable () -> YtDlpBackend? = { nil }
    ) {
        self.http = http
        self.externalBackendProvider = externalBackendProvider
        self.maxConcurrentDownloads = max(1, maxConcurrentDownloads)
        self.delayBetweenDownloads = delayBetweenDownloads
        self.transcoderProvider = transcoderProvider
        (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
    }

    // MARK: - Configuration

    public func configure(maxConcurrentDownloads: Int, delayBetweenDownloads: Duration) {
        self.maxConcurrentDownloads = max(1, maxConcurrentDownloads)
        self.delayBetweenDownloads = delayBetweenDownloads
        startNext()
    }

    // MARK: - Commands

    /// Adds a job. Paused jobs are remembered but don't start until resumed.
    public func enqueue(_ job: DownloadJob, paused: Bool = false) {
        jobs[job.id] = job
        if paused {
            continuation.yield(.phase(job.id, .paused))
            return
        }
        waiting.append(job.id)
        continuation.yield(.phase(job.id, .queued))
        startNext()
    }

    public func pause(_ id: UUID) {
        if let index = waiting.firstIndex(of: id) {
            waiting.remove(at: index)
            continuation.yield(.phase(id, .paused))
        } else if let task = running[id] {
            stopReasons[id] = .paused
            task.cancel()
        }
    }

    public func resume(_ id: UUID) {
        guard jobs[id] != nil, running[id] == nil, !waiting.contains(id) else { return }
        waiting.append(id)
        continuation.yield(.phase(id, .queued))
        startNext()
    }

    /// Stops a download and deletes its partial data.
    public func cancel(_ id: UUID) {
        waiting.removeAll { $0 == id }
        if let task = running[id] {
            stopReasons[id] = .cancelled
            task.cancel()
        } else if let job = jobs.removeValue(forKey: id) {
            try? FileManager.default.removeItem(at: job.workDirectory)
            continuation.yield(.phase(id, .cancelled))
        }
    }

    public var activeCount: Int {
        running.count + waiting.count
    }

    // MARK: - Scheduling

    private func startNext() {
        guard !isStartingNext else { return }
        isStartingNext = true
        defer { isStartingNext = false }

        while running.count < maxConcurrentDownloads, !waiting.isEmpty {
            let id = waiting.removeFirst()
            guard let job = jobs[id] else { continue }
            let delay = running.isEmpty ? Duration.zero : delayBetweenDownloads
            running[id] = Task { [weak self] in
                if delay > .zero {
                    try? await Task.sleep(for: delay)
                }
                await self?.run(job)
            }
        }
    }

    private func run(_ job: DownloadJob) async {
        let continuation = continuation
        let worker = DownloadWorker(
            job: job,
            http: http,
            transcoder: transcoderProvider(),
            externalBackend: externalBackendProvider(),
            onPhase: { continuation.yield(.phase(job.id, $0)) },
            onProgress: { continuation.yield(.progress(job.id, $0)) }
        )

        do {
            try Task.checkCancellation()
            let output = try await worker.run()
            Log.download.info("Finished \(job.title, privacy: .public) → \(output.lastPathComponent, privacy: .public)")
            jobs[job.id] = nil
            continuation.yield(.completed(job.id, output))
        } catch {
            finishWithError(error, job: job)
        }

        running[job.id] = nil
        stopReasons[job.id] = nil
        startNext()
    }

    private func finishWithError(_ error: Error, job: DownloadJob) {
        let reason = stopReasons[job.id]
        if reason == .paused {
            continuation.yield(.phase(job.id, .paused))
            return
        }
        if reason == .cancelled {
            jobs[job.id] = nil
            try? FileManager.default.removeItem(at: job.workDirectory)
            continuation.yield(.phase(job.id, .cancelled))
            return
        }
        Log.download.error("Download failed: \(error.localizedDescription, privacy: .public)")
        // Keep the job so the user can retry; partial data stays for resuming.
        continuation.yield(.failed(job.id, Self.message(for: error)))
    }

    static func message(for error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
