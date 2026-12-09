import AppKit
import SwiftUI

/// Toolbar field for pasting a link, with the primary Download action beside it.
struct AddLinkField: View {
    @Environment(DownloadsModel.self) private var model
    @State private var text = ""
    @State private var showsInvalidLink = false
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Spacing.small) {
            HStack(spacing: Spacing.small) {
                Image(systemName: "link")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Paste a link to download", text: $text)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit { submit(forceChoice: false) }
                    .accessibilityIdentifier("linkField")
            }
            .padding(.horizontal, Spacing.medium)
            .frame(minWidth: 220, idealWidth: 380, maxWidth: 520, minHeight: 28)
            .background(.background.secondary, in: .capsule)
            .overlay {
                Capsule().strokeBorder(showsInvalidLink ? Color.red.opacity(0.7) : .clear, lineWidth: 1)
            }
            .scoopyAnimation(Motion.snappy, value: showsInvalidLink)

            Button {
                submit(forceChoice: NSEvent.modifierFlags.contains(.option))
            } label: {
                Label("Download", systemImage: "arrow.down")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.glassProminent)
            .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            .help("Download (⌥-click to choose quality)")
            .accessibilityIdentifier("downloadButton")
        }
    }

    private func submit(forceChoice: Bool) {
        guard model.add(text: text, forceChoice: forceChoice) else {
            showsInvalidLink = true
            AccessibilityNotification.Announcement(String(localized: "No link found in the text")).post()
            Task {
                try? await Task.sleep(for: .seconds(1.2))
                showsInvalidLink = false
            }
            return
        }
        text = ""
        isFocused = false
    }
}
