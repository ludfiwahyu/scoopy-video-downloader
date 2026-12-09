import Foundation

/// Order in which extractors get a chance to claim a URL. Higher runs first.
public struct ExtractorPriority: RawRepresentable, Comparable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// Site-specific extractors.
    public static let site = ExtractorPriority(rawValue: 300)
    /// Manifests and player APIs recognised by URL shape.
    public static let manifest = ExtractorPriority(rawValue: 200)
    /// Direct media files.
    public static let direct = ExtractorPriority(rawValue: 100)

    public static func < (lhs: ExtractorPriority, rhs: ExtractorPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Turns a link into downloadable variants.
public protocol MediaExtractor: Sendable {
    static var id: String { get }
    static var priority: ExtractorPriority { get }

    /// Cheap, synchronous check based on the URL alone.
    static func canHandle(_ url: URL) -> Bool

    init(http: any HTTPClient)

    func extract(from request: ExtractionRequest) async throws -> ExtractionResult
}

/// Explicit, ordered list of extractors. No runtime class scanning.
public struct ExtractorRegistry: Sendable {
    public let extractorTypes: [any MediaExtractor.Type]

    public init(_ extractorTypes: [any MediaExtractor.Type]) {
        // Stable sort: higher priority first, declaration order within a priority.
        self.extractorTypes = extractorTypes.enumerated()
            .sorted { lhs, rhs in
                lhs.element.priority == rhs.element.priority
                    ? lhs.offset < rhs.offset
                    : lhs.element.priority > rhs.element.priority
            }
            .map(\.element)
    }

    public static let standard = ExtractorRegistry([
        JWPlayerExtractor.self,
        WikimediaExtractor.self,
        HLSManifestExtractor.self,
        DASHManifestExtractor.self,
        DirectFileExtractor.self
    ])

    /// First extractor whose `canHandle` returns `true`.
    public func extractorType(for url: URL) -> (any MediaExtractor.Type)? {
        guard url.host() != nil else { return nil }
        return extractorTypes.first { $0.canHandle(url) }
    }
}
