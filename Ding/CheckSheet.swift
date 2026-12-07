import SwiftUI
import DingCore

/// "Check who spoke": the voices still marked "Name?" or "Speaker n", each with a sample line.
struct CheckSheet: View {
    let model: AppModel
    let meetingID: String

    init(model: AppModel, meetingID: String) {
        self.model = model
        self.meetingID = meetingID
    }

    private var lines: [TranscriptLine] { model.meetings.records.first { $0.id == meetingID }?.lines ?? [] }

    var body: some View {
        let rows = CheckNotice.rows(speakers: model.speakers(meetingID: meetingID), lines: lines)
        VStack(alignment: .leading, spacing: 12) {
            Text("Check who spoke").font(.headline)
            if rows.isEmpty {
                Text("Every voice has a name.").foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if row.canConfirm {
                        Button {
                            model.confirmSpeaker(row.id, meetingID: meetingID)
                        } label: {
                            Image(systemName: "checkmark")
                        }
                        .help("Confirm \(row.label.dropLast())")
                    }
                    SpeakerMenu(model: model, meetingID: meetingID, speakerID: row.id,
                                lineIndex: lines.firstIndex { $0.speakerID == row.id } ?? 0)
                    Text(row.sample).foregroundStyle(.secondary).lineLimit(3)
                    Spacer(minLength: 0)
                }
            }
            HStack {
                Spacer()
                Button("Close") { model.closeCheck() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(minWidth: 420)
    }
}
