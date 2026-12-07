import SwiftUI
import DingCore

/// The record or stop button with its caption. All wording comes from `RecordingControlContent`.
struct RecordingControl: View {
    let content: RecordingControlContent
    let record: () -> Void
    let stop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title = content.buttonTitle {
                Button(title) { content.action == .stop ? stop() : record() }
            }
            if let caption = content.caption {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
