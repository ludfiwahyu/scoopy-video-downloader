import AppKit
import Observation
import SwiftUI

/// Brings the downloads list or the browser forward from places that have no SwiftUI view of
/// their own (Dock clicks, URL scheme, notifications). The browser opens as a tab of the main
/// window, so the main window always stays the downloads list.
@MainActor
@Observable
final class WindowRouter {
    static let downloadsWindowID = "main"
    static let browserWindowID = "browser"

    /// Captured from the first view that appears; stays valid after that view closes.
    @ObservationIgnored private var openWindow: OpenWindowAction?
    /// The downloads window, which the browser joins as a tab.
    @ObservationIgnored private weak var downloadsWindow: NSWindow?

    func register(_ action: OpenWindowAction) {
        if openWindow == nil {
            openWindow = action
        }
    }

    /// Brings the downloads list to the front, reopening the window if it was closed.
    func showDownloads() {
        show(Self.downloadsWindowID)
    }

    /// Opens the built-in browser in a tab next to the downloads list, or selects that tab.
    func showBrowser() {
        show(Self.browserWindowID)
    }

    /// Remembers the downloads window so the browser has something to tab with.
    func attachDownloadsWindow(_ window: NSWindow) {
        downloadsWindow = window
        prepareForTabbing(window)
    }

    /// Joins a newly opened browser window to the downloads window's tab group.
    func attachBrowserWindow(_ window: NSWindow) {
        prepareForTabbing(window)
        guard let downloadsWindow, downloadsWindow !== window, downloadsWindow.isVisible,
              !(downloadsWindow.tabbedWindows ?? []).contains(window) else { return }
        downloadsWindow.addTabbedWindow(window, ordered: .above)
        window.makeKeyAndOrderFront(nil)
    }

    private func prepareForTabbing(_ window: NSWindow) {
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "ScoopyVideo"
    }

    private func show(_ id: String) {
        openWindow?(id: id)
        NSApp.activate()
    }
}

/// Hands the hosting `NSWindow` to `onAttach` once the view is placed in a window.
struct WindowAccessor: NSViewRepresentable {
    let onAttach: (NSWindow) -> Void

    func makeNSView(context: Context) -> AccessorView {
        let view = AccessorView()
        view.onAttach = onAttach
        return view
    }

    func updateNSView(_ nsView: AccessorView, context: Context) {}

    final class AccessorView: NSView {
        var onAttach: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onAttach?(window) }
        }
    }
}
