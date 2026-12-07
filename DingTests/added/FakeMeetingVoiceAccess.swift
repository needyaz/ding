import Foundation
import DingCore
@testable import Ding

/// Holds meetings' voices as plain values and records the labels set.
@MainActor
final class FakeMeetingVoiceAccess: MeetingVoiceAccess {
    var meetings: [String: [MeetingVoiceSummary]] = [:]
    private(set) var labelsSet: [(meetingID: String, voiceID: String, name: String)] = []

    nonisolated init() {}

    func voices(inMeeting id: String) -> [MeetingVoiceSummary] { meetings[id] ?? [] }

    func setLabel(meetingID: String, voiceID: String, name: String) {
        labelsSet.append((meetingID, voiceID, name))
    }

    func meetingEnd(_ id: String) -> Date? { meetings[id]?.first?.meetingEnd }
}
