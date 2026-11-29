//
//  HeartRateProcessorTests.swift
//  HeartHarmonyTests
//
//  Created by Sima Valizadeh on 2026-07-14.
//

import Foundation
import Testing
@testable import HeartHarmony

/// Records every persistence call so tests can assert what was written.
final class SpyHeartRateStore: HeartRateStore {
    private(set) var recordedSamples: [(
        sessionId: Int64,
        bpm: Int,
        rrIntervals: [Double],
        metrics: LiveMetricsSnapshot
    )] = []

    func recordSample(
        sessionId: Int64,
        bpm: Int,
        rrIntervals: [Double],
        metrics: LiveMetricsSnapshot
    ) {
        recordedSamples.append((sessionId, bpm, rrIntervals, metrics))
    }
}

/// A repeatable series of plausible RR intervals around 1 s.
///
/// The variation is not cosmetic: constant intervals give SDNN = 0, which
/// makes `HRVNonlinearCalculator` bail out before SampEn and would leave the
/// nonlinear family permanently nil.
func rrSeries(count: Int, from index: Int) -> [Double] {
    (0..<count).map { offset in
        let n = Double(index + offset)
        return 1.0 + 0.04 * sin(n / 3.0) + 0.01 * cos(n / 1.7)
    }
}

struct HeartRateProcessorTests {

    // MARK: - Output

    @Test func outputMirrorsMeasurement() {
        let processor = HeartRateProcessor(store: SpyHeartRateStore())
        let measurement = HeartRateMeasurement(bpm: 72, rrIntervals: [0.8, 0.82])

        let output = processor.process(measurement, sessionId: nil)

        #expect(output.bpm == 72)
        #expect(output.rrIntervals == [0.8, 0.82])
    }

    @Test func computesHRVOnceEnoughIntervalsAccumulate() {
        let processor = HeartRateProcessor(store: SpyHeartRateStore())

        // One interval is not enough for HRV.
        let first = processor.process(
            HeartRateMeasurement(bpm: 60, rrIntervals: [1.0]),
            sessionId: nil
        )
        #expect(first.hrvMetrics == nil)

        // A second interval crosses the threshold.
        let second = processor.process(
            HeartRateMeasurement(bpm: 60, rrIntervals: [0.9]),
            sessionId: nil
        )
        #expect(second.hrvMetrics != nil)
    }

    // MARK: - Rolling window

    @Test func trimsRollingWindowToMaximum() {
        let processor = HeartRateProcessor(
            store: SpyHeartRateStore(),
            maxRollingRRIntervals: 3
        )

        processor.process(
            HeartRateMeasurement(bpm: 60, rrIntervals: [0.1, 0.2, 0.3, 0.4, 0.5]),
            sessionId: nil
        )

        // Only the most recent 3 intervals are retained.
        #expect(processor.rollingRRIntervals == [0.3, 0.4, 0.5])
    }

    @Test func windowAccumulatesAcrossCalls() {
        let processor = HeartRateProcessor(
            store: SpyHeartRateStore(),
            maxRollingRRIntervals: 4
        )

        processor.process(HeartRateMeasurement(bpm: 60, rrIntervals: [0.1, 0.2]), sessionId: nil)
        processor.process(HeartRateMeasurement(bpm: 60, rrIntervals: [0.3, 0.4]), sessionId: nil)

        #expect(processor.rollingRRIntervals == [0.1, 0.2, 0.3, 0.4])
    }

    @Test func resetClearsRollingWindow() {
        let processor = HeartRateProcessor(store: SpyHeartRateStore())
        processor.process(HeartRateMeasurement(bpm: 60, rrIntervals: [0.8, 0.9]), sessionId: nil)

        processor.reset()

        #expect(processor.rollingRRIntervals.isEmpty)
    }

    // MARK: - Persistence

    @Test func persistsSampleWithItsRRIntervalsWhenSessionActive() {
        let store = SpyHeartRateStore()
        let processor = HeartRateProcessor(store: store)

        processor.process(
            HeartRateMeasurement(bpm: 65, rrIntervals: [0.9, 0.95]),
            sessionId: 42
        )

        // A single batched write carries the sample and all its RR intervals.
        #expect(store.recordedSamples.count == 1)
        #expect(store.recordedSamples.first?.sessionId == 42)
        #expect(store.recordedSamples.first?.bpm == 65)
        #expect(store.recordedSamples.first?.rrIntervals == [0.9, 0.95])
    }

