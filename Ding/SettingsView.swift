import SwiftUI
import AppKit
import KeyboardShortcuts
import DingCore

enum SettingsTab: String, CaseIterable {
    case general, calendars, meetings, notifications, shortcuts, aiAccess, voices, notes

    /// The tab item's label.
    var title: String {
        switch self {
        case .general: "General"
        case .calendars: "Calendars"
        case .meetings: "Meetings"
        case .notifications: "Notifications"
        case .shortcuts: "Shortcuts"
        case .aiAccess: "AI Access"
        case .voices: "Voices"
        case .notes: "Notes"
        }
    }
}

struct SettingsView: View {
    let model: AppModel
    /// The helper path shown on the AI Access tab; nil looks it up in this app's bundle.
    var helperPath: String?? = nil
    var contentHeight: CGFloat = 440
    @State private var selection: SettingsTab

    init(model: AppModel, initialTab: SettingsTab = .general, helperPath: String?? = nil, contentHeight: CGFloat = 440) {
        self.model = model
        self.helperPath = helperPath
        self.contentHeight = contentHeight
        _selection = State(initialValue: initialTab)
    }

    /// The width the content and tab bar are laid out in; wide enough for `tabBarWidth`.
    static let contentWidth: CGFloat = 760

    /// The width the tab bar needs to show every title in full: the widest case (selected, so bold),
    /// plus each tab's icon allowance and padding.
    @MainActor static var tabBarWidth: CGFloat {
        let font = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
        let icon: CGFloat = 20
        let padding: CGFloat = 24
        return SettingsTab.allCases.reduce(0) { sum, tab in
            let text = (tab.title as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
            return sum + max(text, icon) + padding
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            tabs
            Divider()
            AboutSection()
        }
        .frame(width: Self.contentWidth, height: contentHeight)
        .scenePadding()
    }

    private var tabs: some View {
        TabView(selection: $selection) {
            GeneralTab()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            CalendarsTab(model: model)
                .tabItem { Label("Calendars", systemImage: "calendar") }
                .tag(SettingsTab.calendars)
            MeetingsTab()
                .tabItem { Label("Meetings", systemImage: "video") }
                .tag(SettingsTab.meetings)
            AlertsTab(model: model)
                .tabItem { Label("Notifications", systemImage: "bell") }
                .tag(SettingsTab.notifications)
            ShortcutsTab()
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }
                .tag(SettingsTab.shortcuts)
            assistantsTab
                .tabItem { Label(SettingsTab.aiAccess.title, systemImage: "sparkles") }
                .tag(SettingsTab.aiAccess)
            VoicesSettingsView(service: model.voiceMemory)
                .tabItem { Label("Voices", systemImage: "waveform") }
                .tag(SettingsTab.voices)
            NotesTab(voiceMemory: model.voiceMemory, callWindow: model.callWindow)
                .tabItem { Label("Notes", systemImage: "note.text") }
                .tag(SettingsTab.notes)
        }
    }

    @ViewBuilder
    private var assistantsTab: some View {
        if let helperPath {
            AssistantsTab(helperPath: helperPath)
        } else {
            AssistantsTab()
        }
    }
}

// MARK: - About

struct AboutSection: View {
    var credit: String = VoiceCredit.text

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                Text(AppInfo.versionLine).foregroundStyle(.secondary)
                Spacer()
                ForEach(AboutLink.allCases, id: \.self) { link in
                    Button(link.title) { link.open() }
                        .buttonStyle(.link)
                }
            }
            Text(credit)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .padding(.top, 10)
    }
}

// MARK: - General

struct GeneralTab: View {
    @AppStorage(Pref.showCountdown) private var showCountdown = Pref.Default.showCountdown
    @AppStorage(Pref.showTitle) private var showTitle = Pref.Default.showTitle
    @AppStorage(Pref.countdownOnlyToday) private var countdownOnlyToday = Pref.Default.countdownOnlyToday
    @AppStorage(Pref.rangeDays) private var rangeDays = Pref.Default.rangeDays
    @AppStorage(Pref.showEventsWithoutLink) private var showWithoutLink = Pref.Default.showEventsWithoutLink
    @AppStorage(Pref.showMaybe) private var showMaybe = Pref.Default.showMaybe
    @AppStorage(Pref.use24Hour) private var use24Hour = Pref.Default.use24Hour
    @State private var launchAtLogin = LaunchAtLogin.isEnabled

