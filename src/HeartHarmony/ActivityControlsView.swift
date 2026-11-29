//
//  ActivityControlsView.swift
//  HeartHarmony
//
//  Created by Sima Valizadeh on 2026-07-26.
//

import SwiftUI

/// A manual event the user can log from the home screen.
///
/// Two different shapes share one grid: `stressed` is a momentary marker that
/// only stamps the timeline, while the remaining cases are activities that
/// keep running until the user stops them.
///
/// `eventType` and `eventLabel` deliberately repeat the exact strings written
/// by earlier builds, so events recorded before this screen was redesigned
/// stay directly comparable with new ones during analysis.
enum TrackedActivity: String, CaseIterable, Identifiable {
    case stressed
    case meditation
    case walking
    case exercise

    var id: String { rawValue }

    var emoji: String {
        switch self {
        case .stressed: "😟"
        case .meditation: "🧘"
        case .walking: "🚶"
        case .exercise: "🏃"
        }
    }

    var title: String {
        switch self {
        case .stressed: "Stressed"
        case .meditation: "Meditation"
        case .walking: "Walking"
        case .exercise: "Exercise"
        }
    }

    /// A vivid bubblegum pink. Preferred over the system pink, which turns
    /// alarm-red once it fills a button or a banner.
    private static let brightPink = Color(red: 1.0, green: 0.30, blue: 0.65)

    /// The one colour this activity is drawn in — its tile while running, and
    /// its banner's Stop button.
    var tint: Color {
        switch self {
        case .stressed: .orange
        case .meditation: .indigo
        case .walking: .teal
        case .exercise: Self.brightPink
        }
    }

    /// The fill behind this activity's running banner.
    var bannerFill: Color {
        switch self {
        // Carries more of the hue than the other banners, so the pink reads as
        // bright rather than washed out.
        case .exercise: tint.opacity(0.22)
        default: tint.opacity(0.12)
        }
    }

    /// Whether tapping the tile records a single point in time rather than
    /// starting something that later needs stopping.
    var isMomentary: Bool { self == .stressed }

    /// The `event_type` strings written to `user_events`. Named constants
    /// rather than literals inline because restoring a running activity has to
    /// recognise them coming back out of the log.
    static let markerEventType = "state_marker"
    static let startEventType = "activity_start"
    static let stopEventType = "activity_stop"

    /// The two event types that bound an activity. Whichever of them was
    /// logged most recently says whether an activity is running.
    static let activityEventTypes = [startEventType, stopEventType]

    var eventType: String {
        isMomentary ? Self.markerEventType : Self.startEventType
    }

    var eventLabel: String {
        switch self {
        case .stressed: "I feel stressed"
        case .meditation: "Meditation started"
        case .walking: "Walk started"
        case .exercise: "Exercise started"
        }
    }

    /// The activity whose start writes `label`, or nil if no activity's does.
    ///
    /// A logged start identifies its activity by label alone — the rows predate
    /// this enum and store no raw value — so this reverse lookup is what lets a
    /// running activity be recovered from the log. Momentary markers are
    /// excluded: they never leave anything running.
    init?(startLabel label: String) {
        guard let match = Self.allCases.first(where: {
            !$0.isMomentary && $0.eventLabel == label
        }) else {
            return nil
        }

        self = match
    }
}

/// An activity in progress: which one, and when it began.
///
/// Lives outside `ActivityControlsView` because it must be reconstructible
/// from the event log. View state alone is not enough: iOS terminates the app
/// in the background and CoreBluetooth relaunches it when the strap sends data
/// (see `HeartRateBluetoothManager`), and the fresh process would otherwise
/// have no idea an activity was still running — leaving it with no Stop button
/// and the log with a start that never gets closed.
struct RunningActivity: Equatable {
    let activity: TrackedActivity
    let startedAt: Date

    init(activity: TrackedActivity, startedAt: Date) {
        self.activity = activity
        self.startedAt = startedAt
    }

