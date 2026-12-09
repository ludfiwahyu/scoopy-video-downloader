import Foundation
@testable import ScoopyCore

/// In-memory HTTP server for tests. Honors `Range` requests unless told not to.
final class MockHTTPClient: HTTPClient, @unchecked Sendable {
    struct Route {
        var status = 200
        var body: Data
        var mimeType: String?
        var supportsRanges = true
        /// Fail this many requests with a transient error before succeeding.
        var failuresBeforeSuccess = 0
        /// Stop streaming after this many bytes, simulating a dropped connection.
        var dropAfterBytes: Int?
    }

    private let lock = NSLock()
    private var routes: [URL: Route] = [:]
    private(set) var requests: [URLRequest] = []

    func register(_ url: URL, body: Data, mimeType: String? = nil, status: Int = 200, supportsRanges: Bool = true) {
        lock.withLock {
            routes[url] = Route(status: status, body: body, mimeType: mimeType, supportsRanges: supportsRanges)
        }
    }

    func register(_ url: URL, text: String, mimeType: String = "text/html") {
        register(url, body: Data(text.utf8), mimeType: mimeType)
    }

    func update(_ url: URL, _ change: (inout Route) -> Void) {
        lock.withLock {
            if var route = routes[url] {
                change(&route)
                routes[url] = route
            }
        }
    }

    func requests(to url: URL) -> [URLRequest] {
        lock.withLock { requests.filter { $0.url == url } }
    }

    // MARK: - HTTPClient

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (response, body) = try respond(to: request)
        return (body, response)
    }

    func stream(for request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        let (response, body) = try respond(to: request)
        let drop = lock.withLock { routes[request.url!]?.dropAfterBytes }
        if drop != nil {
            update(request.url!) { $0.dropAfterBytes = nil }
        }
        let stream = AsyncThrowingStream<Data, Error> { continuation in
            var offset = 0
            let limit = drop.map { min($0, body.count) } ?? body.count
            while offset < limit {
                let end = min(offset + 64 * 1024, limit)
                continuation.yield(body.subdata(in: offset..<end))
                offset = end
            }
            if drop != nil {
                continuation.finish(throwing: URLError(.networkConnectionLost))
            } else {
                continuation.finish()
            }
        }
        return (response, stream)
    }

    // MARK: - Routing

    private func respond(to request: URLRequest) throws -> (HTTPURLResponse, Data) {
        guard let url = request.url else { throw URLError(.badURL) }
        let route: Route? = lock.withLock {
            requests.append(request)
            guard var route = routes[url] else { return nil }
            if route.failuresBeforeSuccess > 0 {
                route.failuresBeforeSuccess -= 1
                routes[url] = route
                route.status = 503
            }
            return route
        }
        guard let route else {
            return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: [:])!, Data())
        }

        var headers: [String: String] = [:]
        if let mimeType = route.mimeType { headers["Content-Type"] = mimeType }

        if route.status == 200, route.supportsRanges,
           let rangeHeader = request.value(forHTTPHeaderField: "Range"),
           let range = Self.parseRange(rangeHeader, total: route.body.count) {
            headers["Content-Range"] = "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(route.body.count)"
            headers["Content-Length"] = "\(range.count)"
            let response = HTTPURLResponse(url: url, statusCode: 206, httpVersion: "HTTP/1.1", headerFields: headers)!
            return (response, route.body.subdata(in: range))
        }

        headers["Content-Length"] = "\(route.body.count)"
        let response = HTTPURLResponse(url: url, statusCode: route.status, httpVersion: "HTTP/1.1", headerFields: headers)!
        return (response, route.status == 200 ? route.body : Data())
    }

    private static func parseRange(_ header: String, total: Int) -> Range<Int>? {
        guard header.hasPrefix("bytes=") else { return nil }
        let parts = header.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let start = Int(parts[0]) else { return nil }
        let end = Int(parts[1]).map { min($0, total - 1) } ?? total - 1
        guard start <= end else { return nil }
        return start..<(end + 1)
    }
}

enum Fixture {
    static func data(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    }

    static func text(_ name: String) throws -> String {
        String(decoding: try data(name), as: UTF8.self)
    }
}

/// Non-optional web URL for test literals.
func testURL(_ string: String) -> URL {
    guard let url = URL(string: string) else { fatalError("Invalid test URL: \(string)") }
    return url
}