    var body: some View {
        Form {
            Section("Menu bar") {
                Toggle("Show countdown", isOn: $showCountdown)
                Toggle("Show meeting title", isOn: $showTitle)
                Toggle("Only show the countdown for today's meetings", isOn: $countdownOnlyToday)
            }
            Section("Dropdown") {
                Picker("Upcoming range", selection: $rangeDays) {
                    ForEach(Pref.rangeDayOptions, id: \.self) { Text($0 == 1 ? "1 day" : "\($0) days").tag($0) }
                }
                Toggle("Show events without a meeting link", isOn: $showWithoutLink)
                Toggle("Show meetings marked “maybe” or not yet answered", isOn: $showMaybe)
            }
            Section("General") {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        // Skip the echo when a failed change is reverted below.
                        guard enabled != LaunchAtLogin.isEnabled else { return }
                        LaunchAtLogin.set(enabled)
                        launchAtLogin = LaunchAtLogin.isEnabled
                    }
                Picker("Clock", selection: $use24Hour) {
                    Text("12-hour").tag(false)
                    Text("24-hour").tag(true)
                }
                .pickerStyle(.segmented)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Calendars

struct CalendarsTab: View {
    let model: AppModel

    var body: some View {
        // Reading prefsVersion refreshes the toggles after a change.
        let _ = model.prefsVersion
        Form {
            if model.accounts.isEmpty {
                Text(model.access == .granted ? "No calendars found." : "Grant calendar access to choose calendars.")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.accounts) { account in
                Section(account.title) {
                    ForEach(account.calendars) { calendar in
                        Toggle(isOn: binding(for: calendar)) {
                            HStack(spacing: 8) {
                                Circle().fill(calendar.color.color).frame(width: 9, height: 9)
                                Text(calendar.title)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func binding(for calendar: CalendarInfo) -> Binding<Bool> {
        Binding(
            get: { !Pref.disabledCalendars.contains(calendar.id) },
            set: { enabled in
                var disabled = Pref.disabledCalendars
                if enabled { disabled.remove(calendar.id) } else { disabled.insert(calendar.id) }
                Pref.disabledCalendars = disabled
            }
        )
    }
}

// MARK: - Meetings

struct MeetingsTab: View {
    private let browsers = LinkOpener.installedBrowsers()

    var body: some View {
        Form {
            Section {
                ForEach(MeetingService.allCases) { service in
                    ServiceOpenPicker(service: service, browsers: browsers)
                }
            } header: {
                Text("Open links with")
            } footer: {
                Text("If a desktop app isn't installed, Ding falls back to your default browser.")
            }
        }
        .formStyle(.grouped)
    }
}

struct ServiceOpenPicker: View {
    let service: MeetingService
    let browsers: [LinkOpener.Browser]
    @AppStorage private var value: String

    init(service: MeetingService, browsers: [LinkOpener.Browser]) {
        self.service = service
        self.browsers = browsers
        _value = AppStorage(wrappedValue: OpenTarget.defaultBrowserValue, Pref.openKey(service))
    }

    var body: some View {
        Picker(service.displayName, selection: $value) {
            if service.supportsNativeApp { Text("Desktop app").tag(OpenTarget.nativeValue) }
            Text("Default browser").tag(OpenTarget.defaultBrowserValue)
            Divider()
            ForEach(browsers) { Text($0.name).tag($0.bundleID) }
        }
    }
}

// MARK: - Notes

struct NotesTab: View {
    /// The labels the tab renders from.
    static let rows = ["Tell voices apart", "Check who spoke"]
    static let autoTranscribeLabel = "Transcribe meetings automatically"
    static let callNamesLabel = "Names from the call window"

    /// The remember switches are shown when there is a service to ask.
    var voiceMemory: VoiceMemoryService?
    /// The download build's reader of the call window; the setting is drawn only when there is one.
    var callWindow: CallWindowReading?
    @AppStorage(Pref.autoTranscribe) private var autoTranscribe = Pref.Default.autoTranscribe.rawValue
    @AppStorage(Pref.tellVoicesApart) private var tellVoicesApart = Pref.Default.tellVoicesApart
    @AppStorage(Pref.checkWhoSpoke) private var checkWhoSpoke = Pref.Default.checkWhoSpoke.rawValue

    init(voiceMemory: VoiceMemoryService? = nil, callWindow: CallWindowReading? = nil) {
        self.voiceMemory = voiceMemory
        self.callWindow = callWindow
    }

    var showsCallNames: Bool { callWindow != nil }

    var body: some View {
        Form {
            Picker(Self.autoTranscribeLabel, selection: $autoTranscribe) {
                ForEach(AutoTranscribe.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            Toggle(Self.rows[0], isOn: $tellVoicesApart)
            Picker(Self.rows[1], selection: $checkWhoSpoke) {
                ForEach(CheckWhoSpoke.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            if let voiceMemory {
                Toggle("Remember voices of named people", isOn: binding(.named, voiceMemory))
                Toggle("Remember unknown voices", isOn: binding(.unknown, voiceMemory))
            }
            if let callWindow {
                LabeledContent(Self.callNamesLabel) {
                    if callWindow.isTrusted {
                        Text("Allowed").foregroundStyle(.secondary)
                    } else {
                        Button("Allow Accessibility…") {
                            callWindow.requestAccess()
                        }
                    }
                }
                Text("Ding reads the Zoom or Teams window during a meeting to put the speakers' names on their voices.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: Binding(get: { voiceMemory?.pendingSwitch != nil },
                                    set: { if !$0 { voiceMemory?.cancelExplanation() } })) {
            VoiceMemoryExplanationView(onTurnOn: { voiceMemory?.confirmExplanation() },
                                       onCancel: { voiceMemory?.cancelExplanation() })
        }
    }

    private func binding(_ kind: VoiceKinds, _ service: VoiceMemoryService) -> Binding<Bool> {
        Binding(get: { kind == .named ? service.remembersNamed : service.remembersUnknown },
                set: { service.setRemember(kind, to: $0) })
    }
}

// MARK: - Alerts

struct AlertsTab: View {
    /// One section of the tab: its title (nil for an unsectioned row) and the
    /// labels of its rows, in display order.
    struct LayoutSection: Equatable {
        let title: String?
        let rows: [String]
    }

    /// The ordered layout the view renders from, readable by tests.
    static var sections: [LayoutSection] {
        [
            LayoutSection(title: nil, rows: [linklessLabel]),
            LayoutSection(title: "Notification", rows: [
                "Notify me", "Play a sound", "Show a Join button", unconfirmedLabel,
            ]),
            LayoutSection(title: "Screen reminder", rows: [
                "Style", "Show it", unconfirmedLabel, "Preview",
            ]),
        ]
    }

    private static let linklessLabel = "Remind me about events without a meeting link"
    private static let unconfirmedLabel = "Also for meetings marked “maybe” or not yet answered"

    let model: AppModel
    @AppStorage(Pref.notifyLeadMinutes) private var lead = Pref.Default.notifyLeadMinutes
    @AppStorage(Pref.notifySound) private var sound = Pref.Default.notifySound
    @AppStorage(Pref.notifyJoinAction) private var joinAction = Pref.Default.notifyJoinAction
    @AppStorage(Pref.alertMode) private var mode = Pref.Default.alertMode
    @AppStorage(Pref.alertLeadMinutes) private var alertLead = Pref.Default.alertLeadMinutes
    @AppStorage(Pref.alertIncludeAll) private var includeAll = Pref.Default.alertIncludeAll
    @AppStorage(Pref.notifyUnconfirmed) private var notifyUnconfirmed = Pref.Default.notifyUnconfirmed
    @AppStorage(Pref.alertUnconfirmed) private var alertUnconfirmed = Pref.Default.alertUnconfirmed

    var body: some View {
        Form {
            ForEach(Array(Self.sections.enumerated()), id: \.offset) { _, section in
                if section.title == "Screen reminder" {
                    Section {
                        rows(section)
                    } header: {
                        Text("Screen reminder")
                    } footer: {
                        Text("A bigger reminder on top of the notification, with its own timing. Full screen counts down to the start and shows Join, Snooze and Dismiss. Press Esc to dismiss.")
                    }
                } else if let title = section.title {
                    Section(title) { rows(section) }
                } else {
                    Section { rows(section) }
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func rows(_ section: LayoutSection) -> some View {
        ForEach(section.rows, id: \.self) { label in
            row(label, screen: section.title == "Screen reminder")
        }
    }

    @ViewBuilder
    private func row(_ label: String, screen: Bool) -> some View {
        switch label {
        case Self.linklessLabel:
            Toggle(label, isOn: $includeAll)
        case "Notify me":
            Picker(label, selection: $lead) {
                Text("Off").tag(0)
                ForEach(Pref.leadMinuteOptions, id: \.self) { Text("\($0) min before").tag($0) }
            }
        case "Play a sound":
            Toggle(label, isOn: $sound)
        case "Show a Join button":
            Toggle(label, isOn: $joinAction)
        case Self.unconfirmedLabel:
            Toggle(label, isOn: screen ? $alertUnconfirmed : $notifyUnconfirmed)
        case "Style":
            Picker(label, selection: $mode) {
                Text("None").tag(AlertMode.off)
                Text("Flash the screen edges").tag(AlertMode.edgeFlash)
                Text("Full-screen alert").tag(AlertMode.fullScreen)
            }
            .pickerStyle(.radioGroup)
        case "Show it":
            Picker(label, selection: $alertLead) {
                Text("At the start time").tag(0)
                ForEach(Pref.alertLeadOptions.filter { $0 > 0 }, id: \.self) {
                    Text($0 == 1 ? "1 min before" : "\($0) min before").tag($0)
                }
            }
            .disabled(mode == .off)
        case "Preview":
            Button(label) { model.previewAlert() }
                .disabled(mode == .off)
        default:
            EmptyView()
        }
    }
}

// MARK: - Shortcuts

struct ShortcutsTab: View {
    var body: some View {
        Form {
            Section {
                KeyboardShortcuts.Recorder("Open Ding menu", name: .openMenu)
                KeyboardShortcuts.Recorder("Join next meeting", name: .joinNext)
            } footer: {
                Text("Both are off until you record a shortcut.")
            }
        }
        .formStyle(.grouped)
    }
}
