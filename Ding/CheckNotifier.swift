import UserNotifications
import DingCore

/// The notification userInfo key that carries the meeting to check.
let checkMeetingID = "checkMeetingID"

protocol CheckNotifying: AnyObject {
    /// One local notification.
    func post(meetingID: String, title: String)
}

/// Decides, once per meeting, whether to ask the user to check who spoke.
@MainActor
final class CheckNotifier {
    private let notifier: CheckNotifying
    private let setting: () -> CheckWhoSpoke
    private var posted: Set<String> = []

    init(notifier: CheckNotifying, setting: @escaping () -> CheckWhoSpoke) {
        self.notifier = notifier
        self.setting = setting
    }

    /// Called once when a meeting's labels become final. Posts at most once per meeting.
    func meetingFinished(meetingID: String, meetingTitle: String, speakers: [MeetingSpeaker]) {
        guard !posted.contains(meetingID), CheckNotice.decide(setting: setting(), speakers: speakers) else { return }
        posted.insert(meetingID)
        notifier.post(meetingID: meetingID, title: CheckNotice.title(meetingTitle: meetingTitle))
    }

    /// The id from a notification the user opened, for the model to show the sheet.
    nonisolated static func meetingID(fromNotificationUserInfo info: [AnyHashable: Any]) -> String? {
        info[checkMeetingID] as? String
    }
}

/// Posts nothing: for the model built under tests.
final class InertCheckNotifier: CheckNotifying {
    func post(meetingID: String, title: String) {}
}
