import AppKit
import Foundation
import Observation
import os
import ScoopyCore
import SwiftData

/// Sidebar sections.
enum DownloadFilter: String, CaseIterable, Identifiable {
    case all
    case active
    case completed
    case failed

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .all: "All Downloads"
        case .active: "In Progress"
        case .completed: "Completed"
        case .failed: "Failed"
        }
    }

    var systemImage: String {
        switch self {
        case .all: "tray.full"
        case .active: "arrow.down.circle"
        case .completed: "checkmark.circle"
        case .failed: "exclamationmark.triangle"
        }
    }

    @MainActor func includes(_ item: DownloadItem) -> Bool {
        switch self {
        case .all: true
        case .active: item.status.isActive || item.status == .paused
        case .completed: item.status == .completed
        case .failed: item.status.isFailed
        }
    }
}

/// A link that was already downloaded and arrived again.
struct AlreadyDownloadedNotice: Identifiable {
    let id = UUID()
    let item: DownloadItem
    let link: IncomingLink
    let result: ExtractionResult?
}

/// A link waiting for the user to pick a quality.
struct PendingChoice: Identifiable {
    let id: UUID
    let result: ExtractionResult
    let options: [MediaVariant]
    let postProcessing: PostProcessingOption
}

private let logger = Logger(subsystem: "com.ludfiwahyu.ScoopyVideo", category: "analysis")

/// Owns the list of downloads and connects UI actions to the core queue.
@MainActor
@Observable
final class DownloadsModel {
    private(set) var items: [DownloadItem] = []
    var filter: DownloadFilter = .all
    var searchText = ""
    var pendingChoice: PendingChoice?
    /// A page the Guided Browser should open (set by "Open in Guided Browser").
    var browserRequest: URL?
    /// The row to select and scroll to, e.g. a link that just arrived from the browser.
    var highlightedItemID: DownloadItem.ID?
    /// Shown when a link that was already downloaded arrives again.
    var alreadyDownloaded: AlreadyDownloadedNotice?

    /// Called whenever a link arrives from outside the main window, so it can come forward.
    @ObservationIgnored var onExternalAdd: (() -> Void)?

    /// Supplies an already-analyzed result for a link (the clipboard suggestion), so pasting
    /// the same link doesn't analyze it a second time.
    @ObservationIgnored var cachedResult: ((URL) -> ExtractionResult?)?

    private let services: AppServices
    private var modelContext: ModelContext?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var analysisTasks: [UUID: Task<Void, Never>] = [:]

    init(services: AppServices) {
        self.services = services
        startListening()
    }

    // MARK: - Derived state

