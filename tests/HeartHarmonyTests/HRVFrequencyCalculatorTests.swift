//
//  HRVFrequencyCalculatorTests.swift
//  HeartHarmonyTests
//
//  Created by Sima Valizadeh on 2026-07-25.
//

import Foundation
import Testing
@testable import HeartHarmony

/// Deterministic uniform noise, so spectral assertions never flake.
private struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    /// Returns a value in [-1, 1).
    mutating func nextSymmetric() -> Double {
        // xorshift64*
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        let value = state &* 2_685_821_657_736_338_717
        return Double(value >> 11) / Double(1 << 52) - 1.0
    }
}

/// Builds a synthetic RR series (seconds) whose interval length is modulated
/// sinusoidally at `frequency` Hz in *real time*, optionally with broadband
/// noise added on top.
private func modulatedRR(
    beats: Int,
    meanRR: Double = 1.0,
    amplitude: Double,
    frequency: Double,
    noiseAmplitude: Double = 0,
    seed: UInt64 = 0x5EED
) -> [Double] {
    var random = SeededRandom(seed: seed)
    var intervals: [Double] = []
    var elapsed = 0.0
    for _ in 0..<beats {
        let modulation = amplitude * sin(2.0 * Double.pi * frequency * elapsed)
        let noise = noiseAmplitude * random.nextSymmetric()
        let rr = meanRR + modulation + noise
        intervals.append(rr)
        elapsed += rr
    }
    return intervals
}

struct HRVFrequencyCalculatorTests {

    // MARK: - Peak selection

    @Test func hhiLocatesTheDrivingFrequency() throws {
        let rr = modulatedRR(beats: 240, amplitude: 0.06, frequency: 0.1)
        let metrics = try #require(HRVFrequencyCalculator.compute(rrIntervals: rr))

        #expect(abs(metrics.hhiPeakFrequency - 0.1) < 0.02)
    }

    @Test func hhiIsLargeForASingleDominantOscillation() throws {
        let rr = modulatedRR(beats: 240, amplitude: 0.06, frequency: 0.1)
        let metrics = try #require(HRVFrequencyCalculator.compute(rrIntervals: rr))

        // Nearly all the power sits inside the 0.03 Hz window around 0.1 Hz, so
        // the peak dominates the remainder of the spectrum several times over.
        #expect(metrics.hhi > 1.0)
    }

    @Test func peakOutsideTheSearchBandIsNotSelected() throws {
        // 0.3 Hz modulation lies above the 0.04–0.24 Hz search band, so HHI must
        // report a peak inside the band even though the spectrum's global
        // maximum is elsewhere.
        let rr = modulatedRR(beats: 240, amplitude: 0.04, frequency: 0.3)
        let metrics = try #require(HRVFrequencyCalculator.compute(rrIntervals: rr))

        #expect(metrics.hhiPeakFrequency >= HRVFrequencyCalculator.hhiSearchBand.low)
        #expect(metrics.hhiPeakFrequency <= HRVFrequencyCalculator.hhiSearchBand.high)
        // Out-of-band power lands entirely in the denominator, so HHI is small.
        #expect(metrics.hhi < 1.0)
    }

    // MARK: - Response to broadband noise

    @Test func hhiFallsAsBroadbandNoiseRises() throws {
        var previous = Double.greatestFiniteMagnitude

        for noise in [0.0, 0.01, 0.03, 0.06] {
            let rr = modulatedRR(
                beats: 240,
                amplitude: 0.06,
                frequency: 0.1,
                noiseAmplitude: noise
            )
            let metrics = try #require(
                HRVFrequencyCalculator.compute(rrIntervals: rr)
            )

            #expect(metrics.hhi < previous)
            previous = metrics.hhi
        }
    }

    // MARK: - Invariants and edge cases

    @Test func peakPowerIsASubsetOfTotalPower() throws {
        let rr = modulatedRR(
            beats: 240,
            amplitude: 0.05,
            frequency: 0.15,
            noiseAmplitude: 0.02
        )
        let metrics = try #require(HRVFrequencyCalculator.compute(rrIntervals: rr))

        #expect(metrics.hhi >= 0)
        #expect(metrics.hhiPeakPower > 0)
        #expect(metrics.hhiPeakPower <= metrics.hhiTotalPower)
    }

    @Test func hhiIsZeroForAFlatTachogram() throws {
        // No variability at all: the detrended signal is identically zero, so
        // there is no peak to find and HHI degrades to 0 rather than dividing
        // by zero.
        let rr = [Double](repeating: 1.0, count: 240)
        let metrics = try #require(HRVFrequencyCalculator.compute(rrIntervals: rr))

        #expect(metrics.hhi == 0)
        #expect(metrics.hhiPeakPower == 0)
        #expect(metrics.hhiTotalPower == 0)
    }

    @Test func tooLittleDataYieldsNoMetrics() {
        let rr = [Double](repeating: 1.0, count: 20)
        #expect(HRVFrequencyCalculator.compute(rrIntervals: rr) == nil)
    }

    // MARK: - Spectral resolution

    @Test func binSpacingResolvesTheHHIBandwidth() {
        let df = HRVFrequencyCalculator.resampleRate
            / Double(HRVFrequencyCalculator.fftLength)
        // The 0.03 Hz peak window must span several bins, otherwise the
        // integration collapses onto a single bin and understates peak power.
        #expect(HRVFrequencyCalculator.hhiBandwidth / df > 4)
    }
}
