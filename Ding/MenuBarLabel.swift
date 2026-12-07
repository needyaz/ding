import SwiftUI

/// The menu bar item: the bell glyph, plus the next meeting's title and countdown when enabled.
struct MenuBarLabel: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 4) {
            Image(nsImage: MenuBarGlyph.image())
            if let text = model.menuBarText {
                Text(text)
            }
        }
        .onAppear {
            // The label is alive from launch, so it can open the Meetings window for a clicked notification.
            model.presentMeetings = {
                openWindow(id: "meetings")
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }
}
