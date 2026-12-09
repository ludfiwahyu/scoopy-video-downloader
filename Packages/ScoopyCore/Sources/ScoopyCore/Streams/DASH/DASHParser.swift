import Foundation

/// Parses static DASH manifests (ISO/IEC 23009-1) into downloadable variants.
///
/// Supported addressing: `SegmentTemplate` (with `$Number$` or `SegmentTimeline`/`$Time$`),
/// `SegmentList`, `SegmentBase`, and plain `BaseURL` files. Only the first period is used.
public enum DASHParser {

    // MARK: - Entry point

    public static func parse(_ data: Data, manifestURL: URL, headers: [String: String] = [:]) throws -> [MediaVariant] {
        let document: XMLDocument
        do {
            document = try XMLDocument(data: data)
        } catch {
            throw ScoopyError.malformedManifest("invalid XML")
        }
        guard let mpd = document.rootElement(), mpd.localName == "MPD" else {
            throw ScoopyError.malformedManifest("missing MPD element")
        }
        if mpd.attribute("type") == "dynamic" {
            throw ScoopyError.liveStreamNotSupported
        }
        guard let period = mpd.children(named: "Period").first else {
            throw ScoopyError.malformedManifest("no Period element")
        }

        let mpdBase = mpd.baseURL(relativeTo: manifestURL)
        let periodBase = period.baseURL(relativeTo: mpdBase)
        let periodDuration = period.attribute("duration").flatMap(parseISODuration)
            ?? mpd.attribute("mediaPresentationDuration").flatMap(parseISODuration)

        var variants: [MediaVariant] = []
        var protectedCount = 0

        for adaptation in period.children(named: "AdaptationSet") {
            let adaptationProtected = !adaptation.children(named: "ContentProtection").isEmpty
            let adaptationBase = adaptation.baseURL(relativeTo: periodBase)

            for representation in adaptation.children(named: "Representation") {
                if adaptationProtected || !representation.children(named: "ContentProtection").isEmpty {
                    protectedCount += 1
                    continue
                }
                let context = RepresentationContext(
                    adaptation: adaptation,
                    representation: representation,
                    baseURL: representation.baseURL(relativeTo: adaptationBase),
                    periodDuration: periodDuration
                )
                if let variant = try variant(for: context, headers: headers) {
                    variants.append(variant)
                }
            }
        }

        if variants.isEmpty && protectedCount > 0 {
            throw ScoopyError.drmProtected
        }
        return linkAudio(in: variants)
    }

    // MARK: - Representations

    private struct RepresentationContext {
        let adaptation: XMLElement
        let representation: XMLElement
        let baseURL: URL
        let periodDuration: Double?

        func inherited(_ name: String) -> String? {
            representation.attribute(name) ?? adaptation.attribute(name)
        }
    }

    private static let audioGroup = "dash-audio"

    private static func variant(for context: RepresentationContext, headers: [String: String]) throws -> MediaVariant? {
        let mimeType = context.inherited("mimeType") ?? ""
        let contentType = context.adaptation.attribute("contentType") ?? ""
        let codecs = context.inherited("codecs") ?? ""

        let isText = mimeType.hasPrefix("text/") || mimeType.hasPrefix("application/ttml")
            || contentType == "text" || codecs.hasPrefix("wvtt") || codecs.hasPrefix("stpp")
        if isText { return nil }

        let isAudio = mimeType.hasPrefix("audio/") || contentType == "audio"
        let isVideo = mimeType.hasPrefix("video/") || contentType == "video"
        guard isAudio || isVideo else { return nil }

        guard let source = try source(for: context) else { return nil }
        let container: MediaFormat = mimeType.contains("webm") ? .webm : .mp4

        let id = context.representation.attribute("id") ?? UUID().uuidString
        let bandwidth = context.representation.attribute("bandwidth").flatMap { Int($0) }
        let estimatedSize = zip2(bandwidth, context.periodDuration).map { Int64(Double($0) / 8 * $1) }
        let language = context.adaptation.attribute("lang")

        if isAudio {
            return MediaVariant(
                id: "dash-\(id)",
                source: source,
                format: container == .webm ? .webm : .m4a,
                bitrate: bandwidth,
                audioCodec: codecs.nonEmpty,
                language: language,
                label: context.adaptation.children(named: "Label").first?.stringValue,
                estimatedSize: estimatedSize,
                groupID: audioGroup,
                isDefault: context.adaptation.children(named: "Role").contains { $0.attribute("value") == "main" },
                hasVideo: false,
                hasAudio: true,
                headers: headers
            )
        }

        return MediaVariant(
            id: "dash-\(id)",
            source: source,
            format: container,
            width: context.inherited("width").flatMap { Int($0) },
            height: context.inherited("height").flatMap { Int($0) },
            bitrate: bandwidth,
            frameRate: context.inherited("frameRate").flatMap(parseFrameRate),
            videoCodec: codecs.nonEmpty,
            estimatedSize: estimatedSize,
            hasVideo: true,
            hasAudio: false,
            headers: headers
        )
    }

