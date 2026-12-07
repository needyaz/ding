import SwiftUI
import DingCore

/// The recorded meetings on the left and the selected one's transcript on the right. All wording comes from
/// `MeetingsWindowContent`.
struct MeetingsView: View {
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
                                Text("Recording").font(.caption.weight(.semibold)).foregroundStyle(.red)
                            }
                        }
                        Text("\(row.dateLine) · \(row.length)").font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(row.id)
                }
            }
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if model.voices.statusMeetingID == nil || model.voices.statusMeetingID == meetings.selectedID,
                       let caption = VoiceStatusCaption.text(for: model.voices.status) {
                        Text(caption).font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(Array(content.transcriptRows.enumerated()), id: \.offset) { _, row in
                        Text(row).textSelection(.enabled)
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
    }
}
