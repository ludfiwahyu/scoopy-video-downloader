import ScoopyCore
import SwiftUI

/// One download: thumbnail, title, details, progress, and hover actions.
struct DownloadRow: View {
    @Environment(DownloadsModel.self) private var model
    let item: DownloadItem
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: Spacing.medium) {
            info
                .accessibilityElement(children: .combine)
                // Mirrors the context menu, including double-click "Open", for VoiceOver users.
                .accessibilityActions { DownloadContextMenu(item: item) }

            DownloadRowActions(item: item)
                .opacity(isHovered || item.status.isFailed ? 1 : 0.0001)
        }
        .padding(.vertical, Spacing.small)
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .scoopyAnimation(Motion.snappy, value: isHovered)
        .onTapGesture(count: 2) {
            if item.status == .completed { model.open(item) }
        }
        .contextMenu { DownloadContextMenu(item: item) }
    }

    private var info: some View {
        HStack(spacing: Spacing.medium) {
            ThumbnailView(
                url: item.thumbnailURL,
                fileURL: item.status == .completed ? item.fileURL : nil,
                isAudio: item.isAudio
            )

            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: Spacing.small) {
                    Text(item.siteName)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let qualitySummary = item.qualitySummary {
                        TagChip(text: qualitySummary)
                    }
                }
                .font(.subheadline)

                DownloadStatusView(item: item)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Status line: progress bar while downloading, otherwise a short message.
private struct DownloadStatusView: View {
    let item: DownloadItem

    var body: some View {
        switch item.status {
        case .downloading, .queued, .paused:
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                ProgressView(value: item.progress.fractionCompleted ?? 0)
                    .progressViewStyle(.linear)
                    .tint(item.status == .paused ? .secondary : .accentColor)
                    .scoopyAnimation(Motion.standard, value: item.progress.fractionCompleted)
                Text(progressText)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .accessibilityAddTraits(.updatesFrequently)
            }
        case .analyzing:
            statusLabel("Looking for media…", systemImage: "magnifyingglass", indeterminate: true)
        case .choosingQuality:
            statusLabel("Waiting for you to choose a quality", systemImage: "list.bullet")
        case .processing:
            statusLabel("Finishing…", systemImage: "gearshape.2", indeterminate: true)
        case .completed:
            StatusLabel(text: completedText, systemImage: "checkmark.circle.fill", tint: .green)
        case .failed(let message):
            StatusLabel(text: message, systemImage: "exclamationmark.triangle.fill", tint: .red)
                .lineLimit(2)
        case .cancelled:
            StatusLabel(text: String(localized: "Cancelled"), systemImage: "xmark.circle", tint: .secondary)
        }
    }

    private func statusLabel(_ title: LocalizedStringKey, systemImage: String, indeterminate: Bool = false) -> some View {
        HStack(spacing: Spacing.small) {
            if indeterminate {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: systemImage)
            }
            Text(title)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var progressText: String {
        let progress = item.progress
        if item.status == .queued { return String(localized: "Waiting…") }
        var parts: [String] = []
        if let total = progress.totalBytes, total > 0 {
            parts.append(String(localized: "\(Formatters.bytes(progress.completedBytes)) of \(Formatters.bytes(total))"))
        } else {
            parts.append(Formatters.bytes(progress.completedBytes))
        }
        if item.status == .paused {
            parts.append(String(localized: "Paused"))
        } else {
            if let speed = progress.bytesPerSecond, speed > 0 {
                parts.append(Formatters.speed(speed))
            }
            if let remaining = progress.estimatedTimeRemaining {
                parts.append(Formatters.remaining(remaining))
            }
        }
        return parts.joined(separator: " · ")
    }

    private var completedText: String {
        if let total = item.progress.totalBytes, total > 0 {
            return String(localized: "Downloaded · \(Formatters.bytes(total))")
        }
        return String(localized: "Downloaded")
    }
}

/// Trailing buttons that change with the item's state.
private struct DownloadRowActions: View {
    @Environment(DownloadsModel.self) private var model
    @Environment(WindowRouter.self) private var router
    let item: DownloadItem

    var body: some View {
        HStack(spacing: Spacing.xSmall) {
            switch item.status {
            case .queued, .downloading:
                Button("Pause", systemImage: "pause.fill") { model.pause(item) }
                Button("Cancel", systemImage: "xmark") { model.cancel(item) }
            case .paused:
                Button("Resume", systemImage: "play.fill") { model.resume(item) }
                Button("Cancel", systemImage: "xmark") { model.cancel(item) }
            case .failed:
                if model.needsBrowser(item) {
                    Button("Open in Guided Browser", systemImage: "safari") {
                        model.openInBrowser(item)
                        router.showBrowser()
                    }
                }
                Button("Retry", systemImage: "arrow.clockwise") { model.retry(item) }
                Button("Remove", systemImage: "xmark") { model.remove(item.id) }
            case .completed:
                Button("Reveal in Finder", systemImage: "magnifyingglass") { model.revealInFinder(item) }
            case .analyzing:
                Button("Cancel", systemImage: "xmark") { model.cancel(item) }
            case .choosingQuality, .processing, .cancelled:
                EmptyView()
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.pressableIcon)
        .foregroundStyle(.secondary)
    }
}

/// Right-click menu for a row.
struct DownloadContextMenu: View {
    @Environment(DownloadsModel.self) private var model
    @Environment(WindowRouter.self) private var router
    let item: DownloadItem

    var body: some View {
        if item.status == .completed {
            Button("Open") { model.open(item) }
            Button("Reveal in Finder") { model.revealInFinder(item) }
            Button("Download Again") { model.add(item.link, again: true) }
            Divider()
        }
        if item.status == .paused {
            Button("Resume") { model.resume(item) }
        }
        if item.status == .queued || item.status == .downloading {
            Button("Pause") { model.pause(item) }
        }
        if item.status.isFailed {
            Button("Retry") { model.retry(item) }
        }
        Button("Open in Guided Browser") {
            model.openInBrowser(item)
            router.showBrowser()
        }
        Button("Open Page in Browser") { model.openPage(item) }
        Button("Copy Link") { model.copyLink(item) }
        Divider()
        Button("Remove from List", role: .destructive) { model.remove(item.id) }
    }
}