    /// Video representations in DASH never carry audio, so point them at the audio group.
    private static func linkAudio(in variants: [MediaVariant]) -> [MediaVariant] {
        guard variants.contains(where: { $0.groupID == audioGroup }) else { return variants }
        return variants.map { variant in
            guard variant.hasVideo else { return variant }
            var linked = variant
            linked.audioGroupID = audioGroup
            return linked
        }
    }

    // MARK: - Segment addressing

    private static func source(for context: RepresentationContext) throws -> MediaSource? {
        let representationID = context.representation.attribute("id") ?? ""
        let bandwidth = context.representation.attribute("bandwidth") ?? ""

        let templates = [
            context.adaptation.children(named: "SegmentTemplate").first,
            context.representation.children(named: "SegmentTemplate").first
        ].compactMap { $0 }
        if !templates.isEmpty {
            let template = SegmentTemplate(merging: templates)
            let track = try template.track(
                baseURL: context.baseURL,
                representationID: representationID,
                bandwidth: bandwidth,
                periodDuration: context.periodDuration,
                container: (context.inherited("mimeType") ?? "").contains("webm") ? .webm : .mp4
            )
            return .segments(track)
        }

        if let list = context.representation.children(named: "SegmentList").first
            ?? context.adaptation.children(named: "SegmentList").first {
            return .segments(segmentList(list, baseURL: context.baseURL))
        }

        // SegmentBase or a bare BaseURL: the whole representation is one file.
        return .http(context.baseURL)
    }

    private static func segmentList(_ list: XMLElement, baseURL: URL) -> SegmentedTrack {
        let initialization = list.children(named: "Initialization").first.flatMap { element -> MediaSegment? in
            let url = element.attribute("sourceURL").flatMap { baseURL.resolving($0) } ?? baseURL
            return MediaSegment(url: url, byteRange: element.attribute("range").flatMap(parseRange))
        }
        let segments = list.children(named: "SegmentURL").enumerated().map { index, element in
            MediaSegment(
                url: element.attribute("media").flatMap { baseURL.resolving($0) } ?? baseURL,
                byteRange: element.attribute("mediaRange").flatMap(parseRange),
                sequenceNumber: index
            )
        }
        return SegmentedTrack(initialization: initialization, segments: segments, container: .mp4)
    }

    // MARK: - Value parsing

    /// Parses `xs:duration` values such as `PT1H2M3.5S` or `P1DT2H`.
    static func parseISODuration(_ value: String) -> Double? {
        guard value.hasPrefix("P") else { return nil }
        var total = 0.0
        var number = ""
        var inTime = false
        for character in value.dropFirst() {
            switch character {
            case "T":
                inTime = true
            case "0"..."9", ".":
                number.append(character)
            default:
                guard let amount = Double(number) else { return nil }
                number = ""
                switch (character, inTime) {
                case ("Y", false): total += amount * 365 * 86_400
                case ("M", false): total += amount * 30 * 86_400
                case ("W", false): total += amount * 7 * 86_400
                case ("D", false): total += amount * 86_400
                case ("H", true): total += amount * 3_600
                case ("M", true): total += amount * 60
                case ("S", true): total += amount
                default: return nil
                }
            }
        }
        return total
    }

    static func parseFrameRate(_ value: String) -> Double? {
        let parts = value.split(separator: "/").compactMap { Double($0) }
        switch parts.count {
        case 1: return parts[0]
        case 2 where parts[1] != 0: return parts[0] / parts[1]
        default: return nil
        }
    }

    /// Parses `first-last` byte ranges.
    static func parseRange(_ value: String) -> ByteRange? {
        let parts = value.split(separator: "-").compactMap { Int64($0) }
        guard parts.count == 2, parts[1] >= parts[0] else { return nil }
        return ByteRange(offset: parts[0], length: parts[1] - parts[0] + 1)
    }

    private static func zip2<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
        guard let a, let b else { return nil }
        return (a, b)
    }
}

// MARK: - SegmentTemplate

private struct SegmentTemplate {
    var media: String?
    var initialization: String?
    var startNumber = 1
    var timescale = 1.0
    var duration: Double?
    var timeline: [(start: Int64?, duration: Int64, repeatCount: Int)] = []

    /// Representation-level attributes override adaptation-level ones.
    init(merging elements: [XMLElement]) {
        for element in elements {
            media = element.attribute("media") ?? media
            initialization = element.attribute("initialization") ?? initialization
            startNumber = element.attribute("startNumber").flatMap { Int($0) } ?? startNumber
            timescale = element.attribute("timescale").flatMap { Double($0) } ?? timescale
            duration = element.attribute("duration").flatMap { Double($0) } ?? duration
            if let timelineElement = element.children(named: "SegmentTimeline").first {
                timeline = timelineElement.children(named: "S").map { entry in
                    (
                        start: entry.attribute("t").flatMap { Int64($0) },
                        duration: entry.attribute("d").flatMap { Int64($0) } ?? 0,
                        repeatCount: entry.attribute("r").flatMap { Int($0) } ?? 0
                    )
                }
            }
        }
    }

