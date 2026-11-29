//
//  SessionsViewModel.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-07-14.
//

import Foundation

/// Backs `SessionsView`: loads the list of recorded sessions from a
/// `SessionRepository` so the view never touches the database directly.
final class SessionsViewModel: ObservableObject {
    @Published private(set) var sessions: [RecordingSession] = []

    private let repository: SessionRepository

    init(repository: SessionRepository = DatabaseManager.shared) {
        self.repository = repository
    }

    func load() {
        sessions = repository.fetchRecordingSessions()
    }
}
