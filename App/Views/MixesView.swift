// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct MixesView: View {
    let deck: DeckSession
    @State private var menu: DeckMixMenu?
    @State private var error: String?
    @State private var retry = 0

    var body: some View {
        Group {
            if let menu {
                List {
                    if let today = menu.today {
                        Section { choice(today.name, today.key, today.sub ?? "", "sparkles") }
                    }
                    Section("Make a Mix") {
                        choice("Shuffle", "shuffle", "A fresh mix from your card", "shuffle")
                        choice("Forgotten Favourites", "forgotten", "Songs you used to play", "heart")
                        choice("Never Played", "never", "Songs with no play count", "music.note")
                        choice("Deep Cuts", "deep", "Unplayed tracks from your top artists", "record.circle")
                        choice("Similar Artists", "lastfm", "Based on the artists you play", "person.2")
                    }
                    if let recent = menu.recent, !recent.isEmpty {
                        Section("Recent Mixes") {
                            ForEach(recent) { mix in choice(mix.name, mix.key, mix.sub ?? "", "clock") }
                        }
                    }
                }
                .refreshable { await load() }
            } else if let error {
                ContentUnavailableView {
                    Label("Mixes Unavailable", systemImage: "music.note.list")
                } description: { Text(error) } actions: {
                    Button("Retry") { retry += 1 }.buttonStyle(.glassProminent)
                }
            } else { ProgressView("Loading mixes…") }
        }
        .task(id: LoadKey(link: deck.link, retry: retry)) {
            menu = nil
            error = nil
            await load()
        }
    }

    private struct LoadKey: Equatable { let link: Q2Link?; let retry: Int }

    private func choice(_ name: String, _ key: String, _ subtitle: String, _ icon: String) -> some View {
        NavigationLink {
            MixDetail(deck: deck, name: name, key: key)
        } label: {
            DeckRow(title: name, subtitle: subtitle, icon: icon)
        }
    }

    private func load() async {
        guard let client = deck.client else { return }
        do {
            let result = try await client.mixes()
            try Task.checkCancellation()
            menu = result
            error = nil
        }
        catch DeckError.missing { error = "Install or update Mixtape from the App Store on your Q2, then try again." }
        catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
}

private struct MixDetail: View {
    let deck: DeckSession
    let name: String
    let key: String
    @State private var mix: DeckMix?
    @State private var note: String?
    @State private var busy = true

    var body: some View {
        List {
            if let mix, !mix.songs.isEmpty {
                Section {
                    Button("Play Mixtape", systemImage: "play.fill") {
                        Task { await deck.send(DeckCommand(op: "play", tracks: mix.songs.compactMap(\.track))) }
                    }
                    .disabled(!deck.online || !mix.songs.contains { $0.track != nil })
                    Button("Re-roll", systemImage: "shuffle") { Task { await load(reroll: true) } }
                        .disabled(busy)
                    Button("Save as Playlist", systemImage: "text.badge.plus") { Task { await save(mix) } }
                        .disabled(busy)
                }
                Section("Songs") {
                    ForEach(mix.songs.indices, id: \.self) { index in
                        let song = mix.songs[index]
                        DeckRow(title: song.title, subtitle: song.artist, icon: "music.note")
                    }
                }
            }
            if busy { ProgressView("Working…") }
            if let note, !note.isEmpty { Text(note).foregroundStyle(.secondary) }
            if !busy, mix == nil { Button("Retry") { Task { await load() } } }
        }
        .navigationTitle(mix?.name ?? name)
        .task { if mix == nil { await load() } }
    }

    private func load(reroll: Bool = false) async {
        busy = true
        defer { busy = false }
        guard let client = deck.client else { return }
        do {
            let previous = mix
            let result = try await client.mix(reroll ? previous?.key ?? key : key,
                                              operation: reroll ? "reroll" : nil,
                                              ids: reroll ? previous?.songs.map(\.id) : nil)
            try Task.checkCancellation()
            mix = result
            note = result.said
        } catch is CancellationError {} catch { note = error.localizedDescription }
    }

    private func save(_ mix: DeckMix) async {
        busy = true
        defer { busy = false }
        guard let client = deck.client else { return }
        do { note = try await client.save(mix) }
        catch is CancellationError {} catch { note = error.localizedDescription }
    }
}
