//
//  SessionsView.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-05-27.
//

import SwiftUI

struct SessionsView: View {
    @StateObject private var viewModel = SessionsViewModel()

    var body: some View {
        List(viewModel.sessions) { session in
            NavigationLink {
                SessionDetailView(session: session)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Session \(session.id)")
                        .font(.headline)

                    Text("Started: \(session.startedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)

                    if let endedAt = session.endedAt {
                        Text("Ended: \(endedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption)
                    } else {
                        Text("Still active / not ended")
                            .font(.caption)
                    }

                    Text("Samples: \(session.sampleCount)")
                        .font(.caption)

                    if let avg = session.avgBPM {
                        Text(String(format: "Avg BPM: %.1f", avg))
                            .font(.caption)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle("Sessions")
        .onAppear {
            viewModel.load()
        }
    }
}
