//
//  SessionDetailViewModel.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-07-14.
//

import Foundation

/// Backs `SessionDetailView`: loads a single session's heart rate samples,
/// RR intervals, logged HRV metrics, and user events from a
/// `SessionRepository`.
final class SessionDetailViewModel: ObservableObject {
    @Published private(set) var heartRateSamples: [HeartRateSample] = []
    @Published private(set) var rrIntervals: [RRIntervalSample] = []

    /// The live HRV estimates recorded during the session, oldest first. Each
    /// is empty for sessions recorded before this logging existed, so any view
    /// over them must handle the no-data case rather than assume a series.
    @Published private(set) var timeDomainMetrics: [TimeDomainMetricSample] = []
    @Published private(set) var nonlinearMetrics: [NonlinearMetricSample] = []
    @Published private(set) var frequencyMetrics: [FrequencyMetricSample] = []

    @Published private(set) var userEvents: [UserEvent] = []

    private let repository: SessionRepository

    init(repository: SessionRepository = DatabaseManager.shared) {
        self.repository = repository
    }

    func load(sessionId: Int64) {
        heartRateSamples = repository.fetchHeartRateSamples(sessionId: sessionId)
        rrIntervals = repository.fetchRRIntervals(sessionId: sessionId)
        timeDomainMetrics = repository.fetchTimeDomainMetrics(sessionId: sessionId)
        nonlinearMetrics = repository.fetchNonlinearMetrics(sessionId: sessionId)
        frequencyMetrics = repository.fetchFrequencyMetrics(sessionId: sessionId)
        userEvents = repository.fetchUserEvents(sessionId: sessionId)
    }
}
