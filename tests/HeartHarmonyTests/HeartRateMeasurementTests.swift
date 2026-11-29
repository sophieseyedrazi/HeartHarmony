//
//  HeartRateMeasurementTests.swift
//  HeartHarmonyTests
//
//  Created by Sima Valizadeh on 2026-07-13.
//

import Foundation
import Testing
@testable import HeartHarmony

struct HeartRateMeasurementTests {

    // MARK: - Heart rate value format

    @Test func parsesUInt8HeartRateWithoutRR() {
        // flags 0x00: 8-bit BPM, no RR. BPM = 60.
        let data = Data([0x00, 0x3C])

        let result = HeartRateMeasurement.parse(data)

        #expect(result.bpm == 60)
        #expect(result.rrIntervals.isEmpty)
    }

    @Test func parsesUInt16HeartRate() {
        // flags 0x01: 16-bit BPM. 300 = 0x012C, little-endian [0x2C, 0x01].
        let data = Data([0x01, 0x2C, 0x01])

        let result = HeartRateMeasurement.parse(data)

        #expect(result.bpm == 300)
        #expect(result.rrIntervals.isEmpty)
    }

    // MARK: - RR intervals

    @Test func parsesSingleRRInterval() {
        // flags 0x10: 8-bit BPM + RR. RR raw 1024 = 0x0400 -> 1.0 s.
        let data = Data([0x10, 0x3C, 0x00, 0x04])

        let result = HeartRateMeasurement.parse(data)

        #expect(result.bpm == 60)
        #expect(result.rrIntervals == [1.0])
    }

    @Test func parsesMultipleRRIntervals() {
        // Two RR values: 1024 -> 1.0 s, 512 = 0x0200 -> 0.5 s.
        let data = Data([0x10, 0x3C, 0x00, 0x04, 0x00, 0x02])

        let result = HeartRateMeasurement.parse(data)

        #expect(result.bpm == 60)
        #expect(result.rrIntervals == [1.0, 0.5])
    }

    @Test func parsesUInt16HeartRateWithRR() {
        // flags 0x11: 16-bit BPM (300) + RR (1024 -> 1.0 s).
        let data = Data([0x11, 0x2C, 0x01, 0x00, 0x04])

        let result = HeartRateMeasurement.parse(data)

        #expect(result.bpm == 300)
        #expect(result.rrIntervals == [1.0])
    }

    @Test func skipsEnergyExpendedField() {
        // flags 0x18: energy-expended (2 bytes, skipped) + RR.
        // BPM = 60, energy = 0xFFFF (ignored), RR raw 1024 -> 1.0 s.
        let data = Data([0x18, 0x3C, 0xFF, 0xFF, 0x00, 0x04])

        let result = HeartRateMeasurement.parse(data)

        #expect(result.bpm == 60)
        #expect(result.rrIntervals == [1.0])
    }

    @Test func ignoresTrailingOddByteInRRSection() {
        // A dangling single byte after a complete RR pair is dropped.
        let data = Data([0x10, 0x3C, 0x00, 0x04, 0x05])

        let result = HeartRateMeasurement.parse(data)

        #expect(result.rrIntervals == [1.0])
    }

    // MARK: - Malformed / short packets

    @Test func returnsEmptyForEmptyData() {
        #expect(HeartRateMeasurement.parse(Data()) == .empty)
    }

    @Test func returnsEmptyForFlagsOnly() {
        // Only the flags byte, no heart rate value.
        #expect(HeartRateMeasurement.parse(Data([0x00])) == .empty)
    }

    @Test func returnsEmptyWhenUInt16HeartRateTruncated() {
        // flags 0x01 promises a 16-bit value but only one byte follows.
        #expect(HeartRateMeasurement.parse(Data([0x01, 0x2C])) == .empty)
    }
}
