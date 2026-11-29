//
//  HRVFrequencyMetrics.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-07-20.
//

import Foundation

/// Frequency-domain HRV metrics for the LF and HF bands.
///
/// Powers are expressed in **ms²** (the RR tachogram is analysed in
/// milliseconds). Peak frequencies are in Hz. Normalized units are computed
/// over LF + HF only.
///
/// VLF is intentionally excluded: reliable VLF estimation requires ~5-minute
/// recordings, whereas this app analyses a ~2-minute rolling window.
struct HRVFrequencyMetrics: Equatable {
    let lfPower: Double        // ms², 0.04–0.15 Hz
    let hfPower: Double        // ms², 0.15–0.40 Hz
    let totalPower: Double     // ms², LF + HF
    let lfhfRatio: Double      // LF / HF
    let lfNormalized: Double   // n.u.: LF / (LF + HF) × 100
    let hfNormalized: Double   // n.u.: HF / (LF + HF) × 100
    let lfPeak: Double         // Hz, dominant frequency within LF band
    let hfPeak: Double         // Hz, dominant frequency within HF band

    // Heart Harmony Index (HHI): how much of the spectrum's power is
    // concentrated in the single dominant oscillation, expressed as
    // `P_peak / (P_total - P_peak)`. High values indicate one narrow,
    // dominant rhythm (e.g. paced breathing driving a resonance peak); low
    // values indicate power spread broadly across the spectrum.
    //
    // Note `hhiTotalPower` spans 0–0.40 Hz and therefore *includes* VLF,
    // unlike `totalPower` above (LF + HF only). The two are not
    // interchangeable.
    let hhi: Double            // dimensionless
    let hhiPeakFrequency: Double  // Hz, highest peak within 0.04–0.24 Hz
    let hhiPeakPower: Double      // ms², integrated over hhiPeakFrequency ± 0.015 Hz
    let hhiTotalPower: Double     // ms², integrated over 0–0.40 Hz
}
