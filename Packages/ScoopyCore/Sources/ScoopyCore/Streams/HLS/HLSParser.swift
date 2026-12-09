import Foundation

/// Parses HLS playlists. Written from RFC 8216 and the HLS authoring spec.
public enum HLSParser {

    // MARK: - Entry point

    public static func parse(_ text: String, baseURL: URL) throws -> HLSPlaylist {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard lines.first?.hasPrefix("#EXTM3U") == true else {
            throw ScoopyError.malformedManifest("missing #EXTM3U")
        }

        var variables = Variables(queryItems: URLComponents(url: baseURL, resolvingAgainstBaseURL: true)?.queryItems)
        for line in lines where line.hasPrefix("#EXT-X-DEFINE:") {
            variables.define(attributes(of: line, tag: "#EXT-X-DEFINE:"))
        }
        let resolved = lines.map { variables.substitute(in: $0) }

        if resolved.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF:") }) {
            return .multivariant(try parseMultivariant(resolved, baseURL: baseURL))
        }
        return .media(try parseMedia(resolved, baseURL: baseURL))
    }

    // MARK: - Multivariant

    private static func parseMultivariant(_ lines: [String], baseURL: URL) throws -> HLSMultivariantPlaylist {
        var variants: [HLSVariantStream] = []
        var renditions: [HLSRendition] = []
        var pendingStream: [String: String]?

        for line in lines {
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                pendingStream = attributes(of: line, tag: "#EXT-X-STREAM-INF:")
            } else if line.hasPrefix("#EXT-X-MEDIA:") {
                if let rendition = rendition(from: attributes(of: line, tag: "#EXT-X-MEDIA:"), baseURL: baseURL) {
                    renditions.append(rendition)
                }
            } else if !line.hasPrefix("#"), let attributes = pendingStream {
                pendingStream = nil
                guard let url = baseURL.resolving(line) else { continue }
                variants.append(variantStream(from: attributes, url: url))
            }
        }

        guard !variants.isEmpty else {
            throw ScoopyError.malformedManifest("no variant streams")
        }
        return HLSMultivariantPlaylist(variants: variants, renditions: renditions)
    }

    private static func variantStream(from attributes: [String: String], url: URL) -> HLSVariantStream {
        var width: Int?
        var height: Int?
        if let resolution = attributes["RESOLUTION"] {
            let parts = resolution.lowercased().split(separator: "x").compactMap { Int($0) }
            if parts.count == 2 {
                width = parts[0]
                height = parts[1]
            }
        }
        let codecs = attributes["CODECS"]?
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? []

        return HLSVariantStream(
            url: url,
            bandwidth: attributes["BANDWIDTH"].flatMap { Int($0) },
            averageBandwidth: attributes["AVERAGE-BANDWIDTH"].flatMap { Int($0) },
            width: width,
            height: height,
            codecs: codecs,
            frameRate: attributes["FRAME-RATE"].flatMap { Double($0) },
            audioGroupID: attributes["AUDIO"],
            subtitlesGroupID: attributes["SUBTITLES"]
        )
    }

    private static func rendition(from attributes: [String: String], baseURL: URL) -> HLSRendition? {
        guard
            let typeValue = attributes["TYPE"],
            let kind = HLSRendition.Kind(rawValue: typeValue),
            let groupID = attributes["GROUP-ID"]
        else { return nil }

        return HLSRendition(
            kind: kind,
            groupID: groupID,
            name: attributes["NAME"] ?? groupID,
            language: attributes["LANGUAGE"],
            isDefault: attributes["DEFAULT"] == "YES",
            url: attributes["URI"].flatMap { baseURL.resolving($0) },
            characteristics: attributes["CHARACTERISTICS"]?.split(separator: ",").map(String.init) ?? [],
            channels: attributes["CHANNELS"]
        )
    }

    // MARK: - Media playlist

    private static func parseMedia(_ lines: [String], baseURL: URL) throws -> HLSMediaPlaylist {
        var targetDuration: Double?
        var mediaSequence = 0
        var initialization: MediaSegment?
        var segments: [MediaSegment] = []
        var isComplete = false

        var currentKey: SegmentKey?
        var pendingDuration: Double?
        var pendingRange: ByteRange?
        var nextRangeOffset: Int64 = 0

        for line in lines {
            if line.hasPrefix("#EXT-X-TARGETDURATION:") {
                targetDuration = Double(line.dropFirst("#EXT-X-TARGETDURATION:".count))
            } else if line.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") {
                mediaSequence = Int(line.dropFirst("#EXT-X-MEDIA-SEQUENCE:".count)) ?? 0
            } else if line.hasPrefix("#EXT-X-ENDLIST") {
                isComplete = true
            } else if line.hasPrefix("#EXT-X-PLAYLIST-TYPE:VOD") {
                isComplete = true
            } else if line.hasPrefix("#EXT-X-KEY:") {
                currentKey = try key(from: attributes(of: line, tag: "#EXT-X-KEY:"), baseURL: baseURL)
            } else if line.hasPrefix("#EXT-X-MAP:") {
                let attributes = attributes(of: line, tag: "#EXT-X-MAP:")
                if let uri = attributes["URI"], let url = baseURL.resolving(uri) {
                    let range = attributes["BYTERANGE"].flatMap { parseByteRange($0, defaultOffset: 0) }
                    initialization = MediaSegment(url: url, byteRange: range, key: currentKey)
                }
            } else if line.hasPrefix("#EXTINF:") {
                let value = line.dropFirst("#EXTINF:".count).split(separator: ",").first
                pendingDuration = value.flatMap { Double($0) }
            } else if line.hasPrefix("#EXT-X-BYTERANGE:") {
                pendingRange = parseByteRange(String(line.dropFirst("#EXT-X-BYTERANGE:".count)), defaultOffset: nextRangeOffset)
            } else if !line.hasPrefix("#") {
                guard let url = baseURL.resolving(line) else { continue }
                let sequence = mediaSequence + segments.count
                segments.append(MediaSegment(
                    url: url,
                    byteRange: pendingRange,
                    key: currentKey,
                    sequenceNumber: sequence,
                    duration: pendingDuration
                ))
                if let pendingRange {
                    nextRangeOffset = pendingRange.offset + pendingRange.length
                }
                pendingDuration = nil
                pendingRange = nil
            }
        }

        guard !segments.isEmpty else {
            throw ScoopyError.malformedManifest("no segments")
        }
        return HLSMediaPlaylist(
            targetDuration: targetDuration,
            mediaSequence: mediaSequence,
            initialization: initialization,
            segments: segments,
            isComplete: isComplete
        )
    }

    private static func key(from attributes: [String: String], baseURL: URL) throws -> SegmentKey? {
        let method = attributes["METHOD"] ?? "NONE"
        switch method {
        case "NONE":
            return nil
        case "AES-128":
            if let format = attributes["KEYFORMAT"], format != "identity" {
                throw ScoopyError.drmProtected
            }
            // Keys may be inline (`data:…;base64,…`) or fetched from a URL.
            guard let uri = attributes["URI"],
                  let url = uri.hasPrefix("data:") ? URL(string: uri) : baseURL.resolving(uri) else {
                throw ScoopyError.malformedManifest("AES-128 key without URI")
            }
            return SegmentKey(url: url, iv: attributes["IV"].flatMap(parseHexIV))
        default:
            // SAMPLE-AES and friends are used for DRM systems such as FairPlay.
            throw ScoopyError.drmProtected
        }
    }

    // MARK: - Attribute lists

    /// Parses an attribute list like `BANDWIDTH=1280000,CODECS="avc1.4d401f,mp4a.40.2"`.
    static func attributes(of line: String, tag: String) -> [String: String] {
        let body = line.hasPrefix(tag) ? String(line.dropFirst(tag.count)) : line
        var result: [String: String] = [:]
        var key = ""
        var value = ""
        var readingKey = true
        var inQuotes = false

        func commit() {
            let trimmedKey = key.trimmingCharacters(in: .whitespaces)
            if !trimmedKey.isEmpty {
                result[trimmedKey] = value
            }
            key = ""
            value = ""
            readingKey = true
        }

        for character in body {
            if readingKey {
                if character == "=" {
                    readingKey = false
                } else if character == "," {
                    commit()
                } else {
                    key.append(character)
                }
            } else if character == "\"" {
                inQuotes.toggle()
            } else if character == ",", !inQuotes {
                commit()
            } else {
                value.append(character)
            }
        }
        commit()
        return result
    }

    /// Parses `<length>[@<offset>]`.
    static func parseByteRange(_ value: String, defaultOffset: Int64) -> ByteRange? {
        let parts = value.split(separator: "@")
        guard let length = parts.first.flatMap({ Int64($0) }) else { return nil }
        let offset = parts.count > 1 ? Int64(parts[1]) ?? defaultOffset : defaultOffset
        return ByteRange(offset: offset, length: length)
    }

    static func parseHexIV(_ value: String) -> Data? {
        var hex = value.lowercased()
        if hex.hasPrefix("0x") { hex.removeFirst(2) }
        guard hex.count == 32 else { return nil }
        var data = Data(capacity: 16)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }
}

// MARK: - Variable substitution

/// Handles `#EXT-X-DEFINE` (`NAME`/`VALUE` and `QUERYPARAM`) and `{$name}` references.
private struct Variables {
    private var values: [String: String] = [:]
    private let queryItems: [URLQueryItem]

    init(queryItems: [URLQueryItem]?) {
        self.queryItems = queryItems ?? []
    }

    mutating func define(_ attributes: [String: String]) {
        if let name = attributes["NAME"], let value = attributes["VALUE"] {
            values[name] = value
        } else if let parameter = attributes["QUERYPARAM"],
                  let value = queryItems.first(where: { $0.name == parameter })?.value {
            values[parameter] = value
        }
    }

    func substitute(in line: String) -> String {
        guard !values.isEmpty, line.contains("{$") else { return line }
        var result = line
        for (name, value) in values {
            result = result.replacingOccurrences(of: "{$\(name)}", with: value)
        }
        return result
    }
}