    @Test func logsOnlyTheMetricFamiliesThatHaveEnoughData() {
        let store = SpyHeartRateStore()
        let processor = HeartRateProcessor(store: store)

        // Two intervals are enough for time domain, but well short of the 30
        // nonlinear needs and the 30-plus-60-seconds frequency needs.
        processor.process(
            HeartRateMeasurement(bpm: 65, rrIntervals: [0.9, 0.95]),
            sessionId: 42
        )

        let snapshot = store.recordedSamples.first?.metrics
        #expect(snapshot?.timeDomain != nil)
        #expect(snapshot?.nonlinear == nil)
        #expect(snapshot?.frequency == nil)
    }

    @Test func logsEachFamilyWithTheWindowItWasComputedOver() throws {
        let store = SpyHeartRateStore()
        let processor = HeartRateProcessor(store: store)

        // Feed two minutes of ~1 s intervals, two per notification, so every
        // family's window fills and all three start returning estimates.
        for notification in 0..<60 {
            processor.process(
                HeartRateMeasurement(
                    bpm: 60,
                    rrIntervals: rrSeries(count: 2, from: notification * 2)
                ),
                sessionId: 42
            )
        }

        let last = try #require(store.recordedSamples.last?.metrics)

        // Time-domain and nonlinear describe the count-based rolling window.
        let rollingCount = processor.rollingRRIntervals.count
        let rollingSeconds = processor.rollingRRIntervals.reduce(0, +)
        let timeDomain = try #require(last.timeDomain)
        #expect(timeDomain.windowRRCount == rollingCount)
        #expect(timeDomain.windowSeconds == rollingSeconds)

        let nonlinear = try #require(last.nonlinear)
        #expect(nonlinear.windowRRCount == rollingCount)
        #expect(nonlinear.windowSeconds == rollingSeconds)

        // Frequency describes its own duration-trimmed window. At this ~1 s
        // mean the two windows happen to hold the same number of intervals;
        // they diverge as soon as the heart rate moves away from 60 bpm.
        let frequency = try #require(last.frequency)
        #expect(frequency.windowRRCount == processor.frequencyRRWindow.count)
        #expect(frequency.windowSeconds == processor.frequencyRRWindow.reduce(0, +))
    }

    @Test func startsLoggingEachFamilyAtItsOwnThreshold() {
        let store = SpyHeartRateStore()
        let processor = HeartRateProcessor(store: store)

        for notification in 0..<60 {
            processor.process(
                HeartRateMeasurement(
                    bpm: 60,
                    rrIntervals: rrSeries(count: 2, from: notification * 2)
                ),
                sessionId: 42
            )
        }

        let total = store.recordedSamples.count
        let timeDomainCount = store.recordedSamples.filter { $0.metrics.timeDomain != nil }.count
        let nonlinearCount = store.recordedSamples.filter { $0.metrics.nonlinear != nil }.count
        let frequencyCount = store.recordedSamples.filter { $0.metrics.frequency != nil }.count

        // Time domain is available almost immediately; the other two need
        // longer windows, so each logs strictly fewer rows than the last.
        #expect(timeDomainCount == total)
        #expect(nonlinearCount < timeDomainCount)
        #expect(frequencyCount < nonlinearCount)
        #expect(frequencyCount > 0)
    }

    @Test func persistsNothingWithoutSession() {
        let store = SpyHeartRateStore()
        let processor = HeartRateProcessor(store: store)

        let output = processor.process(
            HeartRateMeasurement(bpm: 65, rrIntervals: [0.9, 0.95]),
            sessionId: nil
        )

        #expect(store.recordedSamples.isEmpty)
        // HRV/window still update even when nothing is persisted.
        #expect(output.rrIntervals == [0.9, 0.95])
        #expect(processor.rollingRRIntervals == [0.9, 0.95])
    }
}
