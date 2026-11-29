//
//  SessionRepository.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-07-14.
//

import Foundation

/// Read access to recorded sessions and their samples.
///
/// Views depend on this protocol rather than `DatabaseManager.shared`
/// directly, so screens can be driven by fake data in previews and tests,
/// and the concrete data source can change (e.g. background-queue reads)
/// without touching the UI.
protocol SessionRepository {
    func fetchRecordingSessions() -> [RecordingSession]
    func fetchHeartRateSamples(sessionId: Int64) -> [HeartRateSample]
    func fetchRRIntervals(sessionId: Int64) -> [RRIntervalSample]
    func fetchTimeDomainMetrics(sessionId: Int64) -> [TimeDomainMetricSample]
    func fetchNonlinearMetrics(sessionId: Int64) -> [NonlinearMetricSample]
    func fetchFrequencyMetrics(sessionId: Int64) -> [FrequencyMetricSample]
    func fetchUserEvents(sessionId: Int64) -> [UserEvent]
}

extension DatabaseManager: SessionRepository {}
