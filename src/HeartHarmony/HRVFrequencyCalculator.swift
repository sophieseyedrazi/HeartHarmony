//
//  HRVFrequencyCalculator.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-07-20.
//

import Foundation
import Accelerate

/// Computes frequency-domain HRV metrics (LF / HF) from a window of RR
/// intervals.
///
/// Pipeline:
///  1. Build the RR tachogram — RR value (ms) against the cumulative time each
///     beat occurred. This series is unevenly sampled in time.
///  2. Resample onto a uniform 4 Hz grid with a natural cubic spline.
///  3. Detrend by subtracting the mean.
///  4. Estimate the power spectral density with Welch's method (Hann-windowed,
///     50%-overlapping segments, averaged periodograms) using Accelerate's DFT.
///  5. Integrate the PSD over the LF and HF bands.
///  6. Compute HHI — the power of the dominant peak relative to the rest of the
///     spectrum.
///
/// Input RR intervals are in seconds. All powers are returned in ms².
final class HRVFrequencyCalculator {

    /// Identifies the configuration that produced a metric. Every row logged
    /// to `frequency_metrics` carries it, so values computed under different
    /// settings are never silently compared or averaged together.
    ///
    /// **Bump this whenever anything below changes** — band edges, resample
    /// rate, segment/FFT length, HHI parameters, or the estimator itself.
    /// There is no way to recover which constants produced a row after the
    /// fact, so the version must be written at the time of computation.
    ///
    /// - 1: 4 Hz cubic-spline resampling; Welch PSD over ≤256-sample Hann
    ///   segments at 50% overlap, zero-padded to 1024; LF 0.04–0.15 Hz,
    ///   HF 0.15–0.40 Hz; HHI peak searched over 0.04–0.24 Hz with a 0.03 Hz
    ///   integration window against a 0–0.40 Hz spectrum.
    static let algorithmVersion = 1

    /// Uniform resampling rate for the tachogram (Hz).
    static let resampleRate = 4.0

    /// LF / HF band edges (Hz).
    static let lfBand = (low: 0.04, high: 0.15)
    static let hfBand = (low: 0.15, high: 0.40)

    /// HHI parameters. The dominant peak is searched for within
    /// `hhiSearchBand`; its power is the PSD integrated over a window of
    /// `hhiBandwidth` centred on that peak; the denominator is the whole
    /// `hhiSpectrumBand` minus the peak's power.
    static let hhiSearchBand = (low: 0.04, high: 0.24)
    static let hhiBandwidth = 0.03
    static let hhiSpectrumBand = (low: 0.0, high: 0.40)

    /// Minimum data required before a spectral estimate is attempted. LF spans
    /// down to 0.04 Hz (25 s per cycle), so a usable estimate needs on the
    /// order of a minute of intervals.
    static let minSampleCount = 30
    static let minDurationSeconds = 60.0

    static func compute(rrIntervals: [Double]) -> HRVFrequencyMetrics? {

        guard rrIntervals.count >= minSampleCount else { return nil }

        let totalDuration = rrIntervals.reduce(0, +)
        guard totalDuration >= minDurationSeconds else { return nil }

        // 1. Tachogram: x = cumulative beat time (s), y = RR interval (ms).
        var times: [Double] = []
        var values: [Double] = []
        var elapsed = 0.0
        for rr in rrIntervals {
            elapsed += rr
            times.append(elapsed)
            values.append(rr * 1000.0)
        }

        guard let start = times.first, let end = times.last, end > start else {
            return nil
        }

        // 2. Resample uniformly at `resampleRate` with a cubic spline.
        let step = 1.0 / resampleRate
        var query: [Double] = []
        var t = start
        while t <= end {
            query.append(t)
            t += step
        }
        guard query.count >= 64 else { return nil }

        let resampled = cubicSpline(x: times, y: values, query: query)

        // 3. Detrend (remove DC component).
        let mean = resampled.reduce(0, +) / Double(resampled.count)
        let detrended = resampled.map { $0 - mean }

        // 4. Welch PSD.
        guard let (freqs, psd, df) = welchPSD(signal: detrended, fs: resampleRate)
        else {
            return nil
        }

        // 5. Band integration.
        let lf = bandPower(freqs: freqs, psd: psd, band: lfBand, df: df)
        let hf = bandPower(freqs: freqs, psd: psd, band: hfBand, df: df)

        // 6. HHI.
        let hhi = heartHarmonyIndex(freqs: freqs, psd: psd, df: df)

        let total = lf.power + hf.power
        let lfhf = hf.power > 0 ? lf.power / hf.power : 0
        let lfNorm = total > 0 ? lf.power / total * 100.0 : 0
        let hfNorm = total > 0 ? hf.power / total * 100.0 : 0

        return HRVFrequencyMetrics(
            lfPower: lf.power,
            hfPower: hf.power,
            totalPower: total,
            lfhfRatio: lfhf,
            lfNormalized: lfNorm,
            hfNormalized: hfNorm,
            lfPeak: lf.peak,
            hfPeak: hf.peak,
            hhi: hhi.value,
            hhiPeakFrequency: hhi.peakFrequency,
            hhiPeakPower: hhi.peakPower,
            hhiTotalPower: hhi.totalPower
        )
    }

