import AppKit
import SafariServices
import ScoopyCore
import SwiftUI

/// Standard macOS settings window.
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Quality", systemImage: "slider.horizontal.3") { QualitySettings() }
            Tab("Post-Processing", systemImage: "wand.and.stars") { PostProcessingSettings() }
            Tab("Extensions", systemImage: "puzzlepiece.extension") { ExtensionSettings() }
        }
        .scenePadding()
        .frame(width: 520)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @Environment(DownloadsModel.self) private var downloads
    @AppStorage(SettingsKey.maxConcurrentDownloads) private var maxConcurrent = 3
    @AppStorage(SettingsKey.delayBetweenDownloads) private var delay = 0
    @AppStorage(SettingsKey.startAutomatically) private var startAutomatically = true
    @AppStorage(SettingsKey.notifyOnCompletion) private var notify = true
    @AppStorage(SettingsKey.watchClipboard) private var watchClipboard = true
    @State private var destination = AppSettings.destinationDirectory

    var body: some View {
        Form {
            LabeledContent("Save downloads to") {
                HStack {
                    Label(destination.lastPathComponent, systemImage: "folder")
                        .lineLimit(1)
                    Button("Choose…", action: chooseFolder)
                }
            }
            Toggle("Start downloads automatically", isOn: $startAutomatically)
            Stepper("Simultaneous downloads: \(maxConcurrent)", value: $maxConcurrent, in: 1...8)
            Stepper("Pause between downloads: \(delay) s", value: $delay, in: 0...60, step: 5)
            Toggle("Notify when downloads finish", isOn: $notify)
            Section {
                Toggle("Detect videos in copied links", isOn: $watchClipboard)
            } footer: {
                Text("When you copy a link anywhere, Scoopy checks it in the background and offers to download any video it finds. Nothing downloads until you choose to. Passwords copied from password managers are ignored.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: maxConcurrent) { downloads.applyQueueSettings() }
        .onChange(of: delay) { downloads.applyQueueSettings() }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = destination
        panel.prompt = String(localized: "Choose")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try AppSettings.setDestinationDirectory(url)
            destination = AppSettings.destinationDirectory
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

// MARK: - Quality

private struct QualitySettings: View {
    @AppStorage(SettingsKey.qualityPreference) private var quality = QualityPreference.best
    @AppStorage(SettingsKey.customMaxWidth) private var customWidth = 1920
    @AppStorage(SettingsKey.customMaxHeight) private var customHeight = 1080
    @AppStorage(SettingsKey.preferMP4) private var preferMP4 = true
    @AppStorage(SettingsKey.forceMP4) private var forceMP4 = false
    @AppStorage(SettingsKey.preferredLanguages) private var languages = ""

    var body: some View {
        Form {
            Section {
                Picker("Preferred quality", selection: $quality) {
                    Text("Best Available").tag(QualityPreference.best)
                    Text("Up to 4K").tag(QualityPreference.max2160p)
                    Text("Up to 1080p").tag(QualityPreference.max1080p)
                    Text("Up to 720p").tag(QualityPreference.max720p)
                    Text("Up to 480p").tag(QualityPreference.max480p)
                    Text("Up to 360p").tag(QualityPreference.max360p)
                    Text("Custom Limit").tag(QualityPreference.custom)
                    Divider()
                    Text("Ask Every Time").tag(QualityPreference.ask)
                }
                if quality == .custom {
                    LabeledContent("Maximum size") {
                        HStack(spacing: Spacing.xSmall) {
                            TextField("Width", value: $customWidth, format: .number.grouping(.never))
                                .frame(width: 70)
                            Text(verbatim: "×")
                                .accessibilityHidden(true)
                            TextField("Height", value: $customHeight, format: .number.grouping(.never))
                                .frame(width: 70)
                        }
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                    }
                }
            } footer: {
                Text("Hold ⌥ while clicking Download to choose the quality for a single link.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Prefer MP4 when resolutions are equal", isOn: $preferMP4)
                Toggle("Always use MP4, even at a lower resolution", isOn: $forceMP4)
            }

            Section {
                TextField("Preferred audio languages", text: $languages, prompt: Text("id, en"))
            } footer: {
                Text("Comma-separated language codes, in order. Used when a video offers several audio tracks.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Post-processing

private struct PostProcessingSettings: View {
    @AppStorage(SettingsKey.postProcessing) private var postProcessing = PostProcessingOption.none
    @AppStorage(SettingsKey.audioFormat) private var audioFormat = AudioFormatPreference.m4a
    @AppStorage(SettingsKey.downloadSubtitles) private var downloadSubtitles = false
    @AppStorage(SettingsKey.customFFmpegPath) private var customFFmpegPath = ""

    var body: some View {
        Form {
            Section {
                Picker("After downloading", selection: $postProcessing) {
                    Text("Keep Original Format").tag(PostProcessingOption.none)
                    Text("Convert to MP4").tag(PostProcessingOption.mp4)
                    Text("Extract Audio Only").tag(PostProcessingOption.audioOnly)
                }
                Picker("Audio format", selection: $audioFormat) {
                    Text("M4A (AAC)").tag(AudioFormatPreference.m4a)
                    Text("MP3").tag(AudioFormatPreference.mp3)
                    Text("Original").tag(AudioFormatPreference.original)
                }
                Toggle("Download subtitles when available", isOn: $downloadSubtitles)
            }

            Section("FFmpeg") {
                LabeledContent("Status") {
                    if let ffmpeg = FFmpegTranscoder.locate(customPath: customFFmpegPath) {
                        StatusLabel(text: ffmpeg.executableURL.path(percentEncoded: false), systemImage: "checkmark.circle.fill", tint: .green)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        StatusLabel(text: String(localized: "Not found"), systemImage: "exclamationmark.triangle.fill", tint: .orange)
                    }
                }
                HStack {
                    TextField("Custom location", text: $customFFmpegPath, prompt: Text("/opt/homebrew/bin/ffmpeg"))
                    Button("Choose…", action: chooseFFmpeg)
                }
                Text("FFmpeg combines separate audio and video, converts streams to MP4, and extracts audio. Install it with `brew install ffmpeg`. Without it, Scoopy still downloads MP4 streams using built-in macOS tools.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFFmpeg() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(filePath: "/opt/homebrew/bin")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        customFFmpegPath = url.path(percentEncoded: false)
    }
}

// MARK: - Extensions

private struct ExtensionSettings: View {
    static let extensionBundleID = "com.ludfiwahyu.ScoopyVideo.SafariExtension"
    @AppStorage(SettingsKey.useYtDlp) private var useYtDlp = true
    @AppStorage(SettingsKey.customYtDlpPath) private var customYtDlpPath = ""
    @State private var chromeInstallMessage: String?

    /// Copies the bundled extension somewhere the browser's folder picker can reach, reveals it,
    /// and opens the browser's extensions page.
    private func installChromeExtension() {
        guard let source = Bundle.main.url(forResource: "ChromeExtension", withExtension: nil) else {
            chromeInstallMessage = String(localized: "The extension isn’t included in this build.")
            return
        }
        let destination = AppSettings.destinationDirectory.appending(path: "Scoopy Chrome Extension")
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.copyItem(at: source, to: destination)
            NSWorkspace.shared.activateFileViewerSelecting([destination])
            chromeInstallMessage = String(localized: "Copied to “\(destination.path(percentEncoded: false))”. Select this folder with Load unpacked.")
        } catch {
            chromeInstallMessage = error.localizedDescription
            return
        }
        let browsers = ["com.google.Chrome", "company.thebrowser.Browser", "com.microsoft.edgemac", "com.brave.Browser"]
        if let extensionsPage = URL(string: "chrome://extensions"),
           let browser = browsers.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first {
            NSWorkspace.shared.open([extensionsPage], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Use yt-dlp for YouTube and 1,800+ other sites", isOn: $useYtDlp)
                LabeledContent("Status") {
                    if let backend = YtDlpBackend.locate(customPath: customYtDlpPath) {
                        StatusLabel(text: backend.executableURL.path(percentEncoded: false), systemImage: "checkmark.circle.fill", tint: .green)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        StatusLabel(text: String(localized: "Not found"), systemImage: "exclamationmark.triangle.fill", tint: .orange)
                    }
                }
                TextField("Custom location", text: $customYtDlpPath, prompt: Text(verbatim: "/opt/homebrew/bin/yt-dlp"))
            } header: {
                Text("Site Engine")
            } footer: {
                Text("yt-dlp asks each site which formats it offers (every resolution, codec and audio track) and keeps up with site changes. Install it with `brew install yt-dlp deno`. Download only videos you have the right to save.")
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Safari") {
                    Button("Open Safari Extension Settings") {
                        SFSafariApplication.showPreferencesForExtension(withIdentifier: Self.extensionBundleID)
                    }
                }
            } footer: {
                Text("Turn on Scoopy Video in Safari, then click its toolbar button or press ⌃⇧S to send the current page to Scoopy. Right-click a link to download it, or its audio only.")
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Chrome, Arc, Edge, Brave") {
                    Button("Install Extension…", action: installChromeExtension)
                }
                if let chromeInstallMessage {
                    Text(chromeInstallMessage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("The extension notices the videos a tab plays, including embedded players and streams on sites you're signed in to, and sends the one you pick to Scoopy. Click Install, then in the browser turn on Developer mode, choose Load unpacked, and select the “Scoopy Chrome Extension” folder.")
                    .foregroundStyle(.secondary)
            }

            Section("Other Apps") {
                Text(verbatim: "scoopy://add?url=<link>&postprocessing=mp4|audio")
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                Text("Any app or script can hand links to Scoopy with this URL scheme.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
