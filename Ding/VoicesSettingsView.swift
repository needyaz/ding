import SwiftUI
import DingCore

/// The "Voices" tab: every remembered voice, named ones first. It only calls the service.
struct VoicesSettingsView: View {
    let service: VoiceMemoryService
    @State private var renaming: UUID?
    @State private var newName = ""
    @State private var forgetting: Forget?

    private enum Forget: Identifiable {
        case unknown, all
        var id: Self { self }
    }

    init(service: VoiceMemoryService) { self.service = service }

    private var voices: [RememberedVoice] {
        let all = service.library.voices
        return all.filter(\.isNamed) + all.filter { !$0.isNamed }
    }

    private static func title(_ voice: RememberedVoice) -> String { voice.name ?? "Unknown voice" }

    /// The voice this one most resembles, if at least 0.70 alike.
    private func lookAlike(of voice: RememberedVoice) -> RememberedVoice? {
        let other = service.library.similarPairs().first { $0.first == voice.id || $0.second == voice.id }
            .map { $0.first == voice.id ? $0.second : $0.first }
        return service.library.voices.first { $0.id == other }
    }

    private var forgetCount: Int {
        forgetting == .unknown ? service.library.voices.filter { !$0.isNamed }.count : service.library.voices.count
    }

    var body: some View {
        let _ = service.revision
        VStack(spacing: 0) {
            if voices.isEmpty {
                Text(VoiceMemoryText.emptyList)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(voices) { voice in row(voice) }
            }
            Divider()
            HStack {
                Button("Forget all unknown voices") { forgetting = .unknown }
                    .disabled(!service.library.voices.contains { !$0.isNamed })
                Spacer()
                Button("Forget all voices") { forgetting = .all }
                    .disabled(service.library.voices.isEmpty)
            }
            .padding(.top, 10)
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") {
                if let id = renaming { service.rename(id, to: newName) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .alert(VoiceMemoryText.forgetPrompt(count: forgetCount),
               isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } })) {
            Button("Forget", role: .destructive) {
                if forgetting == .unknown { service.forgetUnknown() } else { service.forgetAll() }
                forgetting = nil
            }
            Button("Cancel", role: .cancel) { forgetting = nil }
        }
    }

    private func row(_ voice: RememberedVoice) -> some View {
        let other = lookAlike(of: voice)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.title(voice)).font(.headline)
                    Text(VoiceMemoryText.meetingCount(voice.meetingIDs.count)).font(.caption).foregroundStyle(.secondary)
                    if let sample = voice.sample {
                        Text(sample).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                Button("Rename") {
                    newName = voice.name ?? ""
                    renaming = voice.id
                }
                Button("Delete") { service.delete(voice.id) }
            }
            if let other {
                HStack {
                    Text("Maybe the same as \(Self.title(other))").font(.caption)
                    Button("Merge") { service.merge(voice.id, into: other.id) }
                }
            }
        }
        .padding(.vertical, 2)
    }
}
