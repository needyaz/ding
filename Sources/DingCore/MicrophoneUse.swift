/// Which apps recording from the microphone are not a call.
public enum MicrophoneUse {
    /// Dictation apps hold the microphone without being a call.
    public static let dictationBundleIDs: Set<String> = [
        "com.superduper.superwhisper",
        "com.electron.wispr-flow",
        "com.goodsnooze.MacWhisper",
        "com.prakashjoshipax.VoiceInk",
    ]
}
