//
//  HRVNonlinearCalculator.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-07-20.
//

import Foundation

/// Computes nonlinear HRV metrics from a window of RR intervals (seconds):
/// Poincaré descriptors (SD1, SD2, SD1/SD2, ellipse area), Sample Entropy, and
/// the short-term detrended-fluctuation-analysis exponent (DFA α1).
final class HRVNonlinearCalculator {

    /// Identifies the configuration that produced a metric. Written to every
    /// `nonlinear_metrics` row so values computed under different settings are
    /// never silently compared.
    ///
    /// **Bump this whenever anything below changes** — the SampEn embedding
    /// dimension or tolerance factor, the DFA box-size range, or the
    /// estimators themselves. Versioned independently of the time-domain and
    /// frequency families.
    ///
    /// - 1: Poincaré SD1/SD2 from successive-difference geometry;
    ///   SampEn(m=2, r=0.2·SDNN) with Chebyshev distance; DFA α1 over
    ///   non-overlapping boxes of 4–16 beats, capped so every scale has at
    ///   least four boxes.
    static let algorithmVersion = 1

    /// Minimum number of intervals required. DFA α1 uses boxes up to 16 beats
    /// and Sample Entropy needs a reasonable sample, so a short window would
    /// yield unstable estimates.
    static let minSampleCount = 30

    // Sample Entropy parameters (standard defaults).
    private static let sampEnM = 2
    private static let sampEnRFactor = 0.2

    // DFA α1 box-size range (beats).
    private static let dfaMinBox = 4
    private static let dfaMaxBox = 16

    static func compute(rrIntervals: [Double]) -> HRVNonlinearMetrics? {

        guard rrIntervals.count >= minSampleCount else { return nil }

        let poincare = poincare(rrIntervals)

        let sdnn = sampleStandardDeviation(rrIntervals)
        guard sdnn > 0,
              let sampEn = sampleEntropy(
                  rrIntervals, m: sampEnM, r: sampEnRFactor * sdnn
              ),
              let alpha1 = dfaAlpha(
                  rrIntervals, minBox: dfaMinBox, maxBox: dfaMaxBox
              ) else {
            return nil
        }

        return HRVNonlinearMetrics(
            sd1: poincare.sd1,
            sd2: poincare.sd2,
            sd1sd2Ratio: poincare.sd2 > 0 ? poincare.sd1 / poincare.sd2 : 0,
            ellipseArea: Double.pi * poincare.sd1 * poincare.sd2,
            sampleEntropy: sampEn,
            dfaAlpha1: alpha1
        )
    }

    // MARK: - Poincaré

    /// SD1/SD2 from the geometry of the Poincaré plot: consecutive points
    /// (RRₙ, RRₙ₊₁) projected onto the axes perpendicular to / along the line
    /// of identity. SD1 = SD of the perpendicular projection, SD2 the parallel.
    private static func poincare(_ rr: [Double]) -> (sd1: Double, sd2: Double) {
        var diffs: [Double] = []   // RRₙ − RRₙ₊₁
        var sums: [Double] = []    // RRₙ + RRₙ₊₁
        for i in 1..<rr.count {
            diffs.append(rr[i - 1] - rr[i])
            sums.append(rr[i - 1] + rr[i])
        }
        let sd1 = sampleStandardDeviation(diffs) / sqrt(2.0)
        let sd2 = sampleStandardDeviation(sums) / sqrt(2.0)
        return (sd1, sd2)
    }

    // MARK: - Sample Entropy

    /// SampEn(m, r): −ln(A/B), where B is the number of length-`m` template
    /// pairs matching within Chebyshev tolerance `r` and A the number of
    /// length-`m+1` matches. Returns nil if either count is zero.
    private static func sampleEntropy(
        _ data: [Double], m: Int, r: Double
    ) -> Double? {
        let n = data.count
        guard n > m + 1 else { return nil }

        func matches(templateLength len: Int) -> Int {
            var count = 0
            let lastStart = n - len
            guard lastStart >= 1 else { return 0 }
            for i in 0..<lastStart {
                for j in (i + 1)...lastStart {
                    var within = true
                    for k in 0..<len where abs(data[i + k] - data[j + k]) > r {
                        within = false
                        break
                    }
                    if within { count += 1 }
                }
            }
            return count
        }

        let b = matches(templateLength: m)
        let a = matches(templateLength: m + 1)
        guard b > 0, a > 0 else { return nil }
        return -log(Double(a) / Double(b))
    }

    // MARK: - Detrended fluctuation analysis

    /// DFA scaling exponent over box sizes `minBox…maxBox`: integrate the
    /// mean-removed series, fit and remove a linear trend within each
    /// non-overlapping box, measure the RMS fluctuation F(n), and take the
    /// slope of log F(n) vs log n.
    private static func dfaAlpha(
        _ data: [Double], minBox: Int, maxBox: Int
    ) -> Double? {
        let n = data.count
        guard n >= 2 * minBox else { return nil }

        let mean = data.reduce(0, +) / Double(n)
        var integrated: [Double] = []
        integrated.reserveCapacity(n)
        var running = 0.0
        for value in data {
            running += value - mean
            integrated.append(running)
        }

        // Cap the largest box so every scale has at least four boxes.
        let upperBox = min(maxBox, n / 4)
        guard upperBox >= minBox else { return nil }

        var logBox: [Double] = []
        var logF: [Double] = []
        for boxSize in minBox...upperBox {
            let boxes = n / boxSize
            guard boxes >= 1 else { continue }

            var squaredResidual = 0.0
            var points = 0
            for b in 0..<boxes {
                let start = b * boxSize
                let (slope, intercept) = leastSquaresLine(
                    integrated, start: start, length: boxSize
                )
                for k in 0..<boxSize {
                    let fit = intercept + slope * Double(k)
                    let residual = integrated[start + k] - fit
                    squaredResidual += residual * residual
                    points += 1
                }
            }

            let f = sqrt(squaredResidual / Double(points))
            if f > 0 {
                logBox.append(log(Double(boxSize)))
                logF.append(log(f))
            }
        }

        guard logBox.count >= 2 else { return nil }
        return slope(x: logBox, y: logF)
    }

    // MARK: - Numeric helpers

    private static func sampleStandardDeviation(_ values: [Double]) -> Double {
        let n = values.count
        guard n >= 2 else { return 0 }
        let mean = values.reduce(0, +) / Double(n)
        let sumSq = values.map { pow($0 - mean, 2) }.reduce(0, +)
        return sqrt(sumSq / Double(n - 1))
    }

    /// Least-squares line (slope, intercept) over `data[start..<start+length]`
    /// with the local x-axis 0…length-1.
    private static func leastSquaresLine(
        _ data: [Double], start: Int, length: Int
    ) -> (slope: Double, intercept: Double) {
        let localX = (0..<length).map { Double($0) }
        let localY = (0..<length).map { data[start + $0] }
        let s = slope(x: localX, y: localY)
        let meanX = localX.reduce(0, +) / Double(length)
        let meanY = localY.reduce(0, +) / Double(length)
        return (s, meanY - s * meanX)
    }

    /// Least-squares slope of y against x.
    private static func slope(x: [Double], y: [Double]) -> Double {
        let count = Double(x.count)
        let meanX = x.reduce(0, +) / count
        let meanY = y.reduce(0, +) / count
        var num = 0.0
        var den = 0.0
        for i in 0..<x.count {
            let dx = x[i] - meanX
            num += dx * (y[i] - meanY)
            den += dx * dx
        }
        return den != 0 ? num / den : 0
    }
}
