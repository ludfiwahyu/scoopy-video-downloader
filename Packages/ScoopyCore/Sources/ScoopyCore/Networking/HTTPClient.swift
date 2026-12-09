import Foundation

/// Minimal HTTP surface used by extractors and downloaders, so tests can supply a mock.
public protocol HTTPClient: Sendable {
    /// Loads the whole response body into memory.
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)

    /// Streams the response body in chunks as it arrives.
    func stream(for request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>)
}

public extension HTTPClient {
    /// Convenience GET that throws on non-2xx status codes.
    func get(_ url: URL, headers: [String: String] = [:]) async throws -> (Data, HTTPURLResponse) {
        let request = URLRequest.make(url: url, headers: headers)
        let (data, response) = try await data(for: request)
        guard (200..<300).contains(response.statusCode) else {
            throw ScoopyError.httpStatus(response.statusCode)
        }
        return (data, response)
    }

    /// Convenience GET that decodes the body as text.
    func getText(_ url: URL, headers: [String: String] = [:]) async throws -> (String, HTTPURLResponse) {
        let (data, response) = try await get(url, headers: headers)
        let text = String(decoding: data, as: UTF8.self)
        return (text, response)
    }
}

public extension URLRequest {
    /// Safari-like user agent so sites serve the same markup a browser would get.
    static let defaultUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

    static func make(
        url: URL,
        headers: [String: String] = [:],
        range: ByteRange? = nil,
        method: String = "GET"
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue(defaultUserAgent, forHTTPHeaderField: "User-Agent")
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        if let range {
            request.setValue(range.httpHeaderValue, forHTTPHeaderField: "Range")
        }
        return request
    }
}
