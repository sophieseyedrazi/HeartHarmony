//
//  HeartRateProcessor.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-07-14.
//

import Foundation

/// Persistence sink for live heart rate data.
///
/// Declared as a protocol so `HeartRateProcessor` can be unit tested with a
/// spy instead of the real SQLite-backed `DatabaseManager`.
protocol HeartRateStore {
    func recordSample(
        sessionId: Int64,
        bpm: Int,
        rrIntervals: [Double],
        metrics: LiveMetricsSnapshot
    )
}

extension DatabaseManager: HeartRateStore {}

/// The values a single processed measurement produces for the UI to publish.
struct HeartRateProcessorOutput: Equatable {
    let bpm: Int
    let rrIntervals: [Double]
    let hrvMetrics: HRVMetrics?
    let hrvFrequencyMetrics: HRVFrequencyMetrics?
    let hrvNonlinearMetrics: HRVNonlinearMetrics?
}

/// Turns a parsed `HeartRateMeasurement` into the live state the UI shows,
/// maintaining the rolling RR-interval window, recomputing HRV, and
/// persisting samples for the active session.
///
/// This is the orchestration that used to live inline in
/// `HeartRateBluetoothManager`'s `didUpdateValueFor` callback. Pulling it out
/// keeps the manager focused on CoreBluetooth transport and makes the
/// windowing / HRV / persistence logic testable in isolation.
final class HeartRateProcessor {
    private let store: HeartRateStore
    private let maxRollingRRIntervals: Int
    private let frequencyWindowSeconds: Double
    private(set) var rollingRRIntervals: [Double] = []

    /// A separate, duration-trimmed window used for frequency-domain analysis.
    /// Unlike `rollingRRIntervals` (a fixed *count*), this holds the most recent
    /// intervals spanning up to `frequencyWindowSeconds` of real time, which is
    /// what spectral estimation requires.
    private(set) var frequencyRRWindow: [Double] = []

    init(
        store: HeartRateStore = DatabaseManager.shared,
        maxRollingRRIntervals: Int = 120,
        frequencyWindowSeconds: Double = 120
    ) {
        self.store = store
        self.maxRollingRRIntervals = maxRollingRRIntervals
        self.frequencyWindowSeconds = frequencyWindowSeconds
    }

    /// Clears the rolling windows. Call when a recording session begins or ends.
    func reset() {
        rollingRRIntervals.removeAll()
        frequencyRRWindow.removeAll()
    }

    /// Appends the measurement's RR intervals to the rolling window (trimmed to
    /// `maxRollingRRIntervals`), recomputes HRV over that window, persists the
    /// sample when a session is active, and returns the values to publish.
    @discardableResult
    func process(
        _ measurement: HeartRateMeasurement,
        sessionId: Int64?
    ) -> HeartRateProcessorOutput {
        rollingRRIntervals.append(contentsOf: measurement.rrIntervals)

        if rollingRRIntervals.count > maxRollingRRIntervals {
            rollingRRIntervals.removeFirst(
                rollingRRIntervals.count - maxRollingRRIntervals
            )
        }

        let metrics = HRVCalculator.compute(rrIntervals: rollingRRIntervals)
        let nonlinearMetrics = HRVNonlinearCalculator.compute(
            rrIntervals: rollingRRIntervals
        )

        // Maintain the duration-based frequency window: keep the most recent
        // intervals whose cumulative time stays within `frequencyWindowSeconds`.
        frequencyRRWindow.append(contentsOf: measurement.rrIntervals)
        var windowDuration = frequencyRRWindow.reduce(0, +)
        while frequencyRRWindow.count > 1,
              windowDuration - frequencyRRWindow[0] >= frequencyWindowSeconds {
            windowDuration -= frequencyRRWindow.removeFirst()
        }

        let frequencyMetrics = HRVFrequencyCalculator.compute(
            rrIntervals: frequencyRRWindow
        )

        if let sessionId {
            // Log each estimate alongside the sample that produced it, so the
            // stored series is exactly what the UI displayed. Time-domain and
            // nonlinear share the count-based rolling window; frequency has
            // its own duration-trimmed one. Both windows are current as of
            // this call, having been trimmed above.
            let rollingWindowSeconds = rollingRRIntervals.reduce(0, +)

            let snapshot = LiveMetricsSnapshot(
                timeDomain: metrics.map {
                    TimeDomainMetricRecord(
                        metrics: $0,
                        windowSeconds: rollingWindowSeconds,
                        windowRRCount: rollingRRIntervals.count
                    )
                },
                nonlinear: nonlinearMetrics.map {
                    NonlinearMetricRecord(
                        metrics: $0,
                        windowSeconds: rollingWindowSeconds,
                        windowRRCount: rollingRRIntervals.count
                    )
                },
                frequency: frequencyMetrics.map {
                    FrequencyMetricRecord(
                        metrics: $0,
                        windowSeconds: windowDuration,
                        windowRRCount: frequencyRRWindow.count
                    )
                }
            )

            store.recordSample(
                sessionId: sessionId,
                bpm: measurement.bpm,
                rrIntervals: measurement.rrIntervals,
                metrics: snapshot
            )
        }

        return HeartRateProcessorOutput(
            bpm: measurement.bpm,
            rrIntervals: measurement.rrIntervals,
            hrvMetrics: metrics,
            hrvFrequencyMetrics: frequencyMetrics,
            hrvNonlinearMetrics: nonlinearMetrics
        )
    }
}
