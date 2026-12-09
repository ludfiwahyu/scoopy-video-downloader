import QuickLookThumbnailing
import SwiftUI

/// Icon button that responds on press, not on release, with a subtle scale.
struct PressableIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PressableIconLabel(label: configuration.label, isPressed: configuration.isPressed)
    }
}

private struct PressableIconLabel<Label: View>: View {
    let label: Label
    let isPressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        label
            .font(.body.weight(.medium))
            .frame(width: 28, height: 28)
            .contentShape(.circle)
            .background(.quaternary.opacity(isHovered || isPressed ? 1 : 0), in: .circle)
            .scaleEffect(isPressed && !reduceMotion ? 0.92 : 1)
            .animation(Motion.resolved(Motion.snappy, reduceMotion: reduceMotion), value: isPressed)
            .onHover { hovering in
                withAnimation(Motion.resolved(Motion.snappy, reduceMotion: reduceMotion)) {
                    isHovered = hovering
                }
            }
    }
}

extension ButtonStyle where Self == PressableIconButtonStyle {
    static var pressableIcon: PressableIconButtonStyle { PressableIconButtonStyle() }
}

/// Small tag such as "1080p" or "MP4".
struct TagChip: View {
    let text: String
    var tint: Color = .primary

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(tint.opacity(tint == .primary ? 0.85 : 1))
            .padding(.horizontal, Spacing.small - 2)
            .padding(.vertical, Spacing.xxSmall)
            .background(tint.opacity(tint == .primary ? 0.08 : 0.12), in: .capsule)
    }
}

/// Status line whose color lives on the icon; the text stays neutral for contrast.
struct StatusLabel: View {
    let text: String
    let systemImage: String
    let tint: Color

    var body: some View {
        Label {
            Text(text)
                .foregroundStyle(.secondary)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
        }
        .font(.caption)
    }
}

/// Thumbnail with a placeholder that matches its final size, so rows don't jump.
/// A finished video's own frame wins over the page's remote image: it works offline,
/// and sites without a preview image still get one.
struct ThumbnailView: View {
    let url: URL?
    var fileURL: URL?
    var isAudio = false
    var size = CGSize(width: 96, height: 54)

    @State private var localImage: CGImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Radius.small)
                .fill(.quaternary)
            if let localImage {
                Image(decorative: localImage, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().aspectRatio(contentMode: .fill)
                    } else {
                        placeholderIcon
                    }
                }
            } else {
                placeholderIcon
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: Radius.small))
        .accessibilityHidden(true)
        .task(id: fileURL) { await loadLocalThumbnail() }
    }

    private func loadLocalThumbnail() async {
        guard !isAudio, let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else {
            localImage = nil
            return
        }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(
            fileAt: fileURL, size: size, scale: scale, representationTypes: .thumbnail
        )
        localImage = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
    }

    private var placeholderIcon: some View {
        Image(systemName: isAudio ? "waveform" : "play.rectangle")
            .font(.title3)
            .foregroundStyle(.tertiary)
    }
}

/// Formatting helpers for sizes, speeds, and durations.
enum Formatters {
    static func bytes(_ value: Int64) -> String {
        value.formatted(.byteCount(style: .file))
    }

    static func speed(_ bytesPerSecond: Double) -> String {
        String(localized: "\(Int64(bytesPerSecond).formatted(.byteCount(style: .file)))/s")
    }

    static func remaining(_ seconds: TimeInterval) -> String {
        let duration = Duration.seconds(seconds.rounded())
        let formatted = duration.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
        return String(localized: "\(formatted) left")
    }
}
