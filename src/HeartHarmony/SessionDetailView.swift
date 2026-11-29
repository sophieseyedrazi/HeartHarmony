//
//  SessionDetailView.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-05-27.
//

import SwiftUI
import Charts

struct SessionDetailView: View {
    let session: RecordingSession

    @StateObject private var viewModel = SessionDetailViewModel()

    var body: some View {
        List {
            Section("Heart Rate Over Time") {
                Chart(Array(viewModel.heartRateSamples.enumerated()), id: \.offset) { index, sample in
                    LineMark(
                        x: .value("Sample", index),
                        y: .value("BPM", sample.bpm)
                    )

                    PointMark(
                        x: .value("Sample", index),
                        y: .value("BPM", sample.bpm)
                    )
                }
                .frame(height: 220)
            }
            
            Section("RR Interval Variability") {
                Chart(Array(viewModel.rrIntervals.enumerated()), id: \.offset) { index, rr in
                    LineMark(
                        x: .value("Sample", index),
                        y: .value("RR Seconds", rr.rrSeconds)
                    )

                    PointMark(
                        x: .value("Sample", index),
                        y: .value("RR Seconds", rr.rrSeconds)
                    )
                }
                .frame(height: 220)
            }
            
            Section("Events") {
                if viewModel.userEvents.isEmpty {
                    Text("No events recorded")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.userEvents) { event in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.label)
                                .font(.headline)

                            Text(event.timestamp.formatted(date: .omitted, time: .standard))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section("Heart Rate Samples") {
                ForEach(viewModel.heartRateSamples) { sample in
                    VStack(alignment: .leading) {
                        Text("\(sample.bpm) BPM")
                            .font(.headline)

                        Text(sample.timestamp.formatted(date: .omitted, time: .standard))
                            .font(.caption)
                    }
                }
            }

            Section("RR Intervals") {
                ForEach(viewModel.rrIntervals) { rr in
                    VStack(alignment: .leading) {
                        Text(String(format: "%.3f sec", rr.rrSeconds))
                            .font(.headline)

                        Text(rr.timestamp.formatted(date: .omitted, time: .standard))
                            .font(.caption)
                    }
                }
            }
        }
        .navigationTitle("Session \(session.id)")
        .onAppear {
            viewModel.load(sessionId: session.id)
        }
    }
}
