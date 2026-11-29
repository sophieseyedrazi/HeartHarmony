//
//  HRVNonlinearMetrics.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-07-20.
//

import Foundation

/// Nonlinear HRV metrics.
///
/// Poincaré measures (`sd1`, `sd2`, `ellipseArea`) are in the same units as the
/// RR intervals — seconds (`ellipseArea` in s²). `sampleEntropy` and
/// `dfaAlpha1` are dimensionless.
struct HRVNonlinearMetrics: Equatable {
    // Poincaré plot
    let sd1: Double            // s — short-term variability
    let sd2: Double            // s — long-term variability
    let sd1sd2Ratio: Double    // SD1 / SD2
    let ellipseArea: Double    // s² — π · SD1 · SD2

    // Entropy
    let sampleEntropy: Double  // SampEn(m=2, r=0.2·SDNN)

    // Detrended fluctuation analysis
    let dfaAlpha1: Double       // short-term scaling exponent (boxes 4–16 beats)
}
