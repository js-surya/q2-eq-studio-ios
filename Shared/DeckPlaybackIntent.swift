// SPDX-License-Identifier: GPL-3.0-only
import AppIntents

enum DeckActivityAction: String, AppEnum {
    case prev, toggle, next, favourite, disconnect, volumeDown, volumeUp

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Deck Action" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [.prev: "Previous Track", .toggle: "Play or Pause", .next: "Next Track",
         .favourite: "Toggle Favourite", .disconnect: "Disconnect Q2",
         .volumeDown: "Volume Down", .volumeUp: "Volume Up"]
    }
}

struct DeckPlaybackIntent: AudioPlaybackIntent, LiveActivityIntent {
    static var title: LocalizedStringResource { "Control Q2 Deck" }
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @Parameter(title: "Action") var action: DeckActivityAction
    @Parameter(title: "Track ID") var trackID: String?
    @Parameter(title: "Bluetooth") var isBluetooth: Bool?

    init() {}

    init(_ action: DeckActivityAction, trackID: String? = nil, isBluetooth: Bool? = nil) {
        self.action = action
        self.trackID = trackID
        self.isBluetooth = isBluetooth
    }

    func perform() async throws -> some IntentResult {
        #if !DECK_WIDGET
        try await DeckLiveActivity.shared.run(action, trackID: trackID, isBluetooth: isBluetooth)
        #endif
        return .result()
    }
}

struct OpenDeckIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Q2 Deck" }
    static var openAppWhenRun: Bool { true }

    func perform() async throws -> some IntentResult {
        #if !DECK_WIDGET
        await MainActor.run {
            NotificationCenter.default.post(name: Notification.Name("deck.openWorkspace"), object: nil)
        }
        #endif
        return .result()
    }
}
