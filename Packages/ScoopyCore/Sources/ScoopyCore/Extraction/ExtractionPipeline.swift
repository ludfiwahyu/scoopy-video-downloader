import Foundation

/// Resolves a link into media, trying (in order) a matching extractor, content sniffing,
/// a scan of the page HTML, and finally embedded iframes.
public struct ExtractionPipeline: Sendable {
    private let http: any HTTPClient
    private let registry: ExtractorRegistry
    private let externalBackend: @Sendable () -> (any ExternalExtractionBackend)?
    private let pageRenderer: (any PageRenderer)?
    private let maxIframeDepth = 1

    /// - Parameter externalBackend: yt-dlp, if installed. Used first for sites it specialises in
    ///   (YouTube, Vimeo, …) and as a last resort when Scoopy's own extractors find nothing.
    public init(
        http: any HTTPClient,
        registry: ExtractorRegistry = .standard,
        externalBackend: @escaping @Sendable () -> (any ExternalExtractionBackend)? = { nil },
        pageRenderer: (any PageRenderer)? = nil
    ) {
        self.http = http
        self.registry = registry
        self.externalBackend = externalBackend
        self.pageRenderer = pageRenderer
    }

    public func extract(_ request: ExtractionRequest) async throws -> ExtractionResult {
        let backend = externalBackend()
        if EmbedResolver.isEmbed(request.url) {
            return try await extractEmbed(request, backend: backend)
        }
        if let backend, backend.prefers(request.url) {
            Log.extraction.debug("Using yt-dlp for \(request.url.absoluteString, privacy: .public)")
            return try await backend.extract(request)
        }
        do {
            return try await extract(request, depth: 0)
        } catch let ownError as ScoopyError where (ownError == .noMediaFound || ownError == .needsBrowser) && backend != nil {
            // Scoopy's extractors found nothing; yt-dlp knows many more sites.
            Log.extraction.debug("Falling back to yt-dlp for \(request.url.absoluteString, privacy: .public)")
            guard let backend else { throw ownError }
            do {
                return try await backend.extract(request)
            } catch ScoopyError.loginRequired {
                // yt-dlp knows the site and says the video is behind a sign-in.
                throw ScoopyError.loginRequired
            } catch {
                // yt-dlp not knowing the site says less than our own finding.
                throw ownError
            }
        }
    }

    // MARK: - Embeds

