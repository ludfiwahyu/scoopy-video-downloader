# Prompt: Build "Scoopy Video" (macOS video downloader)

> Salin semua isi di bawah garis ini ke sesi Claude Code baru yang dibuka di `/Users/ludfiwahyu/Code/OpenSource/ReverseEngineering/scoopy-video`. Buat proyek Xcode di folder ini.

---

## 0. Persiapan wajib (kerjakan dulu, jangan lanjut sebelum selesai)

1. Pastikan plugin & skill berikut aktif. Cek dengan `/plugin` dan daftar skill di sesi ini:
   - `caveman@caveman` (enabled)
   - `andrej-karpathy-skills@karpathy-skills` (enabled)
   - `xcode-integration` (skills: `swiftui-specialist`, `swiftui-whats-new-27`, `accessibility-*`, `modernize-tests`, `device-interaction`)
   - skill user: `impeccable`, `codebase-memory`, `graphify`
   Kalau ada yang belum aktif: aktifkan lewat `/plugin`, lalu **restart sesi**.
2. Install skill Apple Design untuk UI/UX:
   ```bash
   npx skills add https://github.com/emilkowalski/skills --skill apple-design
   ```
   Skill ini **sudah terpasang** di `scoopy-video/.claude/skills/apple-design/SKILL.md`. Cukup pastikan skill-nya terbaca; jalankan perintah di atas hanya kalau file itu hilang.
   Setelah terpasang, **baca SKILL.md apple-design sampai habis** sebelum menulis kode UI, dan ikuti aturannya untuk semua keputusan visual (spacing, typography, motion, hierarchy, materials).
   Catatan: contoh di skill ini ditulis untuk web (CSS/Pointer Events/rAF). Terapkan **prinsipnya** di SwiftUI:
   - spring → `.animation(.spring(...))` / `withAnimation(.smooth)`
   - respon saat pointer ditekan → `ButtonStyle` dengan `configuration.isPressed`
   - gesture 1:1 dan meneruskan kecepatan → `DragGesture` + `predictedEndTranslation`
   - material → `.glassEffect` / `Material`
   - reduced motion → `@Environment(\.accessibilityReduceMotion)`

   Jangan menyalin CSS/JS-nya.
3. Konfirmasi ke saya daftar plugin/skill yang aktif, baru mulai Fase 1.

## 1. Konteks

Saya sudah membuat analisis arsitektur sebuah downloader video macOS komersial (read-only static analysis). Dokumennya:

- `/Users/ludfiwahyu/Code/OpenSource/ReverseEngineering/rea-downie4/HOW-IT-WORKS.md` (alur end-to-end)
- `/Users/ludfiwahyu/Code/OpenSource/ReverseEngineering/rea-downie4/findings.md` (model tipe, format, preferensi)

Baca kedua file itu **hanya untuk memahami arsitektur dan perilaku** (pipeline, model kualitas, aturan seleksi).

**Aturan clean-room (wajib):**
- Jangan buka folder `decompile/`, `deep/`, atau `static/`. Jangan menyalin pseudocode, nama kelas `XU*`, string, atau regex dari binary.
- Semua nama, kode, regex, teks UI, dan ikon ditulis dari nol dengan desain Scoopy sendiri.
- HLS, DASH, dan HTML parsing diimplementasikan dari spesifikasi publik (RFC 8216, ISO/IEC 23009-1, HTML spec).
- **Di luar scope:** bypass DRM (manifest dengan `EXT-X-KEY METHOD=SAMPLE-AES`/FairPlay atau DASH `ContentProtection` → tolak dengan pesan jelas), token anti-bot / signature YouTube, licensing.

## 2. Produk

**Scoopy Video** adalah app macOS native untuk menyimpan video/audio dari halaman web: user cukup paste/drag URL, app mendeteksi media-nya, memilih kualitas terbaik sesuai preferensi, lalu mengunduh dan (opsional) mengonversi.

- Platform: **macOS 26+**, Swift 6 (strict concurrency), SwiftUI, Liquid Glass.
- Bundle ID: `com.ludfiwahyu.ScoopyVideo`. URL scheme: `scoopy://`.
- Sandbox: `network.client`, `files.user-selected.read-write`, `files.downloads.read-write`, app group untuk berbagi data dengan ekstensi.

