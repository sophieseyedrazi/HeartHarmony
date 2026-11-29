//
//  HeartDataModels.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-05-27.
//

import Foundation

struct RecordingSession: Identifiable {
    let id: Int64
    let startedAt: Date
    let endedAt: Date?
    let sampleCount: Int
    let avgBPM: Double?
}

struct HeartRateSample: Identifiable {
    let id: Int64
    let timestamp: Date
    let bpm: Int
}

struct RRIntervalSample: Identifiable {
    let id: Int64
    let timestamp: Date
    let rrSeconds: Double
}

struct UserEvent: Identifiable {
    let id: Int64
    let timestamp: Date
    let eventType: String
    let label: String
}

/// An HRV estimate as it was computed live, bundled with the window it came
/// from.
///
/// This is the write-side payload: `HeartRateProcessor` hands one to the store
/// alongside the sample that triggered it, and the store logs it verbatim. The
/// window fields are not decoration — a metric is uninterpretable without
/// knowing what it was derived from.
///
/// Generic over the metric family so the three logged families share one
/// shape; see the typealiases below.
struct MetricRecord<Metrics> {
    let metrics: Metrics
    /// Cumulative duration of the RR window actually used (s). Differs from
    /// the nominal window length, especially early in a session.
    let windowSeconds: Double
    /// Number of RR intervals in that window.
    let windowRRCount: Int
}

/// A logged HRV estimate read back from the database.
///
/// `algorithmVersion` records which calculator configuration produced it;
/// `lastRRIntervalId` is the id of the final RR interval in the window, which
/// together with `windowRRCount` pins down the exact input.
struct MetricSample<Metrics>: Identifiable {
    let id: Int64
    let timestamp: Date
    let algorithmVersion: Int
    let windowSeconds: Double
    let windowRRCount: Int
    let lastRRIntervalId: Int64?
    let metrics: Metrics
}

typealias TimeDomainMetricRecord = MetricRecord<HRVMetrics>
typealias NonlinearMetricRecord = MetricRecord<HRVNonlinearMetrics>
typealias FrequencyMetricRecord = MetricRecord<HRVFrequencyMetrics>

typealias TimeDomainMetricSample = MetricSample<HRVMetrics>
typealias NonlinearMetricSample = MetricSample<HRVNonlinearMetrics>
typealias FrequencyMetricSample = MetricSample<HRVFrequencyMetrics>

/// The metric families computed from a single measurement, as handed to the
/// store for logging.
///
/// Each is nil until its calculator has enough data — 2 intervals for time
/// domain, 30 for nonlinear, 30 intervals *and* 60 s for frequency — so the
/// three fields fill in at different points early in a session. `nonlinear`
/// can also drop back to nil mid-session when SampEn or DFA fail to converge.
///
/// Note the families do not share a window: time-domain and nonlinear are
/// computed over the count-based rolling window, frequency over the
/// duration-based one. Each record carries its own window description.
struct LiveMetricsSnapshot {
    let timeDomain: TimeDomainMetricRecord?
    let nonlinear: NonlinearMetricRecord?
    let frequency: FrequencyMetricRecord?
}
