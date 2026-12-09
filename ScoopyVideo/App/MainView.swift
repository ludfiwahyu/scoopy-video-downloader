import SwiftUI

/// The main window: the download library. The built-in browser opens next to it as a tab
/// (⌘1 / ⌘2).
struct MainView: View {
    @Environment(WindowRouter.self) private var router
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        DownloadsView()
            .background(WindowAccessor { router.attachDownloadsWindow($0) })
            .onAppear { router.register(openWindow) }
    }
}
