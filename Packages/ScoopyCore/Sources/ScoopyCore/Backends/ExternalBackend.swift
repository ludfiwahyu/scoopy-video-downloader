import Foundation

/// An external engine that can find media on sites Scoopy doesn't handle itself.
public protocol ExternalExtractionBackend: Sendable {
    /// Whether this engine should be tried before Scoopy's own extractors.
    func prefers(_ url: URL) -> Bool
    func extract(_ request: ExtractionRequest) async throws -> ExtractionResult
}

extension YtDlpBackend: ExternalExtractionBackend {
    public func prefers(_ url: URL) -> Bool {
        Self.isPreferred(for: url)
    }
}
