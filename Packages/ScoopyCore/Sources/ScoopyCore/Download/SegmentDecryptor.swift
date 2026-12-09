import CommonCrypto
import Foundation

/// AES-128-CBC decryption for HLS segments (RFC 8216 §5.2).
enum SegmentDecryptor {
    static func decrypt(_ data: Data, key: Data, iv: Data) throws -> Data {
        guard key.count == kCCKeySizeAES128, iv.count == kCCBlockSizeAES128 else {
            throw ScoopyError.decryptionFailed
        }
        var output = Data(count: data.count + kCCBlockSizeAES128)
        var written = 0
        let outputCapacity = output.count
        let status = output.withUnsafeMutableBytes { outputBytes in
            data.withUnsafeBytes { inputBytes in
                key.withUnsafeBytes { keyBytes in
                    iv.withUnsafeBytes { ivBytes in
                        CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress, kCCKeySizeAES128,
                            ivBytes.baseAddress,
                            inputBytes.baseAddress, data.count,
                            outputBytes.baseAddress, outputCapacity,
                            &written
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else { throw ScoopyError.decryptionFailed }
        output.removeSubrange(written...)
        return output
    }

    /// Default IV: the media sequence number as a 128-bit big-endian integer.
    static func defaultIV(sequenceNumber: Int) -> Data {
        var iv = Data(count: 16)
        var value = UInt64(sequenceNumber).bigEndian
        withUnsafeBytes(of: &value) { bytes in
            iv.replaceSubrange(8..<16, with: bytes)
        }
        return iv
    }
}

/// Caches decryption keys so each key URL is fetched once per download.
///
/// In-flight fetches are shared, so segments downloading in parallel don't
/// request the same key again while the first request is still running.
actor KeyCache {
    private var keys: [URL: Task<Data, Error>] = [:]
    private let http: any HTTPClient

    init(http: any HTTPClient) {
        self.http = http
    }

    func key(for url: URL, headers: [String: String]) async throws -> Data {
        if let existing = keys[url] {
            return try await existing.value
        }
        let http = http
        let task = Task { try await Self.fetchKey(url, headers: headers, http: http) }
        keys[url] = task
        do {
            return try await task.value
        } catch {
            keys[url] = nil
            throw error
        }
    }

    private static func fetchKey(_ url: URL, headers: [String: String], http: any HTTPClient) async throws -> Data {
        let data: Data
        if url.scheme == "data" {
            // data:...;base64,<key>
            guard let encoded = url.absoluteString.split(separator: ",").last,
                  let decoded = Data(base64Encoded: String(encoded)) else {
                throw ScoopyError.decryptionFailed
            }
            data = decoded
        } else {
            data = try await withRetry { try await http.get(url, headers: headers).0 }
        }
        guard data.count == 16 else { throw ScoopyError.decryptionFailed }
        return data
    }
}