    // MARK: - Heart Harmony Index

    /// Locates the highest peak of the PSD within `hhiSearchBand`, integrates a
    /// `hhiBandwidth`-wide window centred on it to get the peak's power, and
    /// divides that by the power of the remainder of `hhiSpectrumBand`:
    ///
    ///     HHI = P_peak / (P_total - P_peak)
    ///
    /// The peak window always falls inside `hhiSpectrumBand`
    /// (0.04 - 0.015 = 0.025 Hz at the low end, 0.24 + 0.015 = 0.255 Hz at the
    /// high end), so `P_peak` is always a subset of `P_total`.
    ///
    /// Returns all zeros for a flat (zero-power) spectrum.
    private static func heartHarmonyIndex(
        freqs: [Double],
        psd: [Double],
        df: Double
    ) -> (value: Double, peakFrequency: Double, peakPower: Double, totalPower: Double) {

        // Highest bin inside the search band. Band edges are inclusive so a
        // peak sitting exactly on 0.04 or 0.24 Hz still qualifies.
        var peakValue = -1.0
        var peakFrequency = 0.0
        for i in 0..<psd.count
        where freqs[i] >= hhiSearchBand.low && freqs[i] <= hhiSearchBand.high {
            if psd[i] > peakValue {
                peakValue = psd[i]
                peakFrequency = freqs[i]
            }
        }
        guard peakValue > 0 else { return (0, 0, 0, 0) }

        let halfBandwidth = hhiBandwidth / 2.0
        var peakPower = 0.0
        var totalPower = 0.0
        for i in 0..<psd.count {
            let f = freqs[i]
            if f >= hhiSpectrumBand.low && f <= hhiSpectrumBand.high {
                totalPower += psd[i] * df
            }
            if abs(f - peakFrequency) <= halfBandwidth {
                peakPower += psd[i] * df
            }
        }

        let residual = totalPower - peakPower
        let value = residual > 0 ? peakPower / residual : 0
        return (value, peakFrequency, peakPower, totalPower)
    }

    // MARK: - Band integration

    /// Integrates the one-sided PSD over `[band.low, band.high)` (trapezoid-free
    /// rectangular sum, `power = Σ psd·df`) and reports the frequency of the
    /// most energetic bin in the band.
    private static func bandPower(
        freqs: [Double],
        psd: [Double],
        band: (low: Double, high: Double),
        df: Double
    ) -> (power: Double, peak: Double) {
        var power = 0.0
        var peakValue = -1.0
        var peakFreq = 0.0
        for i in 0..<psd.count where freqs[i] >= band.low && freqs[i] < band.high {
            power += psd[i] * df
            if psd[i] > peakValue {
                peakValue = psd[i]
                peakFreq = freqs[i]
            }
        }
        return (power, peakFreq)
    }

    // MARK: - Welch power spectral density

    /// Length each Hann-windowed segment is zero-padded to before the DFT.
    ///
    /// Segments are at most 256 samples, which at 4 Hz gives a raw bin spacing
    /// of 0.0156 Hz — too coarse to resolve HHI's 0.03 Hz peak window (it would
    /// select a single bin). Zero-padding to 1024 interpolates the spectrum onto
    /// a 0.0039 Hz grid, so that window spans ~8 bins. Zero-padding does not add
    /// true resolution, but band *integrals* stay correct because the PSD
    /// normalization below is unchanged.
    static let fftLength = 1024