    var visibleItems: [DownloadItem] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        return items.filter { item in
            filter.includes(item)
                && (query.isEmpty || item.title.localizedStandardContains(query) || item.siteName.localizedStandardContains(query))
        }
    }

    func count(for filter: DownloadFilter) -> Int {
        items.count(where: filter.includes)
    }

    var activeCount: Int {
        items.count { $0.status.isActive }
    }

    var hasPausedItems: Bool {
        items.contains { $0.status == .paused }
    }

    #if DEBUG
    /// Fills the list with sample items for SwiftUI previews.
    func loadPreviewItems(_ previewItems: [DownloadItem]) {
        items = previewItems
    }
    #endif

    // MARK: - History

    /// Loads history. Unfinished downloads come back paused so nothing starts unexpectedly.
    func attach(_ context: ModelContext) {
        guard modelContext == nil else { return }
        modelContext = context
        let descriptor = FetchDescriptor<DownloadRecord>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        let records = (try? context.fetch(descriptor)) ?? []
        // Keep items that arrived before the window appeared (e.g. via `scoopy://`).
        let existingIDs = Set(items.map(\.id))
        let restored = records.filter { !existingIDs.contains($0.id) }.map(DownloadItem.init(record:))
        items += restored

        for item in restored where item.status.isActive || item.status == .paused {
            guard let job = item.job else {
                item.status = .failed(String(localized: "This download can’t be resumed."))
                continue
            }
            item.status = .paused
            Task { await services.queue.enqueue(job, paused: true) }
        }
        for item in restored where item.status.isFailed {
            if let job = item.job {
                Task { await services.queue.enqueue(job, paused: true) }
            }
        }
        persistStatuses()
    }

    // MARK: - Adding links

    /// Adds every link found in pasted or dropped text. Returns `false` if nothing looked like a link.
    @discardableResult
    func add(text: String, forceChoice: Bool = false) -> Bool {
        let links = LinkIntake.links(in: text)
        links.forEach { add($0, forceChoice: forceChoice) }
        return !links.isEmpty
    }

    func add(_ link: IncomingLink, forceChoice: Bool = false, again: Bool = false) {
        if !again, noticeIfAlreadyDownloaded(link.url, link: link, result: nil) { return }
        if resumeExisting(link.url) { return }
        guard !isInProgress(link.url) else {
            logger.info("Ignoring duplicate link \(link.url.absoluteString, privacy: .public)")
            return
        }
        if let result = cachedResult?(link.url) {
            add(result, for: link, forceChoice: forceChoice, again: again)
            return
        }
        SystemIntegration.requestNotificationAuthorizationIfNeeded()
        let item = DownloadItem(link: link)
        item.allowsRepeat = again
        items.insert(item, at: 0)
        highlight(item)
        analyze(item, forceChoice: forceChoice)
    }

    /// Looks up a link's media without adding it to the list.
    func analyze(_ link: IncomingLink) async throws -> ExtractionResult {
        try await services.pipeline.extract(link.extractionRequest)
    }

    /// Adds a link whose media was already found (e.g. by the clipboard watcher), skipping analysis.
    func add(_ result: ExtractionResult, for link: IncomingLink, forceChoice: Bool = false, again: Bool = false) {
        if !again, noticeIfAlreadyDownloaded(link.url, link: link, result: result)
            || noticeIfAlreadyDownloaded(result.pageURL, link: link, result: result) { return }
        if resumeExisting(link.url) || resumeExisting(result.pageURL) { return }
        guard !isInProgress(link.url) && !isInProgress(result.pageURL) else {
            logger.info("Ignoring duplicate link \(link.url.absoluteString, privacy: .public)")
            return
        }
        SystemIntegration.requestNotificationAuthorizationIfNeeded()
        let item = DownloadItem(link: link)
        item.allowsRepeat = again
        items.insert(item, at: 0)
        highlight(item)
        handle(result, for: item, forceChoice: forceChoice)
    }

    /// Whether a link is already in the list, by the URL it was added with or its page URL.
    func contains(_ url: URL) -> Bool {
        items.contains { $0.link.url == url || $0.job?.pageURL == url }
    }

    /// Whether the link is being analyzed, chosen, downloaded or paused right now.
    /// Finished, failed and cancelled items may be downloaded again.
    func isInProgress(_ url: URL) -> Bool {
        items.contains { item in
            (item.status.isActive || item.status == .paused) && (item.link.url == url || item.job?.pageURL == url)
        }
    }

    /// Selects a row and makes sure the current filter shows it.
    func highlight(_ item: DownloadItem) {
        if !filter.includes(item) {
            filter = .all
        }
        searchText = ""
        highlightedItemID = item.id
    }

    /// A link that already finished downloading isn't fetched again silently: the existing row
    /// is highlighted and the person can reveal it or choose to download it again.
    private func noticeIfAlreadyDownloaded(_ url: URL, link: IncomingLink, result: ExtractionResult?) -> Bool {
        guard let item = items.first(where: { $0.status == .completed && ($0.link.url == url || $0.job?.pageURL == url) }) else {
            return false
        }
        logger.info("Already downloaded: \(item.title, privacy: .public)")
        highlight(item)
        alreadyDownloaded = AlreadyDownloadedNotice(item: item, link: link, result: result)
        return true
    }

    func downloadAgain(_ notice: AlreadyDownloadedNotice) {
        alreadyDownloaded = nil
        if let result = notice.result {
            add(result, for: notice.link, again: true)
        } else {
            add(notice.link, again: true)
        }
    }

    /// Adding a link that's already paused or failed continues that download instead of
    /// starting a second one.
    private func resumeExisting(_ url: URL) -> Bool {
        guard let item = items.first(where: { ($0.link.url == url || $0.job?.pageURL == url) && ($0.status == .paused || $0.status.isFailed) }) else {
            return false
        }
        logger.info("Link already in the list; continuing \(item.title, privacy: .public)")
        highlight(item)
        if item.status == .paused {
            resume(item)
        } else {
            retry(item)
        }
        return true
    }

    /// Opens a page in the Guided Browser window.
    func openInBrowser(_ item: DownloadItem) {
        browserRequest = item.job?.pageURL ?? item.link.url
    }

    /// Whether the failure was a sign-in wall, the one case the Guided Browser can solve.
    func needsBrowser(_ item: DownloadItem) -> Bool {
        if case .failed(let message) = item.status {
            return message == ScoopyError.loginRequired.localizedDescription
        }
        return false
    }

    private func analyze(_ item: DownloadItem, forceChoice: Bool) {
        item.status = .analyzing
        let pipeline = services.pipeline
        let request = item.link.extractionRequest
        analysisTasks[item.id] = Task {
            defer { analysisTasks[item.id] = nil }
            do {
                let result = try await pipeline.extract(request)
                try Task.checkCancellation()
                logger.info("Found \(result.variants.count) variants via \(result.extractorID, privacy: .public) for \(request.url.absoluteString, privacy: .public): \(result.title, privacy: .public)")
                handle(result, for: item, forceChoice: forceChoice)
            } catch is CancellationError {
                return
            } catch {
                logger.error("Analysis failed for \(request.url.absoluteString, privacy: .public): \(Self.message(for: error), privacy: .public)")
                item.status = .failed(Self.message(for: error))
            }
        }
    }

    private func handle(_ result: ExtractionResult, for item: DownloadItem, forceChoice: Bool) {
        // Different links (an embed, a share link, the watch page) can lead to the same original
        // video; once analysis knows which one it is, catch videos that were downloaded before.
        if !item.allowsRepeat,
           let existing = items.first(where: { $0.id != item.id && $0.status == .completed && $0.originalURL == result.pageURL }) {
            items.removeAll { $0.id == item.id }
            logger.info("Already downloaded: \(existing.title, privacy: .public)")
            highlight(existing)
            alreadyDownloaded = AlreadyDownloadedNotice(item: existing, link: item.link, result: result)
            return
        }
        item.title = result.title
        item.siteName = result.siteName
        item.thumbnailURL = result.thumbnailURL

        let option = item.link.postProcessing ?? AppSettings.postProcessing
        let selector = QualitySelector(preferences: AppSettings.selectionPreferences(postProcessingOverride: option))
        switch selector.select(from: result, forceUserChoice: forceChoice) {
        case .selected(let media):
            enqueue(media, result: result, option: option, for: item)
        case .needsUserChoice(let options):
            item.status = .choosingQuality
            pendingChoice = PendingChoice(id: item.id, result: result, options: options, postProcessing: option)
        case .none:
            let onlyLive = result.variants.allSatisfy(\.isLive)
            item.status = .failed(onlyLive ? ScoopyError.liveStreamNotSupported.localizedDescription : ScoopyError.noMediaFound.localizedDescription)
        }
    }

    /// Called from the quality picker.
    func choose(_ variant: MediaVariant, for choice: PendingChoice, postProcessing: PostProcessingOption) {
        pendingChoice = nil
        guard let item = item(choice.id) else { return }
        let selector = QualitySelector(preferences: AppSettings.selectionPreferences(postProcessingOverride: postProcessing))
        let media = selector.completing(variant, in: choice.result.variants)
        enqueue(media, result: choice.result, option: postProcessing, for: item)
    }

    func cancelChoice(_ choice: PendingChoice) {
        pendingChoice = nil
        remove(choice.id)
    }

    /// Removes items whose quality sheet was closed without an answer.
    func discardUnansweredChoices() {
        guard pendingChoice == nil else { return }
        for item in items where item.status == .choosingQuality {
            remove(item.id)
        }
    }

    private func enqueue(_ media: SelectedMedia, result: ExtractionResult, option: PostProcessingOption, for item: DownloadItem) {
        let job = DownloadJob(
            id: item.id,
            title: result.title,
            pageURL: result.pageURL,
            thumbnailURL: result.thumbnailURL,
            media: media,
            subtitles: AppSettings.downloadSubtitles ? result.subtitles : [],
            postProcessing: option,
            audioFormat: AppSettings.selectionPreferences().audioFormat,
            destinationDirectory: AppSettings.destinationDirectory
        )
        item.apply(job, result: result)
        item.status = AppSettings.startAutomatically ? .queued : .paused

        if let modelContext {
            modelContext.insert(DownloadRecord(job: job, siteName: result.siteName))
            save()
        }
        let paused = !AppSettings.startAutomatically
        Task { await services.queue.enqueue(job, paused: paused) }
    }

    // MARK: - Item actions

    func pause(_ item: DownloadItem) {
        Task { await services.queue.pause(item.id) }
    }

    func resume(_ item: DownloadItem) {
        Task { await services.queue.resume(item.id) }
    }

    func resumeAll() {
        for item in items where item.status == .paused {
            resume(item)
        }
    }

    func pauseAll() {
        for item in items where item.status == .queued || item.status == .downloading {
            pause(item)
        }
    }

    /// Retries a failed item: resumes the job if it has one, otherwise analyzes the link again.
    func retry(_ item: DownloadItem) {
        if item.job != nil {
            item.status = .queued
            resume(item)
        } else {
            analyze(item, forceChoice: false)
        }
    }

    func cancel(_ item: DownloadItem) {
        analysisTasks[item.id]?.cancel()
        Task { await services.queue.cancel(item.id) }
        if item.job == nil {
            item.status = .cancelled
        }
    }

    /// Removes an item from the list (stopping it first). Downloaded files stay on disk.
    func remove(_ id: UUID) {
        guard let item = item(id) else { return }
        if item.status.isActive || item.status == .paused || item.status.isFailed {
            cancel(item)
        }
        items.removeAll { $0.id == id }
        if let modelContext, let record = record(id) {
            modelContext.delete(record)
            save()
        }
    }

    func clearFinished() {
        let finished = items.filter { $0.status == .completed || $0.status == .cancelled }
        finished.forEach { remove($0.id) }
    }

    func revealInFinder(_ item: DownloadItem) {
        guard let fileURL = item.fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }

    func open(_ item: DownloadItem) {
        guard let fileURL = item.fileURL else { return }
        NSWorkspace.shared.open(fileURL)
    }

    func openPage(_ item: DownloadItem) {
        NSWorkspace.shared.open(item.job?.pageURL ?? item.link.url)
    }

    func copyLink(_ item: DownloadItem) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString((item.job?.pageURL ?? item.link.url).absoluteString, forType: .string)
    }

    func applyQueueSettings() {
        let maximum = AppSettings.maxConcurrentDownloads
        let delay = AppSettings.delayBetweenDownloads
        Task { await services.queue.configure(maxConcurrentDownloads: maximum, delayBetweenDownloads: delay) }
    }

    // MARK: - Queue events

    private func startListening() {
        let events = services.queue.events
        eventTask = Task { [weak self] in
            for await event in events {
                self?.handle(event)
            }
        }
    }

    private func handle(_ event: DownloadEvent) {
        switch event {
        case .phase(let id, let phase):
            guard let item = item(id) else { return }
            if phase == .cancelled {
                item.status = .cancelled
            } else if phase == .paused, item.status.isFailed {
                // Restored failures are parked in the queue so Retry works; they stay "failed".
                return
            } else {
                item.status = ItemStatus(phase)
            }
            updateRecord(id) { $0.phase = phase }
        case .progress(let id, let progress):
            item(id)?.progress = progress
        case .completed(let id, let fileURL):
            guard let item = item(id) else { return }
            item.status = .completed
            item.fileURL = fileURL
            let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
            item.progress = DownloadProgress(completedBytes: size ?? item.progress.completedBytes, totalBytes: size ?? item.progress.totalBytes, fractionCompleted: 1)
            updateRecord(id) { record in
                record.phase = .completed
                record.filePath = fileURL.path(percentEncoded: false)
                record.completedAt = .now
                record.totalBytes = size
                record.jobData = nil
            }
            SystemIntegration.notifyCompleted(title: item.title)
        case .failed(let id, let message):
            guard let item = item(id) else { return }
            item.status = .failed(message)
            updateRecord(id) { record in
                record.phase = .failed
                record.errorMessage = message
            }
            SystemIntegration.notifyFailed(title: item.title, message: message)
        }
        SystemIntegration.updateDockBadge(activeCount: activeCount)
    }

    // MARK: - Helpers

    private func item(_ id: UUID) -> DownloadItem? {
        items.first { $0.id == id }
    }

    private func record(_ id: UUID) -> DownloadRecord? {
        let descriptor = FetchDescriptor<DownloadRecord>(predicate: #Predicate { $0.id == id })
        return try? modelContext?.fetch(descriptor).first
    }

    private func updateRecord(_ id: UUID, _ change: (DownloadRecord) -> Void) {
        guard let record = record(id) else { return }
        change(record)
        save()
    }

    private func persistStatuses() {
        for item in items {
            if let record = record(item.id) {
                record.phase = item.status.phase
            }
        }
        save()
    }

    private func save() {
        try? modelContext?.save()
    }

    private static func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
