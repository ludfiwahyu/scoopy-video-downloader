import Foundation

/// `HTTPClient` backed by `URLSession`.
public final class URLSessionHTTPClient: HTTPClient {
    private let session: URLSession

    public init(configuration: URLSessionConfiguration = .scoopyDefault) {
        session = URLSession(configuration: configuration)
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ScoopyError.unsupportedContent("non-HTTP response")
        }
        return (data, http)
    }

    public func stream(for request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, Error>) {
        let streamer = DataTaskStreamer()
        let task = session.dataTask(with: request)
        task.delegate = streamer
        let (body, continuation) = AsyncThrowingStream<Data, Error>.makeStream(bufferingPolicy: .unbounded)
        streamer.bodyContinuation = continuation
        continuation.onTermination = { _ in task.cancel() }

        let response = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (responseContinuation: CheckedContinuation<HTTPURLResponse, Error>) in
                streamer.setResponseContinuation(responseContinuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
        return (response, body)
    }
}

public extension URLSessionConfiguration {
    /// Configuration tuned for many parallel media requests.
    static var scoopyDefault: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.default
        configuration.httpMaximumConnectionsPerHost = 8
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60 * 60 * 24
        configuration.urlCache = nil
        return configuration
    }
}

// MARK: - Streaming delegate

/// Forwards a data task's response and body chunks into Swift concurrency primitives.
///
/// URLSession calls the delegate on its own serial queue, and the continuations are
/// guarded by a lock, so the unchecked `Sendable` conformance is safe.
private final class DataTaskStreamer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var responseContinuation: CheckedContinuation<HTTPURLResponse, Error>?
    var bodyContinuation: AsyncThrowingStream<Data, Error>.Continuation?

    func setResponseContinuation(_ continuation: CheckedContinuation<HTTPURLResponse, Error>) {
        lock.withLock { responseContinuation = continuation }
    }

    private func takeResponseContinuation() -> CheckedContinuation<HTTPURLResponse, Error>? {
        lock.withLock {
            let continuation = responseContinuation
            responseContinuation = nil
            return continuation
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            takeResponseContinuation()?.resume(throwing: ScoopyError.unsupportedContent("non-HTTP response"))
            completionHandler(.cancel)
            return
        }
        takeResponseContinuation()?.resume(returning: http)
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        bodyContinuation?.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            let mapped: Error = (error as? URLError)?.code == .cancelled ? CancellationError() : error
            takeResponseContinuation()?.resume(throwing: mapped)
            bodyContinuation?.finish(throwing: mapped)
        } else {
            bodyContinuation?.finish()
        }
    }
}
