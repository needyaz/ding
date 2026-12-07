@testable import Ding

final class FakeCheckNotifier: CheckNotifying {
    private(set) var posted: [(meetingID: String, title: String)] = []

    init() {}

    func post(meetingID: String, title: String) {
        posted.append((meetingID: meetingID, title: title))
    }
}
