#if DEBUG
import AppKit
import ScoopyCore
import SwiftData
import SwiftUI

/// Debug-only: `-render-snapshots <directory>` draws key screens with sample data into PNGs and quits.
/// Used to review the UI without screen-recording permission.
@MainActor
enum SnapshotRenderer {
    static var outputDirectory: URL? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-render-snapshots"), index + 1 < arguments.count else { return nil }
        return URL(filePath: arguments[index + 1])
    }

    static func renderAndQuit(to directory: URL) {
        Task {
            guard let container = try? ModelContainer(for: DownloadRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)) else {
                NSApp.terminate(nil)
                return
            }
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                let suffix = appearance == .aqua ? "light" : "dark"
                let model = PreviewData.model()
                await render(
                    MainView()
                        .environment(model)
                        .environment(PreviewData.clipboard(for: model, suggestion: true))
                        .environment(WindowRouter())
                        .environment(GuidedBrowserModel())
                        .modelContainer(container),
                    size: CGSize(width: 1100, height: 640), appearance: appearance,
                    to: directory.appending(path: "downloads-\(suffix).png")
                )
                await render(
                    GuidedBrowserView()
                        .environment(PreviewData.model())
                        .environment(GuidedBrowserModel()),
                    size: CGSize(width: 1100, height: 640), appearance: appearance,
                    to: directory.appending(path: "browser-\(suffix).png")
                )
                await render(
                    QualityPickerSheet(choice: PreviewData.choice).environment(PreviewData.model(empty: true)),
                    size: CGSize(width: 520, height: 480), appearance: appearance,
                    to: directory.appending(path: "quality-\(suffix).png")
                )
            }
            NSApp.terminate(nil)
        }
    }

    private static func render(_ view: some View, size: CGSize, appearance: NSAppearance.Name, to url: URL) async {
        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: appearance)
        window.title = "Scoopy Video"
        window.toolbarStyle = .unified
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        // Give SwiftUI a moment to lay out, load toolbar items, and settle animations.
        try? await Task.sleep(for: .seconds(1.5))

        guard let frameView = window.contentView?.superview else { return }
        let bounds = frameView.bounds
        guard let bitmap = frameView.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        frameView.cacheDisplay(in: bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
        FileHandle.standardError.write(Data("rendered \(url.lastPathComponent)\n".utf8))
    }
}
#endif