    /// Finds the original video behind an embedded player, trying its canonical page first and
    /// the embed itself last. The embedding page travels along as referer, which private
    /// (domain-restricted) players require.
    private func extractEmbed(_ request: ExtractionRequest, backend: (any ExternalExtractionBackend)?) async throws -> ExtractionResult {
        var lastError: Error = ScoopyError.noMediaFound
        for candidate in EmbedResolver.originals(for: request.url) ?? [request.url] {
            let candidateRequest = ExtractionRequest(url: candidate, referer: request.referer, cookies: request.cookies)
            // Scoopy's own extractors (JW Player, HLS manifests…) go first when they know the URL.
            let handledHere = registry.extractorType(for: candidate).map { $0.priority > .direct } ?? false
            do {
                if !handledHere, let backend, backend.prefers(candidate) || candidate == request.url {
                    Log.extraction.debug("Resolving embed via yt-dlp: \(candidate.absoluteString, privacy: .public)")
                    return try await backend.extract(candidateRequest)
                }
                return try await extract(candidateRequest, depth: maxIframeDepth)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    // MARK: - Steps

    private func extract(_ request: ExtractionRequest, depth: Int) async throws -> ExtractionResult {
        try Task.checkCancellation()

        // URLs that merely look like files (e.g. wiki pages named "Clip.webm") are verified
        // by content type below instead of trusting the extension.
        if let extractorType = registry.extractorType(for: request.url), extractorType.priority > .direct {
            Log.extraction.debug("Using \(extractorType.id, privacy: .public) for \(request.url.absoluteString, privacy: .public)")
            return try await extractorType.init(http: http).extract(from: request)
        }

        let html: String
        let pageURL: URL
        if let pageSource = request.pageSource {
            html = pageSource
            pageURL = request.url
        } else {
            let (response, body) = try await http.stream(for: URLRequest.make(url: request.url, headers: request.headers))
            if response.statusCode == 401 {
                throw ScoopyError.loginRequired
            }
            guard (200..<300).contains(response.statusCode) else {
                throw ScoopyError.httpStatus(response.statusCode)
            }
            pageURL = response.url ?? request.url
            // Being redirected to a sign-in page means the content is behind a login.
            if SignInDetector.isSignInURL(pageURL) && !SignInDetector.isSignInURL(request.url) {
                throw ScoopyError.loginRequired
            }

            // The link may serve media even though its URL doesn't look like it.
            // Progressive files are not read here; the download engine fetches them later.
            if let mime = response.mimeType, let format = MediaFormat(mimeType: mime), format.kind != .subtitle {
                let data = (format == .hls || format == .dash) ? try await collect(body) : Data()
                return try await sniffedMediaResult(request: request.with(url: pageURL, referer: nil), format: format, data: data, size: response.expectedContentLength)
            }
            html = String(decoding: try await collect(body), as: UTF8.self)
        }

        return try await scanPage(html, pageURL: pageURL, request: request, depth: depth)
    }

    /// Reads a response body, stopping at a size no web page should reach.
    private func collect(_ body: AsyncThrowingStream<Data, Error>, limit: Int = 16 * 1024 * 1024) async throws -> Data {
        var data = Data()
        for try await chunk in body {
            data.append(chunk)
            if data.count > limit { break }
        }
        return data
    }

    private func sniffedMediaResult(request: ExtractionRequest, format: MediaFormat, data: Data, size: Int64) async throws -> ExtractionResult {
        switch format {
        case .hls:
            let playlist = try HLSParser.parse(String(decoding: data, as: UTF8.self), baseURL: request.url)
            let variants = HLSVariantBuilder.variants(from: playlist, playlistURL: request.url, headers: request.headers)
            return ExtractionResult(title: request.url.deletingPathExtension().lastPathComponent, pageURL: request.url, variants: variants, extractorID: HLSManifestExtractor.id)
        case .dash:
            let variants = try DASHParser.parse(data, manifestURL: request.url, headers: request.headers)
            return ExtractionResult(title: request.url.deletingPathExtension().lastPathComponent, pageURL: request.url, variants: variants, extractorID: DASHManifestExtractor.id)
        default:
            return DirectFileExtractor.result(for: request, format: format, size: size > 0 ? size : nil)
        }
    }

    private func scanPage(_ html: String, pageURL: URL, request: ExtractionRequest, depth: Int) async throws -> ExtractionResult {
        let scan = HTMLScanner.scan(html, pageURL: pageURL)
        let pageRequest = request.with(url: pageURL, referer: pageURL)
        let title = scan.title ?? pageURL.host() ?? String(localized: "Untitled")

        // Embedded JW Player media referenced anywhere on the page.
        if let mediaID = JWPlayerExtractor.mediaIDs(in: html).first {
            if var result = try? await JWPlayerExtractor(http: http).extract(mediaID: mediaID, request: pageRequest) {
                result.pageURL = pageURL
                result.thumbnailURL = result.thumbnailURL ?? scan.thumbnailURL
                return result
            }
        }

        if !scan.candidates.isEmpty {
            let variants = try await MediaResolver(http: http).variants(for: scan.candidates, headers: pageRequest.headers)
            if !variants.isEmpty {
                return ExtractionResult(
                    title: title,
                    pageURL: pageURL,
                    thumbnailURL: scan.thumbnailURL,
                    variants: variants,
                    subtitles: scan.subtitles,
                    extractorID: "generic"
                )
            }
        }

        // Embedded players: look up the original video (YouTube, Vimeo, …).
        for embed in scan.embedURLs.prefix(3) {
            let embedRequest = ExtractionRequest(url: embed, referer: pageURL, cookies: request.cookies)
            if var result = try? await extractEmbed(embedRequest, backend: externalBackend()) {
                result.thumbnailURL = result.thumbnailURL ?? scan.thumbnailURL
                return result
            }
        }

        // Follow other embedded pages one level deep.
        if depth < maxIframeDepth {
            for iframeURL in scan.iframeURLs.prefix(4) {
                if var result = try? await extract(request.with(url: iframeURL, referer: pageURL), depth: depth + 1) {
                    result.pageURL = pageURL
                    if result.extractorID == "generic" || result.title == iframeURL.host() {
                        result.title = title
                    }
                    result.thumbnailURL = result.thumbnailURL ?? scan.thumbnailURL
                    return result
                }
            }
        }

        // A sign-in form instead of content is a login wall.
        if SignInDetector.hasPasswordField(html) {
            throw ScoopyError.loginRequired
        }
        // Pages built by JavaScript only show their video once scripts run: look inside them
        // with an invisible browser before giving up.
        if HTMLScanner.isScriptRenderedShell(html) {
            guard let pageRenderer, depth == 0 else { throw ScoopyError.needsBrowser }
            return try await renderAndScan(pageURL, request: request, renderer: pageRenderer)
        }
        throw ScoopyError.noMediaFound
    }

    // MARK: - Rendered pages

    private func renderAndScan(_ pageURL: URL, request: ExtractionRequest, renderer: any PageRenderer) async throws -> ExtractionResult {
        Log.extraction.debug("Rendering \(pageURL.absoluteString, privacy: .public)")
        let page = try await renderer.render(pageURL, referer: request.referer)

        for embed in page.embedURLs.prefix(3) {
            let embedRequest = ExtractionRequest(url: embed, referer: page.finalURL, cookies: page.cookies(for: embed))
            if let result = try? await extractEmbed(embedRequest, backend: externalBackend()) {
                return result
            }
        }

        let candidates = page.mediaURLs
            .filter { !HTMLScanner.isLikelySegment($0) }
            .map { MediaCandidate(url: $0) }
        if let first = candidates.first {
            var headers = ["Referer": page.finalURL.absoluteString]
            if let cookies = page.cookies(for: first.url) {
                headers["Cookie"] = cookies
            }
            let variants = try await MediaResolver(http: http).variants(for: candidates, headers: headers)
            if !variants.isEmpty {
                return ExtractionResult(
                    title: page.title.nonEmpty ?? pageURL.host() ?? String(localized: "Untitled"),
                    pageURL: pageURL,
                    variants: variants,
                    extractorID: "rendered"
                )
            }
        }

        // Only a page that actually asked to sign in is a login wall; otherwise there's no video.
        throw page.requiresSignIn ? ScoopyError.loginRequired : ScoopyError.noMediaFound
    }
}
