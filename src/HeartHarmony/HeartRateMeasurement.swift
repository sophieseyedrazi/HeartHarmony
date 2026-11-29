//
//  HeartRateMeasurement.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-07-13.
//

import Foundation

/// A parsed Bluetooth Heart Rate Measurement (characteristic 0x2A37).
///
/// The parsing is a pure function of the raw characteristic bytes, kept
/// separate from `HeartRateBluetoothManager` so it can be unit tested
/// without a live CoreBluetooth connection.
struct HeartRateMeasurement: Equatable {
    /// Beats per minute. Zero when the packet is malformed or too short.
    let bpm: Int

    /// RR intervals in seconds. Empty when the packet carries none.
    let rrIntervals: [Double]

    static let empty = HeartRateMeasurement(bpm: 0, rrIntervals: [])

    /// Parses a raw Heart Rate Measurement packet per the BLE spec.
    ///
    /// Flags byte layout used here:
    /// - bit 0: heart rate value format (0 = UInt8, 1 = UInt16)
    /// - bit 3: energy expended field present (2 bytes, skipped)
    /// - bit 4: one or more RR intervals present (UInt16 each, 1/1024 s)
    ///
    /// Returns `.empty` for packets that are too short to contain a value.
    static func parse(_ data: Data) -> HeartRateMeasurement {
        let bytes = [UInt8](data)
        guard bytes.count > 1 else { return .empty }

        let flags = bytes[0]
        let isHeartRateUInt16 = (flags & 0x01) != 0
        let hasEnergyExpended = (flags & 0x08) != 0
        let hasRRIntervals = (flags & 0x10) != 0

        var index = 1
        var bpm: Int

        if isHeartRateUInt16 {
            guard bytes.count >= index + 2 else { return .empty }
            bpm = Int(UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8)
            index += 2
        } else {
            bpm = Int(bytes[index])
            index += 1
        }

        if hasEnergyExpended {
            index += 2
        }

        var rrValues: [Double] = []

        if hasRRIntervals {
            while bytes.count >= index + 2 {
                let rawRR = UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
                let rrSeconds = Double(rawRR) / 1024.0
                rrValues.append(rrSeconds)
                index += 2
            }
        }

        return HeartRateMeasurement(bpm: bpm, rrIntervals: rrValues)
    }
}
