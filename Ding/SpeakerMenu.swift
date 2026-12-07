import SwiftUI
import DingCore

/// A speaker's label in a transcript; clicking it (not "You") opens the menu to name, merge or split.
struct SpeakerMenu: View {
    let model: AppModel
    let meetingID: String
    let speakerID: String
    let lineIndex: Int
    @State private var typing = false
    @State private var typedName = ""

    init(model: AppModel, meetingID: String, speakerID: String, lineIndex: Int) {
        self.model = model
        self.meetingID = meetingID
        self.speakerID = speakerID
        self.lineIndex = lineIndex
    }

    static func hasMenu(for speaker: MeetingSpeaker) -> Bool { !speaker.isMe }

    private func speaker(in speakers: [MeetingSpeaker]) -> MeetingSpeaker {
        speakers.first { $0.id == speakerID }
            ?? .voice(id: speakerID, number: Int(speakerID) ?? 1, isMe: speakerID == "me")
    }

    private func label(for speaker: MeetingSpeaker) -> Text {
        let name = speaker.isGuess ? String(speaker.label.dropLast()) : speaker.label
        return speaker.isGuess ? Text(name) + Text("?").foregroundColor(.secondary) : Text(name)
    }

    var body: some View {
        let speakers = model.speakers(meetingID: meetingID)
        let speaker = speaker(in: speakers)
        if Self.hasMenu(for: speaker) {
            Menu {
                menuItems(speakers)
            } label: {
                label(for: speaker)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .alert("New name", isPresented: $typing) {
                TextField("Name", text: $typedName)
                Button("OK") { model.nameSpeaker(speakerID, as: typedName, meetingID: meetingID) }
                Button("Cancel", role: .cancel) {}
            }
        } else {
            label(for: speaker)
        }
    }

    @ViewBuilder
    private func menuItems(_ speakers: [MeetingSpeaker]) -> some View {
        let invitees = model.meetings.records.first { $0.id == meetingID }?.invitees ?? []
        let choices = SpeakerEdits.pickChoices(invitees: invitees, speakers: speakers, for: speakerID,
                                               known: model.meetings.knownNames())
        ForEach(choices, id: \.self) { name in
            Button(name) { model.nameSpeaker(speakerID, as: name, meetingID: meetingID) }
        }
        Button("New name…") {
            typedName = ""
            typing = true
        }
        Menu("Merge with…") {
            ForEach(speakers.filter { $0.id != speakerID && !$0.isMe }) { other in
                Button(other.label) { model.mergeSpeaker(speakerID, into: other.id, meetingID: meetingID) }
            }
        }
        Button("Split from this line on") { model.splitSpeaker(speakerID, atLine: lineIndex, meetingID: meetingID) }
    }
}