    /// Reconstructs the activity left running by `event` — the log's most
    /// recent `activity_start` or `activity_stop`.
    ///
    /// Fails, meaning nothing is running, when that event is a stop, when the
    /// log holds no activity events at all, or when the start names an activity
    /// this build no longer offers.
    ///
    /// Note this trusts the *latest* activity event rather than pairing starts
    /// with stops: starting an activity while another runs logs the stop first
    /// (see `ActivityControlsView.tap`), so a start being last is exactly the
    /// condition for one being open — and it stays correct even for a log left
    /// with two consecutive starts by a build that could not restore them.
    init?(latestActivityEvent event: UserEvent?) {
        guard let event,
              event.eventType == TrackedActivity.startEventType,
              let activity = TrackedActivity(startLabel: event.label) else {
            return nil
        }

        self.init(activity: activity, startedAt: event.timestamp)
    }
}

/// The 2×2 grid of manual event tiles plus the banner that appears while an
/// activity is running.
///
/// The view owns only the *display* state of the running activity; every tap
/// is forwarded through `onEvent` so persistence stays with the caller.
struct ActivityControlsView: View {
    /// Supplies the log's most recent activity start or stop, which is what a
    /// running activity is restored from. See `restoreRunningActivity`.
    let latestActivityEvent: () -> UserEvent?

    /// Records one event on the current session's timeline.
    let onEvent: (_ eventType: String, _ label: String) -> Void

    /// The activity currently running, if any, and when it began.
    ///
    /// Seeded from the event log on appearance, so this is a cache of what the
    /// log already says rather than the only record of it.
    @State private var running: RunningActivity?

    /// A momentary marker that was just tapped, highlighted briefly so the
    /// tap is visibly acknowledged.
    @State private var flashedMarker: TrackedActivity?

    /// Written when an activity ends. Unchanged from earlier builds.
    private static let stopEventLabel = "Stop current activity"

    /// How long a momentary marker's tile stays highlighted after a tap.
    private static let markerFlashDuration = Duration.seconds(1.2)

