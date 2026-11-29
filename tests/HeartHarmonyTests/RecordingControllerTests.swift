//
//  RecordingControllerTests.swift
//  HeartHarmonyTests
//
//  Created by Sima Valizadeh on 2026-07-14.
//

import Foundation
import Testing
@testable import HeartHarmony

/// Records lifecycle calls and hands out session ids for assertions.
final class FakeRecordingSessionStore: RecordingSessionStore {
    var nextSessionId: Int64? = 1
    private(set) var startCount = 0
    private(set) var endedSessions: [Int64] = []
    private(set) var recoverCount = 0

    func startRecordingSession() -> Int64? {
        startCount += 1
        return nextSessionId
    }

    func endRecordingSession(sessionId: Int64) {
        endedSessions.append(sessionId)
    }

    func closeOrphanedSessions() {
        recoverCount += 1
    }
}

struct RecordingControllerTests {

    @Test func startsInactive() {
        let controller = RecordingController(store: FakeRecordingSessionStore())

        #expect(controller.isRecording == false)
        #expect(controller.currentSessionId == nil)
    }

    @Test func startIfNeededBeginsASession() {
        let store = FakeRecordingSessionStore()
        store.nextSessionId = 42
        let controller = RecordingController(store: store)

        let started = controller.startIfNeeded()

        #expect(started == true)
        #expect(controller.currentSessionId == 42)
        #expect(controller.isRecording)
        #expect(store.startCount == 1)
    }

    @Test func startIfNeededIsIdempotentWhileActive() {
        let store = FakeRecordingSessionStore()
        let controller = RecordingController(store: store)

        controller.startIfNeeded()
        let secondStart = controller.startIfNeeded()

        #expect(secondStart == false)
        #expect(store.startCount == 1)
    }

    @Test func endClosesActiveSession() {
        let store = FakeRecordingSessionStore()
        store.nextSessionId = 7
        let controller = RecordingController(store: store)
        controller.startIfNeeded()

        controller.end()

        #expect(store.endedSessions == [7])
        #expect(controller.currentSessionId == nil)
        #expect(controller.isRecording == false)
    }

    @Test func endWithoutActiveSessionDoesNothing() {
        let store = FakeRecordingSessionStore()
        let controller = RecordingController(store: store)

        controller.end()

        #expect(store.endedSessions.isEmpty)
    }

    @Test func canStartANewSessionAfterEnding() {
        let store = FakeRecordingSessionStore()
        store.nextSessionId = 1
        let controller = RecordingController(store: store)

        controller.startIfNeeded()
        controller.end()
        store.nextSessionId = 2
        let restarted = controller.startIfNeeded()

        #expect(restarted == true)
        #expect(controller.currentSessionId == 2)
        #expect(store.startCount == 2)
    }

    @Test func recoverOrphanedSessionsDelegatesToStore() {
        let store = FakeRecordingSessionStore()
        let controller = RecordingController(store: store)

        controller.recoverOrphanedSessions()

        #expect(store.recoverCount == 1)
    }
}
