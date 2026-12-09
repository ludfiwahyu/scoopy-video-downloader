import ScoopyCore
import SwiftData
import SwiftUI

/// Main window: sidebar of filters and the list of downloads.
struct DownloadsView: View {
    @Environment(DownloadsModel.self) private var model
    @Environment(ClipboardWatcher.self) private var clipboard
    @Environment(WindowRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    @Environment(\.modelContext) private var modelContext
    @State private var selection: Set<DownloadItem.ID> = []
    @State private var isDropTargeted = false
    /// The content area takes focus on launch so ⌘V adds a link without clicking first.
    @FocusState private var isContentFocused: Bool

    var body: some View {
        @Bindable var model = model

        NavigationSplitView {
            DownloadsSidebar()
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
        } detail: {
            downloadsDetail
        }
        // The sidebar already names the section; the toolbar's room goes to the link field.
        .toolbar(removing: .title)
        .sheet(item: $model.pendingChoice, onDismiss: model.discardUnansweredChoices) { choice in
            QualityPickerSheet(choice: choice)
        }
        .onAppear {
            router.register(openWindow)
            model.attach(modelContext)
            isContentFocused = true
        }
        .onChange(of: model.activeCount) { _, count in
            SystemIntegration.updateDockBadge(activeCount: count)
        }
        .onChange(of: model.items.count) { clipboard.dismissIfAdded() }
    }

    /// The list of downloads with its banners, search and toolbar.
    private var downloadsDetail: some View {
        @Bindable var model = model
        return content
                .safeAreaInset(edge: .top, spacing: 0) {
                    if let notice = model.alreadyDownloaded {
                        AlreadyDownloadedBanner(notice: notice)
                            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    } else if let suggestion = clipboard.suggestion {
                        ClipboardSuggestionBanner(suggestion: suggestion)
                            // Enters and leaves along the same path, from the toolbar above.
                            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    } else if let hint = clipboard.browserHint {
                        ClipboardBrowserHintBanner(link: hint)
                            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(Motion.resolved(Motion.sheet, reduceMotion: reduceMotion), value: clipboard.suggestion?.id)
                .animation(Motion.resolved(Motion.sheet, reduceMotion: reduceMotion), value: clipboard.browserHint)
                .animation(Motion.resolved(Motion.sheet, reduceMotion: reduceMotion), value: model.alreadyDownloaded?.id)
                .navigationTitle(Text(model.filter.title))
                .navigationSubtitle(subtitle)
                .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search downloads")
                .toolbar { toolbarContent }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if model.visibleItems.isEmpty {
            DownloadsEmptyState(filter: model.filter, isSearching: !model.searchText.isEmpty)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
                .dropDestination(for: URL.self) { urls, _ in
                    model.add(text: urls.map(\.absoluteString).joined(separator: " "))
                } isTargeted: { isDropTargeted = $0 }
                .overlay { dropHighlight }
                .focusable()
                .focusEffectDisabled()
                .focused($isContentFocused)
                .onPasteCommand(of: [.url, .plainText], perform: paste)
        } else {
            ScrollViewReader { proxy in
                List(selection: $selection) {
                    ForEach(model.visibleItems) { item in
                        DownloadRow(item: item)
                            .tag(item.id)
                            .id(item.id)
                    }
                }
                // Links that arrive from the browser are selected and scrolled into view.
                .onChange(of: model.highlightedItemID, initial: true) { _, id in
                    guard let id else { return }
                    selection = [id]
                    withAnimation(Motion.resolved(Motion.standard, reduceMotion: reduceMotion)) {
                        proxy.scrollTo(id, anchor: .top)
                    }
                    model.highlightedItemID = nil
                }
            }
            .listStyle(.inset)
            .scoopyAnimation(Motion.standard, value: model.visibleItems.map(\.id))
            .dropDestination(for: URL.self) { urls, _ in
                model.add(text: urls.map(\.absoluteString).joined(separator: " "))
            } isTargeted: { isDropTargeted = $0 }
            .overlay { dropHighlight }
            .focused($isContentFocused)
            .onPasteCommand(of: [.url, .plainText], perform: paste)
            .onDeleteCommand {
                selection.forEach(model.remove)
                selection.removeAll()
            }
            .accessibilityIdentifier("downloadsList")
        }
    }

    private var dropHighlight: some View {
        RoundedRectangle(cornerRadius: Radius.large)
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            .padding(Spacing.small)
            .opacity(isDropTargeted ? 1 : 0)
            .scoopyAnimation(Motion.snappy, value: isDropTargeted)
            .allowsHitTesting(false)
    }

    private var subtitle: String {
        let active = model.count(for: .active)
        return active > 0 ? String(localized: "\(active) in progress") : ""
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            AddLinkField()
        }
        ToolbarSpacer(.fixed)
        ToolbarItemGroup {
            Menu("More", systemImage: "ellipsis") {
                Button("Resume All") { model.resumeAll() }
                    .disabled(!model.hasPausedItems)
                Button("Pause All") { model.pauseAll() }
                Divider()
                Button("Clear Finished") { model.clearFinished() }
            }
            .menuIndicator(.hidden)
        }
    }

    // MARK: - Paste

    private func paste(_ providers: [NSItemProvider]) {
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in model.add(text: url.absoluteString) }
                }
            } else if provider.canLoadObject(ofClass: String.self) {
                _ = provider.loadObject(ofClass: String.self) { text, _ in
                    guard let text else { return }
                    Task { @MainActor in model.add(text: text) }
                }
            }
        }
    }
}

