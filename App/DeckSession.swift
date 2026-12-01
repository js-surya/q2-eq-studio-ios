// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

@MainActor @Observable
final class DeckSession {
    private(set) var link = DeckLinkStore.load()
    private(set) var online = false
    private(set) var output: String?
    private(set) var track: DeckTrack?
    private(set) var playback: DeckPlayback?
    private(set) var lyrics: DeckLyrics?
    private(set) var lyricsError: String?
    private(set) var cover: UIImage?
    private(set) var playbackIssue: String?
    var commandIssue: String?
    private var anchor = ContinuousClock.now
    private(set) var mediaID = UUID()

    var client: DeckClient? { link.map { DeckClient(link: $0) } }

    func connect(_ link: Q2Link) async throws {
        try await DeckClient(link: link).verify()
        try Task.checkCancellation()
        try DeckLinkStore.save(link)
        reset()
        self.link = link
    }

    func forget() {
        DeckLinkStore.forget()
        link = nil
        reset()
    }

    private func reset() {
        online = false
        output = nil
        track = nil
        playback = nil
        lyrics = nil
        lyricsError = nil
        cover = nil
        playbackIssue = nil
        mediaID = UUID()
    }

    func follow(_ link: Q2Link) async {
        let client = DeckClient(link: link)
        while !Task.isCancelled {
            do {
                try await client.monitor { [weak self] state, full in
                    guard !Task.isCancelled, let self, self.link == link else { return }
                    self.playbackIssue = nil
                    if full || state.output != nil { self.output = state.output }
                    if full || state.connected != nil { self.online = state.connected ?? false }
                    if full || state.playback != nil {
                        self.playback = state.playback
                        self.anchor = .now
                    }
                    if full || state.includesTrack {
                        if self.track?.id != state.track?.id || self.track?.art != state.track?.art {
                            self.lyrics = nil
                            self.lyricsError = nil
                            self.cover = nil
                            self.mediaID = UUID()
                        }
                        self.track = state.track
                    }
                }
            } catch {
                guard !Task.isCancelled, self.link == link else { return }
                if let playback {
                    self.playback = DeckPlayback(status: "paused", posMs: position(), lenMs: playback.lenMs)
                }
                online = false
                if case DeckError.signIn = error {
                    playbackIssue = error.localizedDescription
                    return
                }
                playbackIssue = "Can't reach Deck. Check that it's open on your Q2."
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    func position() -> Int {
        guard let playback else { return 0 }
        let elapsed = anchor.duration(to: .now).components
        let ms = elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000
        let advanced = online && playback.status == "playing" ? Int(ms) : 0
        return min(max(playback.posMs + advanced, 0), max(0, playback.lenMs))
    }

    func loadMedia() async {
        let generation = mediaID
        guard let client, let track else { return }
        async let image: Data? = loadArtwork(track.art, from: client)
        if let id = track.id, !id.isEmpty {
            do {
                let text = try await client.lyrics(for: id)
                if !Task.isCancelled, mediaID == generation { lyrics = text }
            } catch {
                if !Task.isCancelled, mediaID == generation {
                    if case DeckError.missing = error { lyrics = DeckLyrics(synced: false, lines: []) }
                    else { lyricsError = "Lyrics couldn't be loaded." }
                }
            }
        }
        let data = await image
        if !Task.isCancelled, mediaID == generation {
            cover = data.flatMap { UIImage(data: $0) }
        }
    }

    private func loadArtwork(_ path: String?, from client: DeckClient) async -> Data? {
        guard let path else { return nil }
        return try? await client.artwork(path)
    }

    func send(_ command: DeckCommand) async {
        guard let client else { return }
        do { try await client.command(command) }
        catch is CancellationError {}
        catch { commandIssue = error.localizedDescription }
    }
}