    func track(
        baseURL: URL,
        representationID: String,
        bandwidth: String,
        periodDuration: Double?,
        container: MediaFormat
    ) throws -> SegmentedTrack {
        guard let media else {
            throw ScoopyError.malformedManifest("SegmentTemplate without media")
        }

        let initSegment = initialization
            .map { expand($0, representationID: representationID, bandwidth: bandwidth, number: nil, time: nil) }
            .flatMap { baseURL.resolving($0) }
            .map { MediaSegment(url: $0) }

        var segments: [MediaSegment] = []
        if !timeline.isEmpty {
            var time: Int64 = 0
            var number = startNumber
            let periodEnd = periodDuration.map { Int64($0 * timescale) }
            for (index, entry) in timeline.enumerated() {
                if let start = entry.start { time = start }
                var repeats = entry.repeatCount
                if repeats < 0 {
                    // r = -1 repeats until the next S element or the end of the period.
                    let nextStart = index + 1 < timeline.count ? timeline[index + 1].start : nil
                    let end = nextStart ?? periodEnd ?? time
                    repeats = entry.duration > 0 ? max(0, Int((end - time) / entry.duration) - 1) : 0
                }
                for _ in 0...repeats {
                    let path = expand(media, representationID: representationID, bandwidth: bandwidth, number: number, time: time)
                    if let url = baseURL.resolving(path) {
                        segments.append(MediaSegment(
                            url: url,
                            sequenceNumber: number,
                            duration: Double(entry.duration) / timescale
                        ))
                    }
                    time += entry.duration
                    number += 1
                }
            }
        } else if let duration, duration > 0 {
            guard let periodDuration else {
                throw ScoopyError.malformedManifest("cannot count segments without a duration")
            }
            let segmentSeconds = duration / timescale
            let count = Int((periodDuration / segmentSeconds).rounded(.up))
            for offset in 0..<count {
                let number = startNumber + offset
                let path = expand(media, representationID: representationID, bandwidth: bandwidth, number: number, time: nil)
                if let url = baseURL.resolving(path) {
                    segments.append(MediaSegment(url: url, sequenceNumber: number, duration: segmentSeconds))
                }
            }
        } else {
            throw ScoopyError.malformedManifest("SegmentTemplate without duration or timeline")
        }

        return SegmentedTrack(initialization: initSegment, segments: segments, container: container)
    }

    /// Expands `$RepresentationID$`, `$Bandwidth$`, `$Number$`, `$Time$` (with optional `%0Nd`) and `$$`.
    private func expand(_ template: String, representationID: String, bandwidth: String, number: Int?, time: Int64?) -> String {
        var output = ""
        var remainder = Substring(template)
        while let start = remainder.firstIndex(of: "$") {
            output += remainder[..<start]
            let afterStart = remainder.index(after: start)
            guard let end = remainder[afterStart...].firstIndex(of: "$") else {
                output += remainder[start...]
                return output
            }
            let token = String(remainder[afterStart..<end])
            output += value(for: token, representationID: representationID, bandwidth: bandwidth, number: number, time: time)
            remainder = remainder[remainder.index(after: end)...]
        }
        output += remainder
        return output
    }

    private func value(for token: String, representationID: String, bandwidth: String, number: Int?, time: Int64?) -> String {
        if token.isEmpty { return "$" }
        let parts = token.split(separator: "%", maxSplits: 1).map(String.init)
        let name = parts[0]
        var width = 0
        if parts.count > 1 {
            // Format tag is `%0<width>d`.
            var format = Substring(parts[1])
            if format.hasSuffix("d") { format = format.dropLast() }
            if format.hasPrefix("0") { format = format.dropFirst() }
            width = Int(format) ?? 0
        }

        func padded(_ value: Int64) -> String {
            let digits = String(value)
            return digits.count >= width ? digits : String(repeating: "0", count: width - digits.count) + digits
        }

        switch name {
        case "RepresentationID": return representationID
        case "Bandwidth": return bandwidth
        case "Number": return number.map { padded(Int64($0)) } ?? ""
        case "Time": return time.map(padded) ?? ""
        default: return "$\(token)$"
        }
    }
}

// MARK: - XML helpers

private extension XMLElement {
    func attribute(_ name: String) -> String? {
        attribute(forName: name)?.stringValue?.nonEmpty
    }

    func children(named name: String) -> [XMLElement] {
        (children ?? []).compactMap { $0 as? XMLElement }.filter { $0.localName == name }
    }

    /// Applies this element's `BaseURL` child, if any, to `parent`.
    func baseURL(relativeTo parent: URL) -> URL {
        guard let value = children(named: "BaseURL").first?.stringValue?.nonEmpty else { return parent }
        return parent.resolving(value) ?? parent
    }
}