/// "Already downloaded" notice with the choice to reveal the file or download again.
private struct AlreadyDownloadedBanner: View {
    @Environment(DownloadsModel.self) private var model
    let notice: AlreadyDownloadedNotice

    var body: some View {
        HStack(spacing: Spacing.medium) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                Text("Already downloaded")
                    .font(.headline)
                Text(notice.item.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Spacing.small)
            Button("Show in Finder") {
                model.revealInFinder(notice.item)
                model.alreadyDownloaded = nil
            }
            .buttonStyle(.glass)
            Button("Download Again") { model.downloadAgain(notice) }
                .buttonStyle(.glassProminent)
            Button("Dismiss", systemImage: "xmark") { model.alreadyDownloaded = nil }
                .labelStyle(.iconOnly)
                .buttonStyle(.pressableIcon)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, Spacing.large)
        .padding(.vertical, Spacing.medium)
        .glassEffect(.regular, in: .rect(cornerRadius: Radius.large))
        .padding(.horizontal, Spacing.large)
        .padding(.top, Spacing.small)
    }
}

/// What the sidebar can select: a library filter, or the browser (which opens in its own tab).
private enum SidebarSelection: Hashable {
    case library(DownloadFilter)
    case browser
}

/// Sidebar: the download library with live counts, and a link to the browser tab.
private struct DownloadsSidebar: View {
    @Environment(DownloadsModel.self) private var model
    @Environment(WindowRouter.self) private var router
    @Environment(GuidedBrowserModel.self) private var browser

    var body: some View {
        // The selection always shows the current filter. Choosing Browser opens its tab
        // instead of changing the list, and attempts to clear the selection are ignored.
        let selection = Binding<SidebarSelection?>(
            get: { .library(model.filter) },
            set: { newValue in
                switch newValue {
                case .browser:
                    router.showBrowser()
                case .library(let filter):
                    model.filter = filter
                case nil:
                    break
                }
            }
        )
        List(selection: selection) {
            Section("Library") {
                ForEach(DownloadFilter.allCases) { filter in
                    Label {
                        Text(filter.title)
                    } icon: {
                        Image(systemName: filter.systemImage)
                    }
                    .badge(model.count(for: filter))
                    .tag(SidebarSelection.library(filter))
                }
            }
            Section("Browser") {
                Label("Guided Browser", systemImage: "safari")
                    // Videos the browser has spotted on the current page.
                    .badge(browser.captured.count)
                    .tag(SidebarSelection.browser)
                    .help("Open the browser in a new tab to sign in to sites and download the videos you play")
            }
        }
        .listStyle(.sidebar)
    }
}

/// Shown when the current filter has nothing to list.
private struct DownloadsEmptyState: View {
    let filter: DownloadFilter
    let isSearching: Bool

    var body: some View {
        if isSearching {
            ContentUnavailableView.search
        } else {
            switch filter {
            case .all:
                ContentUnavailableView {
                    Label("Paste a Link to Start", systemImage: "arrow.down.circle.dotted")
                } description: {
                    Text("Press ⌘V, drop a link here, or use the field above. Scoopy finds the video on the page and saves it to your Downloads folder.")
                }
                .accessibilityIdentifier("emptyState")
            case .active:
                ContentUnavailableView("Nothing Downloading", systemImage: "arrow.down.circle", description: Text("Downloads in progress appear here."))
            case .completed:
                ContentUnavailableView("No Completed Downloads", systemImage: "checkmark.circle", description: Text("Finished downloads appear here."))
            case .failed:
                ContentUnavailableView("No Failed Downloads", systemImage: "hand.thumbsup", description: Text("Everything downloaded fine."))
            }
        }
    }
}

#Preview("Downloads") {
    let model = PreviewData.model()
    DownloadsView()
        .environment(model)
        .environment(PreviewData.clipboard(for: model, suggestion: true))
        .environment(WindowRouter())
        .environment(GuidedBrowserModel())
        .modelContainer(for: DownloadRecord.self, inMemory: true)
        .frame(width: 920, height: 560)
}

#Preview("Empty") {
    let model = PreviewData.model(empty: true)
    DownloadsView()
        .environment(model)
        .environment(PreviewData.clipboard(for: model))
        .environment(WindowRouter())
        .environment(GuidedBrowserModel())
        .modelContainer(for: DownloadRecord.self, inMemory: true)
        .frame(width: 920, height: 560)
}
