import SwiftUI

/// The menu's "Meetings…" button: opens the Meetings window and brings Ding to the front.
struct MeetingsButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Meetings…") {
            openWindow(id: "meetings")
            NSApp.activate(ignoringOtherApps: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }
}
