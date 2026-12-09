import ScoopyCore
import SwiftUI

/// Floating offer to download media found in a copied link. Lives on the glass control layer,
/// above the list, and slides down from the toolbar it relates to.
struct ClipboardSuggestionBanner: View {
    @Environment(ClipboardWatcher.self) private var clipboard
    let suggestion: ClipboardSuggestion

    var body: some View {
        HStack(spacing: Spacing.medium) {
            ThumbnailView(
                url: suggestion.result.thumbnailURL,
                isAudio: suggestion.media?.primary.isAudioOnly ?? false,
                size: CGSize(width: 64, height: 36)
            )

            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                Text("Video found in copied link")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(suggestion.result.title)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(details)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !availableQualities.isEmpty {
                    HStack(spacing: Spacing.xSmall) {
                        ForEach(availableQualities, id: \.self) { label in
                            TagChip(text: label)
                        }
                    }
                    .padding(.top, Spacing.xxSmall)
                }
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: Spacing.small)

            Button("Choose…") { clipboard.download(forceChoice: true) }
                .buttonStyle(.glass)
                .help("Choose the quality before downloading")

            Button("Download") { clipboard.download() }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.return, modifiers: [.command])

            Button("Dismiss", systemImage: "xmark") { clipboard.dismiss() }
                .labelStyle(.iconOnly)
                .buttonStyle(.pressableIcon)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, Spacing.large)
        .padding(.vertical, Spacing.medium)
        .glassEffect(.regular, in: .rect(cornerRadius: Radius.large))
        .padding(.horizontal, Spacing.large)
        .padding(.top, Spacing.small)
        .accessibilityAddTraits(.isModal)
    }

    /// Distinct resolutions on offer, best first, plus "Audio" when there's an audio-only stream.
    private var availableQualities: [String] {
        let variants = suggestion.result.variants.filter { !$0.isLive }
        let heights = Set(variants.filter(\.hasVideo).compactMap { variant in
            variant.height.map { min($0, variant.width ?? $0) }
        })
        var labels = heights.sorted(by: >).prefix(6).map { lines -> String in
            switch lines {
            case 2000...: return "4K"
            case 1400..<2000: return "1440p"
            default: return "\(lines)p"
            }
        }
        if variants.contains(where: \.isAudioOnly) {
            labels.append(String(localized: "Audio"))
        }
        return labels
    }

    private var details: String {
        var parts = [suggestion.result.siteName]
        if let media = suggestion.media {
            parts.append(media.summary)
            if let size = media.estimatedSize {
                parts.append(Formatters.bytes(size))
            }
        } else {
            let count = suggestion.result.variants.count
            parts.append(String(localized: "\(count) qualities available"))
        }
        return parts.joined(separator: " · ")
    }
}

/// Shown when a copied link's video only appears inside a browser session (e.g. behind a sign-in).
struct ClipboardBrowserHintBanner: View {
    @Environment(ClipboardWatcher.self) private var clipboard
    @Environment(WindowRouter.self) private var router
    let link: IncomingLink

    var body: some View {
        HStack(spacing: Spacing.medium) {
            Image(systemName: "lock.rectangle.on.rectangle")
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 36)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                Text("This page needs you to sign in")
                    .font(.headline)
                Text("\(link.url.host() ?? "") · Sign in once in the Guided Browser; Scoopy remembers it for next time.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: Spacing.small)

            Button("Open in Guided Browser") {
                clipboard.openBrowserHint()
                router.showBrowser()
            }
            .buttonStyle(.glassProminent)

            Button("Dismiss", systemImage: "xmark") { clipboard.dismissBrowserHint() }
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
