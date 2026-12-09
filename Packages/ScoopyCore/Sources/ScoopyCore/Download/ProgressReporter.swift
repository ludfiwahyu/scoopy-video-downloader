import Foundation

/// Aggregates progress from one or more tracks and publishes throttled snapshots.
actor ProgressReporter {
    private struct Track {
        var weight: Double
        var completedUnits: Double = 0
        var totalUnits: Double = 0
        var completedBytes: Int64 = 0
        var totalBytes: Int64?
    }

    private var tracks: [String: Track] = [:]
    private var speedSamples: [(time: ContinuousClock.Instant, bytes: Int64)] = []
    private var lastEmission = ContinuousClock.Instant.now - .seconds(1)
    private let clock = ContinuousClock()
    private let onUpdate: @Sendable (DownloadProgress) -> Void

    init(onUpdate: @escaping @Sendable (DownloadProgress) -> Void) {
        self.onUpdate = onUpdate
    }

    /// Registers a track. `weight` is its share of the overall fraction.
    func register(_ name: String, weight: Double) {
        tracks[name] = Track(weight: weight)
    }

    func setTotal(_ name: String, units: Double, bytes: Int64?) {
        tracks[name]?.totalUnits = units
        tracks[name]?.totalBytes = bytes
    }

    /// Records already-downloaded data found on disk, without affecting the speed estimate.
    func restore(_ name: String, units: Double, bytes: Int64) {
        tracks[name]?.completedUnits += units
        tracks[name]?.completedBytes += bytes
        speedSamples.removeAll()
    }

    /// Forgets progress of a track whose data had to be thrown away.
    func reset(_ name: String) {
        tracks[name]?.completedUnits = 0
        tracks[name]?.completedBytes = 0
        speedSamples.removeAll()
    }

    /// Sets absolute progress, for engines that report totals rather than increments.
    func setProgress(_ name: String, units: Double, bytes: Int64) {
        tracks[name]?.completedUnits = units
        tracks[name]?.completedBytes = bytes
        let now = clock.now
        speedSamples.append((now, totalCompletedBytes))
        speedSamples.removeAll { now - $0.time > .seconds(4) }
        emitIfNeeded(force: false)
    }

    func advance(_ name: String, units: Double = 0, bytes: Int64) {
        tracks[name]?.completedUnits += units
        tracks[name]?.completedBytes += bytes
        let now = clock.now
        speedSamples.append((now, totalCompletedBytes))
        speedSamples.removeAll { now - $0.time > .seconds(4) }
        emitIfNeeded(force: false)
    }

    func flush() {
        emitIfNeeded(force: true)
    }

    // MARK: - Snapshot

    private var totalCompletedBytes: Int64 {
        tracks.values.reduce(0) { $0 + $1.completedBytes }
    }

    private func snapshot() -> DownloadProgress {
        let weightSum = tracks.values.reduce(0) { $0 + $1.weight }
        var fraction: Double?
        if weightSum > 0, tracks.values.allSatisfy({ $0.totalUnits > 0 }) {
            fraction = tracks.values.reduce(0) { sum, track in
                sum + track.weight / weightSum * min(1, track.completedUnits / track.totalUnits)
            }
        }

        let completed = totalCompletedBytes
        var total: Int64?
        if tracks.values.allSatisfy({ $0.totalBytes != nil }) {
            total = tracks.values.reduce(0) { $0 + ($1.totalBytes ?? 0) }
        } else if let fraction, fraction > 0.02 {
            // Segmented streams: extrapolate the size from progress so far.
            total = Int64(Double(completed) / fraction)
        }

        var speed: Double?
        if let first = speedSamples.first, let last = speedSamples.last, last.time > first.time {
            let elapsed = (last.time - first.time) / .seconds(1)
            speed = Double(last.bytes - first.bytes) / elapsed
        }
        return DownloadProgress(completedBytes: completed, totalBytes: total, fractionCompleted: fraction, bytesPerSecond: speed)
    }

    private func emitIfNeeded(force: Bool) {
        let now = clock.now
        guard force || now - lastEmission >= .milliseconds(250) else { return }
        lastEmission = now
        onUpdate(snapshot())
    }
}
