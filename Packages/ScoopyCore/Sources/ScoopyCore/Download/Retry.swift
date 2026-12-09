import Foundation

/// Runs `operation`, retrying transient network failures with exponential backoff (1 s, 2 s, 4 s…).
func withRetry<T: Sendable>(
    attempts: Int = 4,
    initialDelay: Duration = .seconds(1),
    _ operation: @Sendable () async throws -> T
) async throws -> T {
    var delay = initialDelay
    for attempt in 1... {
        do {
            return try await operation()
        } catch {
            guard attempt < attempts, isTransient(error) else { throw error }
            Log.download.info("Retrying after error (attempt \(attempt)): \(error.localizedDescription, privacy: .public)")
            try await Task.sleep(for: delay)
            delay *= 2
        }
    }
    fatalError("unreachable")
}

private func isTransient(_ error: Error) -> Bool {
    if let scoopy = error as? ScoopyError {
        return scoopy.isTransient
    }
    if let urlError = error as? URLError {
        switch urlError.code {
        case .timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost,
             .dnsLookupFailed, .resourceUnavailable, .badServerResponse, .secureConnectionFailed:
            return true
        default:
            return false
        }
    }
    return false
}