## 3. Arsitektur (versi Scoopy dari pipeline di HOW-IT-WORKS.md)

```
Input (paste / drag-drop / scoopy:// / Safari extension)
  → LinkIntake            normalisasi URL, dedupe, cookies + referer
  → ExtractorRegistry     extractor pertama yang canHandle(url) == true (urut berdasarkan priority)
  → GenericPageExtractor  fallback: scan HTML (<video>/<source>, og:video, JSON-LD VideoObject, URL .m3u8/.mpd)
  → GuidedBrowser         fallback terakhir: WKWebView + user script yang menangkap request media (fetch/XHR/PerformanceObserver)
  → [MediaVariant]        HTTP file / HLS / DASH / separate audio+video / subtitle
  → QualitySelector       filter berdasarkan preferensi → sort (resolusi, lalu skor format) → pilih audio
  → DownloadEngine        chunked HTTP Range, HLS segments (+AES-128), DASH segments, resume
  → PostProcessor         mux / convert via ffmpeg (bundled, build LGPL) → file final
```

### Kontrak inti (tulis versimu sendiri, ini hanya bentuknya)

```swift
protocol MediaExtractor: Sendable {
    static var id: String { get }
    static var priority: ExtractorPriority { get }
    static func canHandle(_ url: URL) -> Bool
    func extract(from request: ExtractionRequest) async throws -> ExtractionResult
}

enum MediaFormat: String, Codable, Sendable { case mp4, m4a, mp3, webm, mkv, hls, dash, ts, ... }

struct MediaVariant: Identifiable, Hashable, Sendable {
    // width, height, bitrate, frameRate, codecs, format, estimatedSize,
    // source: .http(URL) | .hls(URL) | .dash(URL) | .separate(video:, audio:)
    // headers: [String: String], isLive
}
```

- Registry dibangun dari array statis yang eksplisit (tanpa runtime class scanning).
- Setiap extractor punya fixture HTML/JSON/M3U8/MPD sendiri di folder test.

### Aturan seleksi kualitas
- Preferensi: `best`, `max2160p`, `max1080p`, `max720p`, `max480p`, `max360p`, `ask`, `custom(width,height)`.
- Filter berdasarkan batas resolusi, lalu sort: resolusi tertinggi dulu. Kalau resolusinya sama, pakai skor format (MP4 > MKV > HLS > DASH > WebM > lainnya).
- Toggle "Prefer MP4" dan "Force MP4"; audio format `m4a | mp3 | original`; bahasa audio/subtitle pilihan user.
- `ask` atau ⌥-klik Download → tampilkan sheet pemilihan kualitas.
- Seleksi berjalan di luar main actor; UI hanya menerima hasil (`.selected | .none | .cancelled`).

### HLS / DASH
- HLS: master playlist (`EXT-X-STREAM-INF`, `EXT-X-MEDIA` audio/subs, `EXT-X-DEFINE`), byte-range, AES-128, live (tanpa `EXT-X-ENDLIST`) ditandai sebagai live dan default-nya ditolak. Kalau parser native gagal, fallback ke ffmpeg.
- DASH: static MPD saja; `SegmentTemplate` (`$RepresentationID$`, `$Number$`, `$Time$`), `SegmentTimeline`, `SegmentList`, `SegmentBase`; video dan audio terpisah lalu di-mux.

### Download engine
- `actor DownloadQueue`: maksimal N download paralel (default 3), prioritas, pause/resume/retry dengan backoff, jeda opsional antar download.
- Chunked parallel Range request untuk file HTTP besar; file parsial `.scoopypart` bisa di-resume setelah app restart.
- Progress dikirim lewat `AsyncStream`; tidak pakai Combine.

## 4. Struktur proyek