    /// One-sided PSD (ms²/Hz) via Welch's method. Returns the frequency axis
    /// (Hz), the averaged periodogram and the bin spacing, or nil if the signal
    /// is too short.
    private static func welchPSD(
        signal: [Double],
        fs: Double
    ) -> (freqs: [Double], psd: [Double], df: Double)? {

        let n = signal.count

        // Segment length: largest power of two ≤ min(256, n).
        var segLength = 1
        while segLength * 2 <= min(256, n) { segLength *= 2 }
        guard segLength >= 64 else { return nil }

        let nfft = max(fftLength, segLength)
        let hop = segLength / 2
        let half = nfft / 2

        // Hann window and its power (for PSD normalization).
        let window = (0..<segLength).map {
            0.5 - 0.5 * cos(2.0 * Double.pi * Double($0) / Double(segLength - 1))
        }
        let windowPower = window.map { $0 * $0 }.reduce(0, +)

        guard let setup = vDSP_DFT_zop_CreateSetupD(
            nil, vDSP_Length(nfft), .FORWARD
        ) else { return nil }
        defer { vDSP_DFT_DestroySetupD(setup) }

        var accumulated = [Double](repeating: 0, count: half + 1)
        var segments = 0

        let imagIn = [Double](repeating: 0, count: nfft)
        var realOut = [Double](repeating: 0, count: nfft)
        var imagOut = [Double](repeating: 0, count: nfft)

        var startIndex = 0
        while startIndex + segLength <= n {
            // Windowed segment in the first `segLength` slots, zeros after.
            var realIn = [Double](repeating: 0, count: nfft)
            for i in 0..<segLength {
                realIn[i] = signal[startIndex + i] * window[i]
            }

            vDSP_DFT_ExecuteD(setup, realIn, imagIn, &realOut, &imagOut)

            for k in 0...half {
                let mag2 = realOut[k] * realOut[k] + imagOut[k] * imagOut[k]
                var p = mag2 / (fs * windowPower)
                // One-sided: double all but DC and Nyquist.
                if k != 0 && k != half { p *= 2 }
                accumulated[k] += p
            }

            segments += 1
            startIndex += hop
        }

        guard segments > 0 else { return nil }

        let psd = accumulated.map { $0 / Double(segments) }
        let df = fs / Double(nfft)
        let freqs = (0...half).map { Double($0) * df }
        return (freqs, psd, df)
    }

    // MARK: - Natural cubic spline

    /// Natural cubic-spline interpolation of `(x, y)` evaluated at the
    /// monotonically increasing `query` points. `x` must be strictly increasing
    /// (guaranteed here: it is a cumulative sum of positive RR intervals).
    static func cubicSpline(x: [Double], y: [Double], query: [Double]) -> [Double] {
        let n = x.count
        guard n >= 3 else {
            // Degenerate: fall back to linear interpolation.
            return query.map { q in
                guard n >= 2 else { return y.first ?? 0 }
                if q <= x[0] { return y[0] }
                if q >= x[n - 1] { return y[n - 1] }
                var i = 0
                while i < n - 1 && x[i + 1] < q { i += 1 }
                let h = x[i + 1] - x[i]
                let f = (q - x[i]) / h
                return y[i] + f * (y[i + 1] - y[i])
            }
        }

        // Solve the tridiagonal system for the second derivatives (m),
        // with natural boundary conditions m[0] = m[n-1] = 0.
        var sub = [Double](repeating: 0, count: n)
        var diag = [Double](repeating: 0, count: n)
        var sup = [Double](repeating: 0, count: n)
        var rhs = [Double](repeating: 0, count: n)

        diag[0] = 1
        diag[n - 1] = 1

        for i in 1..<(n - 1) {
            let h1 = x[i] - x[i - 1]
            let h2 = x[i + 1] - x[i]
            sub[i] = h1
            diag[i] = 2 * (h1 + h2)
            sup[i] = h2
            rhs[i] = 6 * ((y[i + 1] - y[i]) / h2 - (y[i] - y[i - 1]) / h1)
        }

        // Thomas algorithm.
        var cp = [Double](repeating: 0, count: n)
        var dp = [Double](repeating: 0, count: n)
        cp[0] = sup[0] / diag[0]
        dp[0] = rhs[0] / diag[0]
        for i in 1..<n {
            let m = diag[i] - sub[i] * cp[i - 1]
            cp[i] = sup[i] / m
            dp[i] = (rhs[i] - sub[i] * dp[i - 1]) / m
        }

        var m2 = [Double](repeating: 0, count: n)
        m2[n - 1] = dp[n - 1]
        for i in stride(from: n - 2, through: 0, by: -1) {
            m2[i] = dp[i] - cp[i] * m2[i + 1]
        }

        // Evaluate. `query` is monotonic, so advance a single cursor.
        var result = [Double]()
        result.reserveCapacity(query.count)
        var j = 0
        for q in query {
            if q <= x[0] { result.append(y[0]); continue }
            if q >= x[n - 1] { result.append(y[n - 1]); continue }
            while j < n - 1 && x[j + 1] < q { j += 1 }
            let h = x[j + 1] - x[j]
            let a = (x[j + 1] - q) / h
            let b = (q - x[j]) / h
            let val = a * y[j] + b * y[j + 1]
                + ((a * a * a - a) * m2[j] + (b * b * b - b) * m2[j + 1]) * (h * h) / 6.0
            result.append(val)
        }
        return result
    }
}
