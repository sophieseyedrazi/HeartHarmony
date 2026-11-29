//
//  ContentView.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-05-24.
//

//
//  ContentView.swift
//  HeartHarmony
//

import SwiftUI

struct ContentView: View {
    @ObservedObject var bluetooth: HeartRateBluetoothManager

    /// Backs the summary line on the saved-sessions card. Reloaded whenever
    /// the screen appears, which also covers returning from `SessionsView`.
    @StateObject private var sessions = SessionsViewModel()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {

                    titleSection

                    bpmSection

                    rrIntervalsSection

                    ActivityControlsView(
                        latestActivityEvent: bluetooth.latestActivityEvent
                    ) { eventType, label in
                        bluetooth.saveUserEvent(eventType: eventType, label: label)
                    }

                    savedSessionsCard

                    hrvMetricsSection
                }
                .padding()
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink {
                        SessionsView()
                    } label: {
                        Label(
                            "Saved sessions",
                            systemImage: "clock.arrow.circlepath"
                        )
                    }
                }
            }
            .onAppear {
                sessions.load()
            }
        }
    }

    private var titleSection: some View {
        VStack(spacing: 8) {
            Text("HeartHarmony")
                .font(.largeTitle)
                .bold()

            Text(bluetooth.statusText)
                .foregroundStyle(.secondary)
        }
    }

    private var bpmSection: some View {
        VStack(spacing: 8) {
            if let bpm = bluetooth.bpm {
                Text("\(bpm) BPM")
                    .font(.system(size: 56, weight: .bold))
            } else {
                Text("-- BPM")
                    .font(.system(size: 56, weight: .bold))
            }
        }
    }

    private var hrvMetricsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Time Domain Metrics")
                .font(.subheadline.weight(.semibold))

            if let metrics = bluetooth.hrvMetrics {
                Text(String(format: "Mean RR: %.3f sec", metrics.meanRR))
                Text(String(format: "Median RR: %.3f sec", metrics.medianRR))
                Text(String(format: "Mean HR: %.1f BPM", metrics.meanHR))
                Text(String(format: "Min/Max HR: %.1f / %.1f BPM", metrics.minHR, metrics.maxHR))
                Text(String(format: "SDNN: %.4f", metrics.sdnn))
                Text(String(format: "SDSD: %.4f", metrics.sdsd))
                Text(String(format: "RMSSD: %.4f", metrics.rmssd))
                Text(String(format: "NN50 / pNN50: %d / %.1f%%", metrics.nn50, metrics.pnn50))
                Text(String(format: "NN20 / pNN20: %d / %.1f%%", metrics.nn20, metrics.pnn20))
                Text(String(format: "CVNN: %.3f", metrics.cvnn))
                Text(String(format: "CVSD: %.3f", metrics.cvsd))
                Text(String(format: "HRV Triangular Index: %.2f", metrics.hrvTriangularIndex))
                Text(String(format: "TINN: %.4f sec", metrics.tinn))
            } else {
                Text("Waiting for enough RR intervals...")
                    .foregroundStyle(.secondary)
            }

            Divider()

            Text("Frequency Domain (LF / HF)")
                .font(.subheadline.weight(.semibold))

            if let freq = bluetooth.hrvFrequencyMetrics {
                Text(String(format: "LF Power: %.1f ms²", freq.lfPower))
                Text(String(format: "HF Power: %.1f ms²", freq.hfPower))
                Text(String(format: "Total Power: %.1f ms²", freq.totalPower))
                Text(String(format: "LF/HF Ratio: %.2f", freq.lfhfRatio))
                Text(String(format: "LF n.u. / HF n.u.: %.1f / %.1f", freq.lfNormalized, freq.hfNormalized))
                Text(String(format: "LF Peak: %.3f Hz", freq.lfPeak))
                Text(String(format: "HF Peak: %.3f Hz", freq.hfPeak))
                Text(String(format: "HHI: %.2f", freq.hhi))
                Text(String(format: "HHI Peak Frequency: %.3f Hz", freq.hhiPeakFrequency))
                Text(String(format: "HHI Peak Power: %.1f ms²", freq.hhiPeakPower))
                Text(String(format: "HHI Total Power: %.1f ms²", freq.hhiTotalPower))
            } else {
                Text("Collecting ~2 min of intervals for spectral analysis...")
                    .foregroundStyle(.secondary)
            }

            Divider()

            Text("Nonlinear Metrics")
                .font(.subheadline.weight(.semibold))

            if let nl = bluetooth.hrvNonlinearMetrics {
                Text(String(format: "SD1: %.4f sec", nl.sd1))
                Text(String(format: "SD2: %.4f sec", nl.sd2))
                Text(String(format: "SD1/SD2: %.3f", nl.sd1sd2Ratio))
                Text(String(format: "Ellipse Area: %.5f sec²", nl.ellipseArea))
                Text(String(format: "Sample Entropy: %.3f", nl.sampleEntropy))
                Text(String(format: "DFA α1: %.3f", nl.dfaAlpha1))
            } else {
                Text("Collecting intervals for nonlinear analysis...")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.thinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    /// How many RR-interval rows the section always renders.
    ///
    /// A single heart-rate notification carries a variable number of RR
    /// intervals (typically one or two at rest), so rendering one row per
    /// interval made the section's height change on every update and shifted
    /// everything below it. Rendering a fixed number of rows — padding the
    /// unused ones with invisible placeholders — keeps the height constant.
    private static let displayedRRIntervalCount = 3

    private var rrIntervalsSection: some View {
        VStack(spacing: 8) {
            Text("Live RR intervals")
                .font(.headline)

            if bluetooth.rrIntervals.isEmpty {
                Text("No RR intervals yet")
                    .foregroundStyle(.secondary)

                ForEach(1..<Self.displayedRRIntervalCount, id: \.self) { _ in
                    reservedRRRow
                }
            } else {
                let shown = bluetooth.rrIntervals.prefix(
                    Self.displayedRRIntervalCount
                )

                ForEach(Array(shown.enumerated()), id: \.offset) { _, rr in
                    Text(String(format: "%.3f sec", rr))
                }

                ForEach(shown.count..<Self.displayedRRIntervalCount, id: \.self) { _ in
                    reservedRRRow
                }
            }
        }
    }

    /// An invisible row occupying exactly one line, reserving space so the
    /// RR-interval section's height never changes.
    private var reservedRRRow: some View {
        Text(" ").hidden()
    }

    private var savedSessionsCard: some View {
        NavigationLink {
            SessionsView()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "square.stack.3d.up")
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Saved Sessions")
                        .font(.system(.body, design: .rounded, weight: .semibold))

                    Text(savedSessionsSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    /// "12 sessions · last Jul 26 at 2:28 PM", or a placeholder when the
    /// database is still empty.
    private var savedSessionsSummary: String {
        // Sessions arrive newest-first, so the first one is the most recent.
        guard let latest = sessions.sessions.first else {
            return "No sessions recorded yet"
        }

        let count = sessions.sessions.count
        let noun = count == 1 ? "session" : "sessions"
        let started = latest.startedAt.formatted(
            date: .abbreviated,
            time: .shortened
        )

        return "\(count) \(noun) · last \(started)"
    }
}

#Preview {
    ContentView(bluetooth: HeartRateBluetoothManager())
}
