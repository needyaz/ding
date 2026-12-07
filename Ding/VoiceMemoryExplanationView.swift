import SwiftUI
import DingCore

/// Shown before a remember switch turns on.
struct VoiceMemoryExplanationView: View {
    let onTurnOn: () -> Void
    let onCancel: () -> Void

    init(onTurnOn: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.onTurnOn = onTurnOn
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(VoiceMemoryText.explanation)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel).keyboardShortcut(.cancelAction)
                Button("Turn on", action: onTurnOn).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}
