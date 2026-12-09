import ScoopyCore
import SwiftUI

/// Lets the user pick a rendition when the preference is "Ask" or the Download button was ⌥-clicked.
struct QualityPickerSheet: View {
    @Environment(DownloadsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let choice: PendingChoice

    @State private var selectedID: MediaVariant.ID?
    @State private var postProcessing: PostProcessingOption = .none

    private var videoOptions: [MediaVariant] { choice.options.filter(\.hasVideo) }
    private var audioOptions: [MediaVariant] { choice.options.filter(\.isAudioOnly) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(Spacing.xLarge)

            List(selection: $selectedID) {
                if !videoOptions.isEmpty {
                    Section("Video") {
                        ForEach(Array(videoOptions.enumerated()), id: \.element.id) { index, variant in
                            QualityOptionRow(variant: variant, isRecommended: index == 0)
                                .tag(variant.id)
                        }
                    }
                }
                if !audioOptions.isEmpty {
                    Section("Audio Only") {
                        ForEach(audioOptions) { variant in
                            QualityOptionRow(variant: variant, isRecommended: false)
                                .tag(variant.id)
                        }
                    }
                }
            }
            .listStyle(.inset)
            .frame(minHeight: 220)

            footer
                .padding(Spacing.large)
        }
        .frame(width: 520, height: 480)
        .onAppear {
            selectedID = choice.options.first?.id
            postProcessing = choice.postProcessing
        }
        .onChange(of: selectedID) { _, id in
            // Picking an audio rendition implies the user wants audio only.
            if let id, audioOptions.contains(where: { $0.id == id }) {
                postProcessing = .audioOnly
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: Spacing.medium) {
            ThumbnailView(url: choice.result.thumbnailURL, size: CGSize(width: 112, height: 63))
            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                Text("Choose a Quality")
                    .font(.title3.weight(.semibold))
                Text(choice.result.title)
                    .font(.body)
                    .lineLimit(2)
                Text(choice.result.siteName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack {
            Picker("Save as", selection: $postProcessing) {
                Text("Original Format").tag(PostProcessingOption.none)
                Text("MP4 Video").tag(PostProcessingOption.mp4)
                Text("Audio Only").tag(PostProcessingOption.audioOnly)
            }
            .fixedSize()

            Spacer()

            Button("Cancel", role: .cancel) {
                model.cancelChoice(choice)
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Button("Download") {
                guard let variant = choice.options.first(where: { $0.id == selectedID }) else { return }
                model.choose(variant, for: choice, postProcessing: postProcessing)
                dismiss()
            }
            .buttonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(selectedID == nil)
        }
    }
}

private struct QualityOptionRow: View {
    let variant: MediaVariant
    let isRecommended: Bool

    var body: some View {
        HStack(spacing: Spacing.medium) {
            Image(systemName: variant.isAudioOnly ? "waveform" : "film")
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                Text(title)
                    .font(.body.weight(.medium))
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer()
            if isRecommended {
                TagChip(text: String(localized: "Best"), tint: .accentColor)
            }
            if let size = variant.estimatedSize {
                Text(Formatters.bytes(size))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, Spacing.xxSmall)
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        if variant.isAudioOnly {
            return [variant.label, variant.language].compactMap { $0 }.first ?? String(localized: "Audio")
        }
        return variant.resolutionLabel ?? variant.label ?? String(localized: "Unknown resolution")
    }

    private var details: String {
        // The title already shows the resolution, so details start with the format.
        var parts = [variant.format == .hls ? "HLS" : variant.format == .dash ? "DASH" : variant.format.rawValue.uppercased()]
        if let bitrate = variant.bitrate {
            parts.append(bitrate >= 1_000_000
                ? String(format: "%.1f Mbps", Double(bitrate) / 1_000_000)
                : "\(bitrate / 1000) kbps")
        }
        if let width = variant.width, let height = variant.height {
            parts.append("\(width)×\(height)")
        }
        if let frameRate = variant.frameRate {
            parts.append(String(localized: "\(Int(frameRate.rounded())) fps"))
        }
        if let codec = variant.videoCodec ?? variant.audioCodec {
            parts.append(codec)
        }
        return parts.joined(separator: " · ")
    }
}

#Preview {
    QualityPickerSheet(choice: PreviewData.choice)
        .environment(PreviewData.model(empty: true))
}
