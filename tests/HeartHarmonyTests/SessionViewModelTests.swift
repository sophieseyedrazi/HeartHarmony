//
//  SessionViewModelTests.swift
//  HeartHarmonyTests
//
//  Created by Sima Valizadeh on 2026-07-14.
//

import Foundation
import Testing
@testable import HeartHarmony

/// In-memory `SessionRepository` for driving view models in tests.
final class FakeSessionRepository: SessionRepository {
    var sessions: [RecordingSession] = []
    var samplesBySession: [Int64: [HeartRateSample]] = [:]
    var rrBySession: [Int64: [RRIntervalSample]] = [:]
    var timeDomainMetricsBySession: [Int64: [TimeDomainMetricSample]] = [:]
    var nonlinearMetricsBySession: [Int64: [NonlinearMetricSample]] = [:]
    var frequencyMetricsBySession: [Int64: [FrequencyMetricSample]] = [:]
    var eventsBySession: [Int64: [UserEvent]] = [:]

    func fetchRecordingSessions() -> [RecordingSession] {
        sessions
    }

    func fetchHeartRateSamples(sessionId: Int64) -> [HeartRateSample] {
        samplesBySession[sessionId] ?? []
    }

    func fetchRRIntervals(sessionId: Int64) -> [RRIntervalSample] {
        rrBySession[sessionId] ?? []
    }

    func fetchTimeDomainMetrics(sessionId: Int64) -> [TimeDomainMetricSample] {
        timeDomainMetricsBySession[sessionId] ?? []
    }

    func fetchNonlinearMetrics(sessionId: Int64) -> [NonlinearMetricSample] {
        nonlinearMetricsBySession[sessionId] ?? []
    }

    func fetchFrequencyMetrics(sessionId: Int64) -> [FrequencyMetricSample] {
        frequencyMetricsBySession[sessionId] ?? []
    }

    func fetchUserEvents(sessionId: Int64) -> [UserEvent] {
        eventsBySession[sessionId] ?? []
    }
}

struct SessionsViewModelTests {

    @Test func startsEmpty() {
        let viewModel = SessionsViewModel(repository: FakeSessionRepository())
        #expect(viewModel.sessions.isEmpty)
    }

    @Test func loadPopulatesSessionsFromRepository() {
        let repository = FakeSessionRepository()
        repository.sessions = [
            RecordingSession(
                id: 1,
                startedAt: Date(timeIntervalSince1970: 1_000),
                endedAt: nil,
                sampleCount: 3,
                avgBPM: 70
            ),
            RecordingSession(
                id: 2,
                startedAt: Date(timeIntervalSince1970: 2_000),
                endedAt: Date(timeIntervalSince1970: 3_000),
                sampleCount: 0,
                avgBPM: nil
            )
        ]

        let viewModel = SessionsViewModel(repository: repository)
        viewModel.load()

        #expect(viewModel.sessions.map(\.id) == [1, 2])
    }
}

struct SessionDetailViewModelTests {

    @Test func loadPopulatesSamplesForRequestedSession() {
        let repository = FakeSessionRepository()
        repository.samplesBySession[7] = [
            HeartRateSample(id: 1, timestamp: Date(timeIntervalSince1970: 1), bpm: 60),
            HeartRateSample(id: 2, timestamp: Date(timeIntervalSince1970: 2), bpm: 61)
        ]
        repository.rrBySession[7] = [
            RRIntervalSample(id: 1, timestamp: Date(timeIntervalSince1970: 1), rrSeconds: 1.0)
        ]

        let viewModel = SessionDetailViewModel(repository: repository)
        viewModel.load(sessionId: 7)

        #expect(viewModel.heartRateSamples.map(\.bpm) == [60, 61])
        #expect(viewModel.rrIntervals.map(\.rrSeconds) == [1.0])
    }

    @Test func loadPopulatesUserEventsForRequestedSession() {
        let repository = FakeSessionRepository()
        repository.eventsBySession[7] = [
            UserEvent(id: 1, timestamp: Date(timeIntervalSince1970: 1), eventType: "state_marker", label: "I feel stressed"),
            UserEvent(id: 2, timestamp: Date(timeIntervalSince1970: 2), eventType: "activity_start", label: "Meditation started")
        ]

        let viewModel = SessionDetailViewModel(repository: repository)
        viewModel.load(sessionId: 7)

        #expect(viewModel.userEvents.map(\.label) == ["I feel stressed", "Meditation started"])
    }

    @Test func loadForUnknownSessionYieldsEmpty() {
        let viewModel = SessionDetailViewModel(repository: FakeSessionRepository())
        viewModel.load(sessionId: 999)

        #expect(viewModel.heartRateSamples.isEmpty)
        #expect(viewModel.rrIntervals.isEmpty)
        #expect(viewModel.userEvents.isEmpty)
    }
}
