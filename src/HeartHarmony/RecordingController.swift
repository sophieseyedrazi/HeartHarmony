//
//  RecordingController.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-07-14.
//

import Foundation

/// Persistence operations for the recording-session lifecycle.
///
/// Behind a protocol so `RecordingController` can be unit tested without
/// touching real SQLite.
protocol RecordingSessionStore {
    func startRecordingSession() -> Int64?
    func endRecordingSession(sessionId: Int64)
    func closeOrphanedSessions()
}

extension DatabaseManager: RecordingSessionStore {}

/// Owns the recording-session lifecycle: starting a session, ending it, and
/// tracking which session (if any) is currently active.
///
/// This was previously tangled into `HeartRateBluetoothManager`. Pulling it
/// out lets the manager focus on CoreBluetooth and makes the lifecycle
/// independently testable — and gives one place to recover sessions that a
/// previous run left open (e.g. the app was killed while recording).
final class RecordingController {
    private(set) var currentSessionId: Int64?

    private let store: RecordingSessionStore

    init(store: RecordingSessionStore = DatabaseManager.shared) {
        self.store = store
    }

    var isRecording: Bool {
        currentSessionId != nil
    }

    /// Starts a new session unless one is already active.
    /// - Returns: `true` if a new session began, `false` if one was already running.
    @discardableResult
    func startIfNeeded() -> Bool {
        guard currentSessionId == nil else { return false }
        currentSessionId = store.startRecordingSession()
        return true
    }

    /// Ends the active session, if any.
    func end() {
        if let sessionId = currentSessionId {
            store.endRecordingSession(sessionId: sessionId)
        }
        currentSessionId = nil
    }

    /// Closes any sessions left open by a previous run. Safe to call at launch:
    /// a fresh controller has no active session, so only genuine leftovers are
    /// affected.
    func recoverOrphanedSessions() {
        store.closeOrphanedSessions()
    }
}
