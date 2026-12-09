import ScoopyCore
import SwiftData
import SwiftUI
import os
import UserNotifications

private let appLogger = Logger(subsystem: "com.ludfiwahyu.ScoopyVideo", category: "app")

/// Runs work once AppKit has finished launching.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor var onLaunch: (() -> Void)?
    @MainActor var onReopen: (() -> Void)?

    /// Clicking the Dock icon with no window open brings the downloads list back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            MainActor.assumeIsolated { onReopen?() }
        }
        return true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            onLaunch?()
            onLaunch = nil
        }
    }
}

@main
struct ScoopyVideoApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var downloads: DownloadsModel
    @State private var clipboard: ClipboardWatcher
    @State private var router: WindowRouter
    /// Lives as long as the app, so switching tabs keeps the browser's page and captures.
    @State private var browser = GuidedBrowserModel()
    private let modelContainer: ModelContainer
    private let notificationResponder = NotificationResponder()

    init() {
        AppSettings.registerDefaults()
        modelContainer = Self.makeModelContainer()
        let services = AppServices.live()
        let downloads = DownloadsModel(services: services)
        let clipboard = ClipboardWatcher(pipeline: services.pipeline, downloads: downloads)
        _downloads = State(initialValue: downloads)
        _clipboard = State(initialValue: clipboard)

        clipboard.onSuggestion = SystemIntegration.notifyClipboardVideo
        let router = WindowRouter()
        _router = State(initialValue: router)
        appDelegate.onReopen = { router.showDownloads() }
        downloads.cachedResult = { [weak clipboard] url in clipboard?.result(for: url) }
        notificationResponder.onAction = { action, id in
            switch action {
            case SystemIntegration.downloadAction:
                clipboard.download(id: id)
            case SystemIntegration.chooseAction:
                router.showDownloads()
                clipboard.download(forceChoice: true, id: id)
            default:
                router.showDownloads()
            }
        }
        UNUserNotificationCenter.current().delegate = notificationResponder
        SystemIntegration.registerNotificationCategories()

        // A second copy would watch the clipboard and download everything twice. The check
        // runs once launching finishes, when every running copy is registered with the system.
        appDelegate.onLaunch = {
            if Self.handOffToRunningInstance() { return }
            // UI tests must not react to whatever happens to be on the clipboard.
            if !ProcessInfo.processInfo.arguments.contains("-ui-testing") {
                clipboard.start()
            }
        }
        #if DEBUG
        if let directory = SnapshotRenderer.outputDirectory {
            DispatchQueue.main.async { SnapshotRenderer.renderAndQuit(to: directory) }
        }
        #endif
    }

    var body: some Scene {
        Window("Scoopy Video", id: WindowRouter.downloadsWindowID) {
            MainView()
                .frame(minWidth: 720, minHeight: 420)
                .onOpenURL(perform: handle)
        }
        .defaultSize(width: 920, height: 600)
        .handlesExternalEvents(matching: ["*"])
        .commands { ScoopyCommands(downloads: downloads, router: router) }
        .environment(downloads)
        .environment(clipboard)
        .environment(router)
        .environment(browser)
        .modelContainer(modelContainer)

        // Opens as a tab of the main window, so the main window stays the downloads list.
        Window("Browser", id: WindowRouter.browserWindowID) {
            GuidedBrowserView()
                .background(WindowAccessor { router.attachBrowserWindow($0) })
        }
        .defaultSize(width: 1100, height: 680)
        .environment(downloads)
        .environment(router)
        .environment(browser)
        .modelContainer(modelContainer)

        Settings {
            SettingsView()
                .environment(downloads)
        }
    }

    /// If Scoopy is already running, brings that copy forward and quits this one.
    private static func handOffToRunningInstance() -> Bool {
        let arguments = ProcessInfo.processInfo.arguments
        guard !arguments.contains("-ui-testing"), !arguments.contains("-render-snapshots"),
              let bundleID = Bundle.main.bundleIdentifier else { return false }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated }
        guard let running = others.first else { return false }
        appLogger.info("Another copy (pid \(running.processIdentifier)) is running; handing over and quitting")
        running.activate()
        NSApp.terminate(nil)
        return true
    }

    /// Handles `scoopy://add?url=…` from the Safari extension and other apps.
    private func handle(_ url: URL) {
        // Links from the browser extensions bring the list forward so progress is visible.
        router.showDownloads()
        if let link = LinkIntake.link(fromSchemeURL: url) {
            downloads.add(link)
        } else if url.scheme == "http" || url.scheme == "https" {
            downloads.add(IncomingLink(url: url))
        }
    }

    /// UI tests launch with `-ui-testing` to start from an empty, in-memory history.
    private static func makeModelContainer() -> ModelContainer {
        let inMemory = ProcessInfo.processInfo.arguments.contains("-ui-testing")
        let configuration = ModelConfiguration(isStoredInMemoryOnly: inMemory)
        do {
            return try ModelContainer(for: DownloadRecord.self, configurations: configuration)
        } catch {
            // A corrupt store shouldn't keep the app from launching; fall back to memory.
            do {
                return try ModelContainer(for: DownloadRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            } catch {
                fatalError("Unable to create an in-memory model container: \(error)")
            }
        }
    }
}

/// Menu bar commands.
private struct ScoopyCommands: Commands {
    let downloads: DownloadsModel
    let router: WindowRouter

    var body: some Commands {
        CommandGroup(before: .windowList) {
            Button("Downloads") { router.showDownloads() }
                .keyboardShortcut("1", modifiers: [.command])
            Button("Browser") { router.showBrowser() }
                .keyboardShortcut("2", modifiers: [.command])
            Divider()
        }

        CommandGroup(after: .newItem) {
            Button("Download Link from Clipboard") {
                if let text = NSPasteboard.general.string(forType: .string) {
                    downloads.add(text: text)
                }
            }
            .keyboardShortcut("v", modifiers: [.command, .shift])

            Button("Choose Quality for Link from Clipboard…") {
                if let text = NSPasteboard.general.string(forType: .string) {
                    downloads.add(text: text, forceChoice: true)
                }
            }
            .keyboardShortcut("v", modifiers: [.command, .shift, .option])

            Divider()

            Button("Guided Browser") { router.showBrowser() }
                .keyboardShortcut("b", modifiers: [.command, .shift])
        }

        CommandMenu("Downloads") {
            Button("Resume All") { downloads.resumeAll() }
                .keyboardShortcut("r", modifiers: [.command, .option])
            Button("Pause All") { downloads.pauseAll() }
                .keyboardShortcut("p", modifiers: [.command, .option])
            Divider()
            Button("Clear Finished") { downloads.clearFinished() }
                .keyboardShortcut("k", modifiers: [.command])
        }
    }
}
