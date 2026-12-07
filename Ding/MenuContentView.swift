import SwiftUI
import DingCore

/// Shared layout constants for the dropdown.
private enum Metrics {
    static let width: CGFloat = 340
    static let maxListHeight: CGFloat = 460
    /// Rough heights of one event row and one day header, used to decide whether the list needs to scroll.
    static let rowHeight: CGFloat = 40
    static let headerHeight: CGFloat = 28
    static let listPadding: CGFloat = 12
    static let horizontalPadding: CGFloat = 14
}

struct MenuContentView: View {
    let model: AppModel
    @AppStorage(Pref.use24Hour) private var use24Hour = Pref.Default.use24Hour

    var body: some View {
        VStack(spacing: 0) {
            content
            Divider()
            footer
        }
        .frame(width: Metrics.width)
    }

    @ViewBuilder
    private var content: some View {
        switch model.access {
        case .notDetermined:
            message("Ding needs access to your calendar to show your meetings.", button: "Allow Calendar Access") {
                model.requestCalendarAccess()
            }
        case .denied:
            message("Calendar access is turned off for Ding.", button: "Open Privacy Settings") {
                NSWorkspace.shared.open(AppInfo.calendarPrivacySettingsURL)
            }
        case .granted:
            if let next = model.nextEvent {
                NextMeetingCard(event: next, now: model.now, use24Hour: use24Hour) { model.join(next) }
                Divider()
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                RecordingControl(
                    content: RecordingControlContent.make(
                        availability: model.recorder.availability, target: model.recordingTarget,
                        phase: model.recorder.phase, warnings: model.recorder.warnings, now: context.date),
                    record: { model.startRecording() },
                    stop: { model.stopRecording() })
            }
            MeetingsButton()
            Divider()
            if model.groups.isEmpty { emptyState } else { eventList }
        }
    }

    private var emptyState: some View {
        Text("No upcoming meetings")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
    }

    /// Whether `groups` are too tall for the dropdown and should scroll. An estimate: it only picks between a
    /// plain list and a scrolling one, so being a little off just makes the window slightly shorter or taller.
    static func needsScrolling(_ groups: [DayGroup]) -> Bool {
        let rows = groups.reduce(0) { $0 + $1.events.count }
        let height = CGFloat(rows) * Metrics.rowHeight + CGFloat(groups.count) * Metrics.headerHeight + Metrics.listPadding
        return height > Metrics.maxListHeight
    }

    /// A short list is a plain stack at its natural height. A long one scrolls inside a fixed height: a
    /// scroll view reports no height of its own in the self-sizing menu bar window, so without an explicit
    /// one the list collapses to nothing. The size is right from the first layout, with no measuring.
    @ViewBuilder
    private var eventList: some View {
        let list = VStack(alignment: .leading, spacing: 0) {
            ForEach(model.groups) { group in
                DayHeader(title: EventDisplay.dayTitle(group.day, now: model.now))
                ForEach(group.events) { event in
                    EventRow(event: event, now: model.now, use24Hour: use24Hour, position: group.position(of: event)) { model.join(event) }
                }
            }
        }
        .padding(.vertical, Metrics.listPadding / 2)

        if Self.needsScrolling(model.groups) {
            ScrollView { list }.frame(height: Metrics.maxListHeight)
        } else {
            list
        }
    }

    private func message(_ text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            Text(text).multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button(button, action: action)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button("Preferences…") { model.openSettings() }
            Button("Send Feedback") {
                model.isMenuPresented = false
                AboutLink.reportProblem.open()
            }
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
        }
        .buttonStyle(.plain)
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, Metrics.horizontalPadding)
        .padding(.vertical, 10)
    }
}

/// The next meeting, with a Join button, above the list. Joining is the point of the app, so it
/// shouldn't take a hunt through the list (or a hotkey).
private struct NextMeetingCard: View {
    let event: DingEvent
    let now: Date
    let use24Hour: Bool
    let join: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(EventDisplay.nextMeetingHeadline(start: event.start, now: now))
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                Text(event.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(EventDisplay.timeText(for: event, use24Hour: use24Hour))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let link = event.link {
                Button(action: join) {
                    Label("Join", systemImage: "video.fill")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .help("Join \(link.service.displayName)")
                .accessibilityLabel("Join \(event.title) on \(link.service.displayName)")
            }
        }
        .padding(.horizontal, Metrics.horizontalPadding)
        .padding(.vertical, 12)
    }
}

private struct DayHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .textCase(.uppercase)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Metrics.horizontalPadding)
            .padding(.top, 10)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct EventRow: View {
    let event: DingEvent
    let now: Date
    let use24Hour: Bool
    /// Where this meeting sits in a run of overlapping meetings; they share a bracket along the left edge.
    var position: OverlapPosition = .none
    let join: () -> Void
    @State private var isHovering = false

    private var isInProgress: Bool { !event.isAllDay && event.start <= now && event.end > now }

    var body: some View {
        HStack(spacing: 10) {
            // Filled for a meeting the user is going to, a ring for one they haven't confirmed.
            Group {
                if event.isUnconfirmed {
                    Circle().strokeBorder(event.calendarColor.color, lineWidth: 1.5)
                } else {
                    Circle().fill(event.calendarColor.color)
                }
            }
            .frame(width: 9, height: 9)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .font(event.isAllDay ? .callout.italic() : .callout)
                    .lineLimit(1)
                Text(EventDisplay.timeText(for: event, use24Hour: use24Hour))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let link = event.link {
                Label(link.service.displayName, systemImage: "video.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(isHovering ? Color.accentColor : .secondary)
                    .help("Join \(link.service.displayName)")
            }
        }
        .opacity(event.isUnconfirmed ? 0.6 : 1)
        .padding(.horizontal, Metrics.horizontalPadding)
        .padding(.vertical, 5)
        // After the padding, so the bracket sits in the margin to the left of the dots and runs unbroken between rows.
        .overlay(alignment: .leading) { OverlapBracket(position: position) }
        .background { background }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture { if event.hasLink { join() } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(event.hasLink ? .isButton : [])
        .accessibilityHint([event.link.map { "Joins with \($0.service.displayName)" }, position.overlapsAnother ? "Overlaps another meeting" : nil]
            .compactMap { $0 }.joined(separator: ". "))
        .accessibilityAction { if event.hasLink { join() } }
    }

    @ViewBuilder
    private var background: some View {
        if event.isAllDay {
            Color.secondary.opacity(0.08)
        } else if isInProgress {
            Color.accentColor.opacity(0.10)
        }
        if isHovering && event.hasLink { Color.accentColor.opacity(0.18) }
    }
}

/// One bracket along the left edge of a run of overlapping meetings, rounded at its first and last row.
struct OverlapBracket: View {
    let position: OverlapPosition

    var body: some View {
        if position != .none {
            UnevenRoundedRectangle(
                topLeadingRadius: position == .first ? 2 : 0, bottomLeadingRadius: position == .last ? 2 : 0,
                bottomTrailingRadius: position == .last ? 2 : 0, topTrailingRadius: position == .first ? 2 : 0
            )
            .fill(Color.secondary.opacity(0.55))
            .frame(width: 3)
            .padding(.leading, 4)
            .padding(.top, position == .first ? 3 : 0)
            .padding(.bottom, position == .last ? 3 : 0)
            .accessibilityHidden(true)
        }
    }
}