```
ScoopyVideo/
├── ScoopyVideo/                      (app target)
│   ├── App/                          ScoopyVideoApp.swift, AppEnvironment.swift, URL scheme handling
│   ├── Features/
│   │   ├── Downloads/                DownloadsView, DownloadRow, DownloadsModel
│   │   ├── AddLink/                  paste/drag-drop field, LinkIntake UI
│   │   ├── QualityPicker/            sheet pemilihan kualitas
│   │   ├── GuidedBrowser/            WKWebView + daftar media yang tertangkap
│   │   └── Settings/                 General, Quality, Post-processing, Extensions
│   ├── DesignSystem/                 tokens, komponen reusable (mengikuti skill apple-design)
│   └── Resources/                    Assets.xcassets, Localizable.xcstrings (en, id)
├── Packages/ScoopyCore/              (Swift Package lokal; tanpa import SwiftUI/AppKit)
│   └── Sources/ScoopyCore/
│       ├── Intake/  Extraction/  Extractors/  Streams/HLS/  Streams/DASH/
│       ├── Selection/  Download/  PostProcessing/  Persistence/
│   └── Tests/ScoopyCoreTests/        Swift Testing + fixtures
├── ScoopySafariExtension/            Safari Web Extension (MV3): kirim {url, cookies, postprocessing} ke app
└── ScoopyVideoUITests/               XCUIAutomation
```

## 5. UI/UX (wajib mengikuti skill apple-design + HIG)

- Satu window utama: `NavigationSplitView`. Sidebar berisi All, Active, Completed, Failed. Detail berisi list download.
- Toolbar: field "Paste a link" + tombol Download (`.glassProminent`), Guided Browser, filter. Pakai Liquid Glass hanya untuk layer kontrol/navigasi, bukan untuk konten.
- Empty state: `ContentUnavailableView` dengan ajakan drag-drop atau paste (⌘V di mana saja langsung menambah link).
- Download row: thumbnail, judul, situs, chip kualitas (mis. "1080p · MP4 · 245 MB"), progress, kecepatan + ETA, aksi Pause/Resume/Reveal in Finder (muncul saat hover dan di context menu).
- Quality picker sheet: daftar variant yang dikelompokkan Video, Audio, Subtitle, dengan rekomendasi yang ditandai.
- Settings: `Settings { TabView }` standar macOS.
- Font, warna, dan materials semantic; SF Symbols; Dynamic Type; Dark Mode; VoiceOver label di semua kontrol yang hanya berisi ikon; motion halus dan tetap menghormati Reduce Motion.
- Notifikasi sistem saat download selesai atau gagal; badge Dock untuk jumlah download aktif.

## 6. Standar kode

- Swift API Design Guidelines, 4 spasi, satu tipe per file, `// MARK: -`.
- `@Observable` + `@MainActor` untuk model UI, `actor` untuk state bersama, `async/await` di semua tempat, tanpa Combine, tanpa force unwrap.
- Dependency injection lewat protocol (`HTTPClient`, `FileStore`, `Transcoder`) supaya bisa di-test.
- Error diketik (`ScoopyError`) dengan pesan yang bisa dilokalisasi dan ramah user.
- Logging dengan `os.Logger` per subsystem/category.
- Test pakai Swift Testing: parser HLS/DASH, GenericPageExtractor, QualitySelector (tabel kasus), resume download (mock HTTP).

## 7. Fase kerja (selesaikan satu fase, build + test hijau, lalu laporkan sebelum lanjut)

1. **Fondasi**: buat proyek Xcode, package ScoopyCore, DesignSystem, shell UI kosong dengan Liquid Glass toolbar, Settings.
2. **Direct HTTP**: LinkIntake → HTTP file → DownloadQueue (chunked + resume) → list progress di UI.
3. **HLS + DASH**: parser, download segment, mux dengan ffmpeg, QualitySelector, dan Quality picker sheet.
4. **Extraction**: ExtractorRegistry, GenericPageExtractor, satu extractor contoh untuk player embed populer (JW Player config JSON), plus fixtures.
5. **Guided Browser**: WKWebView dengan penangkapan media dan daftar hasil yang bisa diunduh.
6. **Integrasi**: URL scheme `scoopy://`, Safari Web Extension, notifikasi, badge Dock, persistence riwayat (SwiftData).
7. **Polish**: audit dengan skill `accessibility-*` dan `apple-design`, lokalisasi en/id, profiling download (xctrace).

Di setiap fase: pakai `BuildProject`, `RunAllTests`, dan `RenderPreview` dari xcode-tools untuk verifikasi. Jangan klaim selesai tanpa build dan test yang hijau.
