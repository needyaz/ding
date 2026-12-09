import SwiftUI
import DingCore

/// The recorded meetings on the left and the selected one's transcript on the right. All wording comes from
/// `MeetingsWindowContent`.
struct MeetingsView: View {
    static let transcribingLabel = "Transcribing"
    static let copyTranscriptLabel = "Copy transcript"

    let model: AppModel

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        @Bindable var meetings = model.meetings
        let content = meetings.content(recordingID: model.recorder.current.flatMap { $0.isFinal ? nil : $0.id },
                                       dateFormatter: { Self.dateFormatter.string(from: $0) })
        NavigationSplitView {
            if let empty = content.emptyListText {
                Text(empty).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(content.rows, selection: $meetings.selectedID) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(row.title).font(.headline).lineLimit(1)
                            if row.isRecording {
                                Text(Self.transcribingLabel).font(.caption.weight(.semibold)).foregroundStyle(.red)
                            }
                        }
                        Text("\(row.dateLine) · \(row.length)").font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(row.id)
                    .contextMenu {
                        Button(MeetingsWindowContent.deleteLabel, role: .destructive) {
                            model.requestDelete(meetingID: row.id)
                        }
                        .disabled(!model.canDelete(meetingID: row.id))
                    }
                }
            }
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if model.selectedTranscriptText != nil {
                        Button(Self.copyTranscriptLabel) { model.copyTranscript() }
                    }
                    if let notice = model.voiceMemory.lastNotice,
                       model.voiceMemory.lastNoticeMeetingID == meetings.selectedID {
                        Text(notice).font(.caption).foregroundStyle(.secondary)
                    }
                    if model.voices.statusMeetingID == nil || model.voices.statusMeetingID == meetings.selectedID,
                       let caption = VoiceStatusCaption.text(for: model.voices.status) {
                        Text(caption).font(.caption).foregroundStyle(.secondary)
                    }
                    let stored = meetings.records.first { $0.id == meetings.selectedID }?.lines ?? []
                    ForEach(Array(content.transcriptLines.enumerated()), id: \.offset) { index, line in
                        if line.speaker.isMe || index >= stored.count || meetings.selectedID == nil {
                            Self.row(line).textSelection(.enabled)
                        } else {
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text(line.clock)
                                SpeakerMenu(model: model, meetingID: meetings.selectedID ?? "",
                                            speakerID: stored[index].speakerID, lineIndex: index)
                                Text(": \(line.text)").textSelection(.enabled)
                            }
                        }
                    }
                    if let text = content.detailText {
                        Text(text).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
        }
        .frame(minWidth: 640, minHeight: 360)
        .confirmationDialog(MeetingsWindowContent.deleteConfirmationTitle,
                            isPresented: Binding(get: { model.deleteConfirmationMeetingID != nil },
                                                 set: { if !$0 { model.cancelDelete() } })) {
            Button(MeetingsWindowContent.deleteLabel, role: .destructive) { model.confirmDelete() }
            Button(MeetingsWindowContent.cancelLabel, role: .cancel) { model.cancelDelete() }
        }
        .sheet(isPresented: Binding(get: { model.checkSheetMeetingID != nil },
                                    set: { if !$0 { model.closeCheck() } })) {
            if let id = model.checkSheetMeetingID { CheckSheet(model: model, meetingID: id) }
        }
    }

    /// "0:12 Sam?: text", the "?" of a guessed name in the secondary colour.
    private static func row(_ line: TranscriptDisplayLine) -> Text {
        let name = line.speaker.isGuess ? String(line.speaker.text.dropLast()) : line.speaker.text
        let guess = line.speaker.isGuess ? Text("?").foregroundColor(.secondary) : Text("")
        return Text("\(line.clock) \(name)") + guess + Text(": \(line.text)")
    }
}
