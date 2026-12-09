import ScoopyCore
import SwiftUI
import WebKit

/// A small browser that lists the media each page loads, for sites the extractors don't understand.
struct GuidedBrowserView: View {
    @Environment(DownloadsModel.self) private var downloads
    @Environment(GuidedBrowserModel.self) private var browser
    @State private var showsCaptures = true

    var body: some View {

        WebView(browser.page)
            .webViewBackForwardNavigationGestures(.enabled)
            .webViewMagnificationGestures(.enabled)
            .inspector(isPresented: $showsCaptures) {
                CapturedMediaList(browser: browser)
                    .inspectorColumnWidth(min: 240, ideal: 300, max: 420)
            }
            .navigationTitle(browser.page.title.isEmpty ? String(localized: "Guided Browser") : browser.page.title)
            .toolbar { toolbar }
            .onChange(of: browser.page.url) { _, _ in browser.syncAddress() }
            .onAppear {
                browser.analyze = { [downloads] link in try await downloads.analyze(link) }
                openRequestedPage()
            }
            .onChange(of: downloads.browserRequest) { openRequestedPage() }
            .overlay(alignment: .top) {
                if browser.page.isLoading {
                    ProgressView(value: browser.page.estimatedProgress)
                        .progressViewStyle(.linear)
                        .tint(.accentColor)
                        .transition(.opacity)
                        .accessibilityLabel("Loading page")
                }
            }
            .scoopyAnimation(Motion.snappy, value: browser.page.isLoading)
            .frame(minWidth: 760, minHeight: 520)
    }

    private func openRequestedPage() {
        guard let url = downloads.browserRequest else { return }
        downloads.browserRequest = nil
        browser.load(url)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("Back", systemImage: "chevron.backward") {
                if let item = browser.page.backForwardList.backList.last {
                    browser.page.load(item)
                }
            }
            .disabled(browser.page.backForwardList.backList.isEmpty)
            Button("Forward", systemImage: "chevron.forward") {
                if let item = browser.page.backForwardList.forwardList.first {
                    browser.page.load(item)
                }
            }
            .disabled(browser.page.backForwardList.forwardList.isEmpty)
        }

        ToolbarItem(placement: .principal) {
            TextField("Search or enter website", text: Binding(get: { browser.address }, set: { browser.address = $0 }))
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 320, idealWidth: 480)
                .onSubmit { browser.loadAddress() }
        }

        ToolbarItemGroup {
            Button("Download This Page", systemImage: "square.and.arrow.down") {
                Task {
                    if let link = await browser.linkForCurrentPage() {
                        downloads.add(link)
                    }
                }
            }
            .disabled(browser.page.url == nil)
            .help("Let Scoopy look for media on the current page")

            Button("Captured Media", systemImage: "sidebar.trailing") {
                showsCaptures.toggle()
            }
        }
    }
}

/// Inspector listing media captured while browsing.
private struct CapturedMediaList: View {
    @Environment(DownloadsModel.self) private var downloads
    let browser: GuidedBrowserModel
    @State private var added: Set<CapturedMedia.ID> = []

    var body: some View {
        Group {
            if browser.captured.isEmpty {
                ContentUnavailableView {
                    Label("No Media Yet", systemImage: "play.rectangle.on.rectangle")
                } description: {
                    Text("Play the video on the page. Media it loads shows up here.")
                }
            } else {
                List(browser.captured) { media in
                    CapturedMediaRow(media: media, original: browser.originals[media.id], isAdded: added.contains(media.id)) {
                        added.insert(media.id)
                        Task {
                            let link = await browser.link(for: media)
                            if case .found(let result) = browser.originals[media.id] {
                                downloads.add(result, for: link)
                            } else {
                                downloads.add(link)
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !browser.captured.isEmpty {
                Button("Clear List") { browser.clearCaptured() }
                    .buttonStyle(.glass)
                    .padding(Spacing.medium)
            }
        }
    }
}

private struct CapturedMediaRow: View {
    let media: CapturedMedia
    let original: OriginalLookup?
    let isAdded: Bool
    let onDownload: () -> Void

    var body: some View {
        HStack(spacing: Spacing.small) {
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                HStack(spacing: Spacing.xSmall) {
                    TagChip(text: media.kindLabel, tint: media.isEmbed || media.format == .hls || media.format == .dash ? .accentColor : .primary)
                    Text(title)
                        .font(.callout.weight(.medium))
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                originalStatus
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if isAdded {
                Label("Added", systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.green)
                    .frame(width: 28, height: 28)
                    .help("Added to Downloads")
            } else {
                Button("Download", systemImage: "arrow.down", action: onDownload)
                    .disabled(isSearching)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.pressableIcon)
                    .help(media.url.absoluteString)
                    .accessibilityLabel("Download \(media.displayName)")
            }
        }
        .padding(.vertical, Spacing.xxSmall)
    }

    private var isSearching: Bool {
        if case .searching = original { return true }
        return false
    }

    /// The original video's title once found, otherwise what the page called it.
    private var title: String {
        if case .found(let result) = original { return result.title }
        return media.displayName
    }

    @ViewBuilder
    private var originalStatus: some View {
        switch original {
        case .searching:
            HStack(spacing: Spacing.xSmall) {
                ProgressView().controlSize(.mini)
                Text("Finding the original video…")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        case .found(let result):
            Text(Self.qualitySummary(for: result))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
        case .failed(let message):
            StatusLabel(text: message, systemImage: "exclamationmark.triangle.fill", tint: .orange)
                .lineLimit(2)
        case nil:
            Text(media.url.host() ?? "")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    /// e.g. "youtube.com · up to 1080p · 12 formats"
    private static func qualitySummary(for result: ExtractionResult) -> String {
        let best = result.variants.filter(\.hasVideo).compactMap { variant in
            variant.height.map { min($0, variant.width ?? $0) }
        }.max()
        var parts = [result.siteName]
        if let best {
            parts.append(String(localized: "up to \(best >= 2000 ? "4K" : "\(best)p")"))
        }
        parts.append(String(localized: "\(result.variants.count) formats"))
        return parts.joined(separator: " · ")
    }
}
