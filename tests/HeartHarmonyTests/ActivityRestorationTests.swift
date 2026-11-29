//
//  ActivityRestorationTests.swift
//  HeartHarmonyTests
//
//  Created by Sima Valizadeh on 2026-07-30.
//

import Foundation
import Testing
@testable import HeartHarmony

/// Covers reconstructing a running activity from the event log — the path that
/// gives an activity its banner, and so its Stop button, back after the app has
/// been terminated and relaunched mid-activity.
struct ActivityRestorationTests {

    private static let startedAt = Date(timeIntervalSince1970: 1_700_000_000)

    private static func event(
        _ eventType: String,
        _ label: String,
        at timestamp: Date = startedAt
    ) -> UserEvent {
        UserEvent(id: 1, timestamp: timestamp, eventType: eventType, label: label)
    }

    // MARK: - Restoring

    @Test func restoresActivityFromItsStartEvent() {
        let running = RunningActivity(
            latestActivityEvent: Self.event(
                TrackedActivity.startEventType,
                TrackedActivity.walking.eventLabel
            )
        )

        #expect(running?.activity == .walking)
        #expect(running?.startedAt == Self.startedAt)
    }

    @Test(arguments: [TrackedActivity.meditation, .walking, .exercise])
    func restoresEveryNonMomentaryActivity(_ activity: TrackedActivity) {
        let running = RunningActivity(
            latestActivityEvent: Self.event(
                activity.eventType,
                activity.eventLabel
            )
        )

        #expect(running?.activity == activity)
    }

    /// The elapsed time counts from when the activity was logged, not from when
    /// it was restored — otherwise a relaunch would silently reset the clock.
    @Test func startTimeComesFromTheLoggedEvent() {
        let loggedAt = Date(timeIntervalSince1970: 1_699_999_000)

        let running = RunningActivity(
            latestActivityEvent: Self.event(
                TrackedActivity.startEventType,
                TrackedActivity.exercise.eventLabel,
                at: loggedAt
            )
        )

        #expect(running?.startedAt == loggedAt)
    }

    // MARK: - Not restoring

    @Test func restoresNothingWhenTheLogEndsWithAStop() {
        let running = RunningActivity(
            latestActivityEvent: Self.event(
                TrackedActivity.stopEventType,
                "Stop current activity"
            )
        )

        #expect(running == nil)
    }

    @Test func restoresNothingFromAnEmptyLog() {
        #expect(RunningActivity(latestActivityEvent: nil) == nil)
    }

    /// A momentary marker leaves nothing running, so it must never restore a
    /// banner even though it is a user event with a known label.
    @Test func restoresNothingFromAMomentaryMarker() {
        let running = RunningActivity(
            latestActivityEvent: Self.event(
                TrackedActivity.stressed.eventType,
                TrackedActivity.stressed.eventLabel
            )
        )

        #expect(running == nil)
    }

    @Test func restoresNothingFromAnUnrecognisedLabel() {
        let running = RunningActivity(
            latestActivityEvent: Self.event(
                TrackedActivity.startEventType,
                "Cycling started"
            )
        )

        #expect(running == nil)
    }

    // MARK: - Label lookup

    @Test func startLabelLookupIgnoresMomentaryMarkers() {
        #expect(TrackedActivity(startLabel: TrackedActivity.stressed.eventLabel) == nil)
    }

    @Test func startLabelLookupRoundTripsEveryActivity() {
        for activity in TrackedActivity.allCases where !activity.isMomentary {
            #expect(TrackedActivity(startLabel: activity.eventLabel) == activity)
        }
    }

    // MARK: - Wire format

    /// These strings are what earlier builds wrote and what the restore query
    /// matches on, so recorded activities stay comparable across versions.
    /// Changing one silently splits the log in two.
    @Test func eventVocabularyIsUnchanged() {
        #expect(TrackedActivity.markerEventType == "state_marker")
        #expect(TrackedActivity.startEventType == "activity_start")
        #expect(TrackedActivity.stopEventType == "activity_stop")
        #expect(TrackedActivity.activityEventTypes == ["activity_start", "activity_stop"])

        #expect(TrackedActivity.stressed.eventLabel == "I feel stressed")
        #expect(TrackedActivity.meditation.eventLabel == "Meditation started")
        #expect(TrackedActivity.walking.eventLabel == "Walk started")
        #expect(TrackedActivity.exercise.eventLabel == "Exercise started")
    }
}
