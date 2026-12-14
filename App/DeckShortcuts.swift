// SPDX-License-Identifier: GPL-3.0-only
import AppIntents

/// Siri and the Shortcuts app: play or pause, next and previous on the Q2, over SyncLink when it's
/// connected, else over Wi-Fi to the saved Deck.
@MainActor
enum DeckShortcut {
    nonisolated static func canReach(bluetoothConnected: Bool, hasWifiLink: Bool) -> Bool {
        bluetoothConnected || hasWifiLink
    }

    static func run(_ action: DeckActivityAction) async throws {
        let deck = DeckSession.shared
        guard canReach(bluetoothConnected: deck.syncLink.connected, hasWifiLink: deck.wifiLink != nil) else {
            throw DeckShortcutError.notConnected
        }
        try await DeckLiveActivity.shared.run(action, trackID: nil, isBluetooth: nil, forActivity: false)
    }
}

enum DeckShortcutError: Error, CustomLocalizedStringResourceConvertible {
    case notConnected

    var localizedStringResource: LocalizedStringResource {
        "Q2 Studio isn't connected to a Q2. Open the app and connect Deck first."
    }
}

struct PlayPauseQ2Intent: AudioPlaybackIntent {
    static var title: LocalizedStringResource { "Play or Pause Q2" }
    static var description: IntentDescription { "Plays or pauses the music on your Q2." }
    static var supportedModes: IntentModes { .background }

    func perform() async throws -> some IntentResult {
        try await DeckShortcut.run(.toggle)
        return .result()
    }
}

struct NextTrackQ2Intent: AudioPlaybackIntent {
    static var title: LocalizedStringResource { "Next Track on Q2" }
    static var description: IntentDescription { "Skips to the next song on your Q2." }
    static var supportedModes: IntentModes { .background }

    func perform() async throws -> some IntentResult {
        try await DeckShortcut.run(.next)
        return .result()
    }
}

struct PreviousTrackQ2Intent: AudioPlaybackIntent {
    static var title: LocalizedStringResource { "Previous Track on Q2" }
    static var description: IntentDescription { "Restarts the song or goes back one on your Q2." }
    static var supportedModes: IntentModes { .background }

    func perform() async throws -> some IntentResult {
        try await DeckShortcut.run(.prev)
        return .result()
    }
}

struct Q2StudioShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PlayPauseQ2Intent(),
                    phrases: ["Play or pause \(.applicationName)", "Pause \(.applicationName)",
                              "Play \(.applicationName)"],
                    shortTitle: "Play or Pause", systemImageName: "playpause.fill")
        AppShortcut(intent: NextTrackQ2Intent(),
                    phrases: ["Next track on \(.applicationName)", "Skip on \(.applicationName)"],
                    shortTitle: "Next Track", systemImageName: "forward.fill")
        AppShortcut(intent: PreviousTrackQ2Intent(),
                    phrases: ["Previous track on \(.applicationName)", "Go back on \(.applicationName)"],
                    shortTitle: "Previous Track", systemImageName: "backward.fill")
    }
}
