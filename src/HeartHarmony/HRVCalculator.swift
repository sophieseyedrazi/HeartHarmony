//
//  HRVCalculator.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-05-27.
//

import Foundation

final class HRVCalculator {

    /// Identifies the configuration that produced a metric. Written to every
    /// `time_domain_metrics` row so values computed under different settings
    /// are never silently compared.
    ///
    /// **Bump this whenever anything below changes** — the geometric bin
    /// width, the NN50/NN20 thresholds, the sample-vs-population divisors, or
    /// the TINN fit. Versioned independently of the frequency and nonlinear
    /// families, so retuning one does not invalidate the others.
    ///
    /// - 1: Task Force (1996) definitions; 1/128 s geometric bins; SDNN and
    ///   SDSD as sample standard deviations (÷N-1); NN50/NN20 thresholds at
    ///   50 ms / 20 ms; TINN by least-squares triangle fit.
    static let algorithmVersion = 1

    /// Histogram bin width for geometric measures, per the Task Force (1996)
    /// standard: 1/128 s ≈ 7.8125 ms.
    private static let geometricBinWidth = 1.0 / 128.0

    static func compute(rrIntervals: [Double]) -> HRVMetrics? {

        guard rrIntervals.count >= 2 else {
            return nil
        }

        // RR intervals are in seconds
        let count = Double(rrIntervals.count)

        // MARK: Central tendency

        let meanRR = rrIntervals.reduce(0, +) / count
        let meanHR = 60.0 / meanRR
        let medianRR = median(of: rrIntervals)

        // HR extremes are the reciprocals of the RR extremes: the longest RR
        // interval is the slowest (minimum) heart rate, and vice versa.
        let minRR = rrIntervals.min()!
        let maxRR = rrIntervals.max()!
        let minHR = 60.0 / maxRR
        let maxHR = 60.0 / minRR

        // MARK: SDNN — sample standard deviation of NN intervals (÷N-1)

        let sumSquaredDev = rrIntervals
            .map { pow($0 - meanRR, 2) }
            .reduce(0, +)
        let sdnn = sqrt(sumSquaredDev / (count - 1))

        // MARK: Successive differences

        var successiveDiffs: [Double] = []
        for i in 1..<rrIntervals.count {
            successiveDiffs.append(rrIntervals[i] - rrIntervals[i - 1])
        }
        let diffCount = Double(successiveDiffs.count)

        // RMSSD — root mean square of successive differences
        let meanSquaredDiff = successiveDiffs
            .map { $0 * $0 }
            .reduce(0, +) / diffCount
        let rmssd = sqrt(meanSquaredDiff)

        // SDSD — standard deviation of successive differences (sample, ÷N-1).
        // Requires at least two successive differences.
        let sdsd: Double
        if successiveDiffs.count >= 2 {
            let meanDiff = successiveDiffs.reduce(0, +) / diffCount
            let sumSquaredDiffDev = successiveDiffs
                .map { pow($0 - meanDiff, 2) }
                .reduce(0, +)
            sdsd = sqrt(sumSquaredDiffDev / (diffCount - 1))
        } else {
            sdsd = 0
        }

        // MARK: Threshold counts (NN50 / pNN50, NN20 / pNN20)

        let nn50 = successiveDiffs.filter { abs($0) > 0.05 }.count
        let pnn50 = Double(nn50) / diffCount * 100.0

        let nn20 = successiveDiffs.filter { abs($0) > 0.02 }.count
        let pnn20 = Double(nn20) / diffCount * 100.0

        // MARK: Coefficients of variation

        let cvnn = meanRR != 0 ? sdnn / meanRR : 0
        let cvsd = meanRR != 0 ? rmssd / meanRR : 0

        // MARK: Geometric measures

        let (hrvTriangularIndex, tinn) = geometricMeasures(for: rrIntervals)

        return HRVMetrics(
            meanRR: meanRR,
            medianRR: medianRR,
            meanHR: meanHR,
            minHR: minHR,
            maxHR: maxHR,
            sdnn: sdnn,
            sdsd: sdsd,
            rmssd: rmssd,
            nn50: nn50,
            pnn50: pnn50,
            nn20: nn20,
            pnn20: pnn20,
            cvnn: cvnn,
            cvsd: cvsd,
            hrvTriangularIndex: hrvTriangularIndex,
            tinn: tinn
        )
    }

    // MARK: - Helpers

    private static func median(of values: [Double]) -> Double {
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count % 2 == 0 {
            return (sorted[mid - 1] + sorted[mid]) / 2.0
        } else {
            return sorted[mid]
        }
    }

    /// Computes the HRV triangular index and TINN from the RR-interval density
    /// histogram (bin width 1/128 s).
    ///
    /// - Triangular index = total number of NN intervals / height of the modal
    ///   (most populated) bin.
    /// - TINN = baseline width (in seconds) of the triangle that, peaking at the
    ///   modal bin, best approximates the histogram in a least-squares sense.
    private static func geometricMeasures(
        for rrIntervals: [Double]
    ) -> (triangularIndex: Double, tinn: Double) {

        let binWidth = geometricBinWidth

        guard let minRR = rrIntervals.min(),
              let maxRR = rrIntervals.max(),
              maxRR > minRR else {
            return (0, 0)
        }

        // Build the density histogram.
        let binCount = Int(((maxRR - minRR) / binWidth).rounded(.down)) + 1
        var histogram = [Int](repeating: 0, count: binCount)
        for rr in rrIntervals {
            var index = Int(((rr - minRR) / binWidth).rounded(.down))
            index = max(0, min(binCount - 1, index))
            histogram[index] += 1
        }

        // Modal bin: the peak of the distribution (X, Y).
        guard let peakCount = histogram.max(), peakCount > 0,
              let peakIndex = histogram.firstIndex(of: peakCount) else {
            return (0, 0)
        }

        let triangularIndex = Double(rrIntervals.count) / Double(peakCount)

        // TINN: find N (left foot) and M (right foot) of a triangle with apex at
        // (peakIndex, peakCount) minimizing the squared error against the
        // histogram. Search bins on each side of the peak.
        let peakValue = Double(peakCount)
        var bestError = Double.greatestFiniteMagnitude
        var bestN = peakIndex
        var bestM = peakIndex

        for n in 0...peakIndex {
            for m in peakIndex..<binCount {
                let error = triangleError(
                    histogram: histogram,
                    apexIndex: peakIndex,
                    apexValue: peakValue,
                    leftFoot: n,
                    rightFoot: m
                )
                if error < bestError {
                    bestError = error
                    bestN = n
                    bestM = m
                }
            }
        }

        let tinn = Double(bestM - bestN) * binWidth
        return (triangularIndex, tinn)
    }

    /// Sum of squared differences between the histogram and a triangular
    /// interpolation with the given apex and feet (linear ramps to zero,
    /// zero outside `[leftFoot, rightFoot]`).
    private static func triangleError(
        histogram: [Int],
        apexIndex: Int,
        apexValue: Double,
        leftFoot: Int,
        rightFoot: Int
    ) -> Double {
        var error = 0.0
        for i in 0..<histogram.count {
            let modeled: Double
            if i < leftFoot || i > rightFoot {
                modeled = 0
            } else if i <= apexIndex {
                let span = Double(apexIndex - leftFoot)
                modeled = span == 0 ? apexValue
                    : apexValue * Double(i - leftFoot) / span
            } else {
                let span = Double(rightFoot - apexIndex)
                modeled = span == 0 ? apexValue
                    : apexValue * Double(rightFoot - i) / span
            }
            let diff = Double(histogram[i]) - modeled
            error += diff * diff
        }
        return error
    }
}
