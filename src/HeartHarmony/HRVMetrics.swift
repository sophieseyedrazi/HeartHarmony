//
//  HRVMetrics.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-05-27.
//

import Foundation

/// Time-domain HRV metrics.
///
/// All interval-based values (`meanRR`, `medianRR`, `sdnn`, `sdsd`, `rmssd`,
/// `tinn`) are expressed in **seconds** to match the units of the RR intervals
/// fed into `HRVCalculator`. Heart-rate values are in BPM. `cvnn`/`cvsd` are
/// dimensionless ratios and `hrvTriangularIndex` is unitless.
///
/// Note: SDANN and the SDNN index are intentionally omitted — both require
/// segmenting the recording into 5-minute windows, which is not meaningful for
/// the short rolling RR window this app maintains.
struct HRVMetrics: Equatable {
    // Central tendency
    let meanRR: Double        // s
    let medianRR: Double      // s
    let meanHR: Double        // BPM
    let minHR: Double         // BPM
    let maxHR: Double         // BPM

    // Dispersion of NN intervals
    let sdnn: Double          // s (sample standard deviation, ÷N-1)

    // Dispersion of successive differences
    let sdsd: Double          // s
    let rmssd: Double         // s

    // Successive-difference threshold counts
    let nn50: Int
    let pnn50: Double         // %
    let nn20: Int
    let pnn20: Double         // %

    // Coefficients of variation (normalized dispersion)
    let cvnn: Double          // sdnn / meanRR
    let cvsd: Double          // rmssd / meanRR

    // Geometric measures
    let hrvTriangularIndex: Double  // total NN count / modal bin count
    let tinn: Double                // s (triangular interpolation baseline width)
}