    private static let tileSpacing: CGFloat = 12
    private static let cornerRadius: CGFloat = 14

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: tileSpacing),
        count: 2
    )

    var body: some View {
        VStack(spacing: Self.tileSpacing) {
            HStack {
                Text("Manual Events")
                    .font(.headline)

                Spacer(minLength: 0)
            }

            LazyVGrid(columns: columns, spacing: Self.tileSpacing) {
                ForEach(TrackedActivity.allCases) { activity in
                    tile(for: activity)
                }
            }

            bannerSlot
        }
        .animation(.snappy, value: running)
        .animation(.snappy, value: flashedMarker)
        .onAppear(perform: restoreRunningActivity)
    }

    /// Brings back the banner for an activity that is still running according
    /// to the log — the case that matters being a fresh process, after iOS
    /// terminated the app in the background while an activity was in progress.
    /// Without this the activity would be invisible *and* unstoppable, since
    /// the banner holds the only Stop button.
    ///
    /// Safe on every appearance, not just the first: once an activity has been
    /// stopped the log ends with the stop, so there is nothing to restore.
    /// An activity already on screen is left alone rather than re-seeded, which
    /// would restart its elapsed time from the log's timestamp.
    private func restoreRunningActivity() {
        guard running == nil else { return }

        running = RunningActivity(latestActivityEvent: latestActivityEvent())
    }

    private func tile(for activity: TrackedActivity) -> some View {
        let isRunning = running?.activity == activity
        let isHighlighted = isRunning || flashedMarker == activity

        return Button {
            tap(activity)
        } label: {
            HStack(spacing: 10) {
                Text(activity.emoji)
                    .font(.title3)

                Text(activity.title)
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 0)

                if isRunning {
                    Image(systemName: "record.circle")
                        .font(.footnote)
                        .symbolEffect(.pulse)
                } else if flashedMarker == activity {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.footnote)
                }
            }
            .foregroundStyle(isHighlighted ? activity.tint : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Self.cornerRadius)
                    .fill(isHighlighted ? activity.tint.opacity(0.14) : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Self.cornerRadius)
                    .strokeBorder(
                        isHighlighted ? activity.tint : Color.secondary.opacity(0.35),
                        lineWidth: isRunning ? 2 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(activity.title)
        .accessibilityValue(isRunning ? "Running" : "")
        .accessibilityHint(
            activity.isMomentary
                ? "Marks how you feel right now"
                : "Starts logging this activity"
        )
    }

    /// The banner's slot, which occupies its full height whether or not an
    /// activity is running.
    ///
    /// Laying the banner out conditionally made the saved-sessions card and
    /// the metrics below it jump every time an activity started or stopped.
    /// A hidden stand-in copy fixes the slot's height instead, so only the
    /// banner itself fades in and out — the same approach `ContentView` uses
    /// to keep its RR-interval rows from resizing.
    private var bannerSlot: some View {
        ZStack {
            // Hidden, so which activity it borrows its styling from is
            // irrelevant; only its height matters.
            banner(
                for: .meditation,
                detail: Text(verbatim: "00:00 elapsed · started 00:00")
            )
            .hidden()

            if let running {
                banner(
                    for: running.activity,
                    // Redraws once a second so the elapsed time stays live
                    // without a timer the rest of the view has to carry.
                    detail: TimelineView(
                        .periodic(from: running.startedAt, by: 1)
                    ) { context in
                        Text(elapsedDescription(for: running, now: context.date))
                    }
                )
                .transition(.opacity)
            }
        }
    }

    private func banner(
        for activity: TrackedActivity,
        detail: some View
    ) -> some View {
        HStack(spacing: 12) {
            Text(activity.emoji)
                .font(.title2)

            VStack(alignment: .leading, spacing: 2) {
                Text(activity.title)
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))

                detail
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            Button("Stop") {
                stop()
            }
            .buttonStyle(.borderedProminent)
            .tint(activity.tint)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            activity.bannerFill,
            in: RoundedRectangle(cornerRadius: Self.cornerRadius)
        )
    }

    private func elapsedDescription(
        for running: RunningActivity,
        now: Date
    ) -> String {
        let elapsed = Self.elapsedText(from: running.startedAt, to: now)
        let started = running.startedAt.formatted(date: .omitted, time: .shortened)

        return "\(elapsed) elapsed · started \(started)"
    }

    /// Formats an interval as `MM:SS`, growing to `H:MM:SS` past an hour.
    private static func elapsedText(from start: Date, to now: Date) -> String {
        let total = max(0, Int(now.timeIntervalSince(start)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60

        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%02d:%02d", minutes, seconds)
    }

    private func tap(_ activity: TrackedActivity) {
        guard !activity.isMomentary else {
            onEvent(activity.eventType, activity.eventLabel)
            flash(activity)
            return
        }

        // The banner's Stop button is the only way to end an activity, so
        // re-tapping the running tile must not restart its timer.
        guard running?.activity != activity else { return }

        // Starting a second activity ends the first, keeping the timeline free
        // of overlapping activity spans.
        if running != nil {
            onEvent(TrackedActivity.stopEventType, Self.stopEventLabel)
        }

        onEvent(activity.eventType, activity.eventLabel)
        running = RunningActivity(activity: activity, startedAt: Date())
    }

    private func stop() {
        onEvent(TrackedActivity.stopEventType, Self.stopEventLabel)
        running = nil
    }

    /// Highlights a momentary marker's tile just long enough to confirm the
    /// tap landed, since logging one changes nothing else on screen.
    private func flash(_ activity: TrackedActivity) {
        flashedMarker = activity

        Task { @MainActor in
            try? await Task.sleep(for: Self.markerFlashDuration)

            guard flashedMarker == activity else { return }
            flashedMarker = nil
        }
    }
}

#Preview {
    ActivityControlsView(latestActivityEvent: { nil }) { eventType, label in
        print("\(eventType): \(label)")
    }
    .padding()
}

#Preview("Restored from the log") {
    ActivityControlsView(
        latestActivityEvent: {
            UserEvent(
                id: 1,
                timestamp: Date().addingTimeInterval(-8 * 60),
                eventType: TrackedActivity.startEventType,
                label: TrackedActivity.walking.eventLabel
            )
        },
        onEvent: { eventType, label in
            print("\(eventType): \(label)")
        }
    )
    .padding()
}
