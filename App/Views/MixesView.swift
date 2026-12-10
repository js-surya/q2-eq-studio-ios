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
                    Group {
                        if let today = menu.today {
                            Section { choice(today.name, today.key, today.sub ?? "", "sparkles") }
                        }
                        Section("Make a Mix") {
                            choice("Shuffle", "shuffle", "A fresh mix from your card", "shuffle")
                            choice("Most Played", "played", "The songs you play most", "chart.bar")
                            choice("Forgotten Favourites", "forgotten", "Songs you used to play", "heart")
                            choice("Never Played", "never", "Songs with no play count", "music.note")
                            choice("Deep Cuts", "deep", "Unplayed tracks from your top artists", "record.circle")
                            choice("Similar Artists", "lastfm", "Based on the artists you play", "person.2")
                            if menu.listenbrainz == true {
                                choice("Recommendations", "listenbrainz", "Your ListenBrainz recommendations", "sparkles")
                            }
                        }
                        Section("Start From Your Library") {
                            ForEach(DeckMixSeedKind.allCases) { kind in
                                DeckLibraryLink(route: .mixSeed(kind), showsDisclosure: true) {
                                    Label(kind.title, systemImage: kind.icon)
                                }
                            }
                        }
                        if let recent = menu.recent, !recent.isEmpty {
                            Section("Recent Mixes") {
                                ForEach(recent) { mix in choice(mix.name, mix.key, mix.sub ?? "", "clock") }
                            }
                        }
                    }
                    .listRowBackground(Color.rowBackgroundBase)
                }
                .basePalette()
                .refreshable { await load() }
            } else if let error {
                ContentUnavailableView {
                    Label("Mixes Unavailable", systemImage: "music.note.list")
                } description: { Text(error) } actions: {
                    Button("Retry") { retry += 1 }.buttonStyle(.glassProminent)
                }
            } else { ProgressView("Loading mixes…") }
        }
        .deckBrowseHeader("Mixes") { EmptyView() }
        .modifier(DeckLibrarySettingsButton())
        .task(id: LoadKey(link: deck.link, retry: retry)) {
            menu = nil
            error = nil
            await load()
        }
    }

    private struct LoadKey: Equatable { let link: Q2Link?; let retry: Int }

    private func choice(_ name: String, _ key: String, _ subtitle: String, _ icon: String) -> some View {
        DeckLibraryLink(route: .mixDetail(name: name, key: key, track: nil), showsDisclosure: true) {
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

struct MixSeedPicker: View {
    private struct Entry: Identifiable {
        let id: String
        let title: String
        let artist: String
        let artPath: String?
        let fallbackArtPath: String?
    }

    let deck: DeckSession
    let kind: DeckMixSeedKind
    @Environment(\.deckNavigation) private var deckNavigation
    @State private var entries: [Entry]?
    @State private var search = ""
    @State private var error: String?
    @State private var retry = 0

    var body: some View {
        Group {
            if let entries {
                let matches = search.isEmpty ? entries : entries.filter {
                    $0.title.localizedCaseInsensitiveContains(search) || $0.artist.localizedCaseInsensitiveContains(search)
                }
                Group {
                    if matches.isEmpty {
                        ContentUnavailableView(search.isEmpty ? "Library Is Empty" : "No Matches", systemImage: kind.icon)
                    } else {
                        List(matches) { entry in
                            DeckLibraryLink(route: .mixDetail(name: entry.title, key: kind.rawValue, track: entry.id),
                                            showsDisclosure: true) {
                                HStack(spacing: 12) {
                                    if kind == .artist {
                                        DeckLibraryArtwork(deck: deck, path: entry.artPath, fallback: entry.fallbackArtPath,
                                                           points: 44, pixels: DeckLibraryCache.thumbnailSize)
                                            .clipShape(.circle)
                                    } else {
                                        DeckLibraryArtwork(deck: deck, path: entry.artPath, fallback: entry.fallbackArtPath,
                                                           points: 44, pixels: DeckLibraryCache.thumbnailSize)
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(entry.title).font(.body.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                                        if !entry.artist.isEmpty {
                                            Text(entry.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                            .listRowBackground(Color.rowBackgroundBase)
                        }
                        .basePalette()
                        .scrollDismissesKeyboard(.interactively)
                    }
                }
                .deckBrowseHeader(kind.title) {
                    DeckBrowseSearch(text: $search, prompt: "Search the library")
                }
            } else if let error {
                ContentUnavailableView {
                    Label("Library Unavailable", systemImage: kind.icon)
                } description: { Text(error) } actions: {
                    Button("Retry") { retry += 1 }
                }
                .deckBrowseHeader(kind.title) { EmptyView() }
            } else {
                ProgressView("Reading the Q2 library…")
                    .deckBrowseHeader(kind.title) { EmptyView() }
            }
        }
        .modifier(DeckLibrarySettingsButton())
        .task(id: retry) {
            if let cached = deckNavigation?.catalog {
                entries = candidates(in: cached)
                return
            }
            guard let client = deck.client else { return }
            error = nil
            do {
                let library = try await client.library()
                try Task.checkCancellation()
                entries = candidates(in: library)
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }

    private func candidates(in library: DeckLibrary) -> [Entry] {
        switch kind {
        case .song:
            return library.tracks.map { track in
                let fallback = library.albums.indices.contains(track.al) ? library.albums[track.al].artworkPath : nil
                return Entry(id: track.id, title: track.t, artist: track.a,
                             artPath: "/api/art/track/\(track.id)", fallbackArtPath: fallback)
            }
        case .album:
            let trackByAlbum = Dictionary(library.tracks.map { ($0.al, $0.id) }, uniquingKeysWith: { first, _ in first })
            return library.albums.enumerated().compactMap { index, album in
                trackByAlbum[index].map {
                    Entry(id: $0, title: album.title, artist: album.artist,
                          artPath: album.artworkPath, fallbackArtPath: nil)
                }
            }
        case .artist:
            let trackByAlbum = Dictionary(library.tracks.map { ($0.al, $0.id) }, uniquingKeysWith: { first, _ in first })
            return library.artists.compactMap { artist in
                let artIndex = artist.albumIndices.first(where: { library.albums[$0].art == true })
                    ?? artist.albumIndices.first(where: { library.albums[$0].art != false })
                    ?? artist.albumIndices.first
                guard let seedID = artist.albumIndices.compactMap({ trackByAlbum[$0] }).first else { return nil }
                return Entry(id: seedID, title: artist.name, artist: artist.albumCount,
                             artPath: artIndex.flatMap { library.albums[$0].artworkPath }, fallbackArtPath: nil)
            }
        }
    }
}

struct MixDetail: View {
    let deck: DeckSession
    let name: String
    let key: String
    var track: String? = nil
    @Environment(\.deckNavigation) private var deckNavigation
    @State private var mix: DeckMix?
    @State private var note: String?
    @State private var busy = true

    var body: some View {
        let library = deckNavigation?.catalog
        List {
            Group {
                if let mix, !mix.songs.isEmpty {
                    Section {
                        Button("Play Mixtape", systemImage: "play.fill") {
                            Task { await deck.send(DeckCommand(op: "play", tracks: mix.songs.compactMap(\.track))) }
                        }
                        .disabled(!deck.online || !mix.songs.contains { $0.track != nil })
                        if key != "played" {
                            Button("Re-roll", systemImage: "shuffle") { Task { await load(reroll: true) } }
                                .disabled(busy)
                            Button("Save as Playlist", systemImage: "text.badge.plus") { Task { await save(mix) } }
                                .disabled(busy)
                        }
                    }
                    Section("Songs") {
                        ForEach(mix.songs.indices, id: \.self) { index in
                            let song = mix.songs[index]
                            if let trackID = song.track {
                                let fallback = albumArtworkPath(for: trackID, in: library)
                                HStack(spacing: 12) {
                                    DeckLibraryArtwork(deck: deck, path: "/api/art/track/\(trackID)",
                                                       fallback: fallback, points: 44,
                                                       pixels: DeckLibraryCache.thumbnailSize)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(song.title).font(.body.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                                        if !song.artist.isEmpty {
                                            Text(song.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            } else {
                                DeckRow(title: song.title, subtitle: song.artist, icon: "music.note")
                            }
                        }
                    }
                }
                if busy { ProgressView("Working…") }
                if let note, !note.isEmpty { Text(note).foregroundStyle(.secondary) }
                if !busy, mix == nil { Button("Retry") { Task { await load() } } }
            }
            .listRowBackground(Color.rowBackgroundBase)
        }
        .basePalette()
        .deckBrowseHeader(mix?.name ?? name) { EmptyView() }
        .modifier(DeckLibrarySettingsButton())
        .task { if mix == nil { await load() } }
    }

    private func albumArtworkPath(for trackID: String, in library: DeckLibrary?) -> String? {
        guard let library,
              let track = library.tracks.first(where: { $0.id == trackID }),
              library.albums.indices.contains(track.al) else { return nil }
        return library.albums[track.al].artworkPath
    }

    private func load(reroll: Bool = false) async {
        busy = true
        defer { busy = false }
        guard let client = deck.client else { return }
        do {
            let previous = mix
            let result = try await client.mix(reroll ? previous?.key ?? key : key, track: reroll ? nil : track,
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
