// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import VisionKit

struct DeckWorkspace: View {
    let workspace: StudioWorkspace
    @Binding var selection: StudioWorkspace
    let editEQ: () -> Void
    let deck: DeckSession
    @State private var pairing = false
    @State private var player = false

    @State private var library = false
    @State private var pairingAfterLibrary = false

    var body: some View {
        Group {
            if workspace == .deck && deck.link != nil {
                DeckNowPlaying(deck: deck, openLibrary: { library = true })
            } else {
                NavigationStack {
                    Group {
                        if deck.link == nil {
                            ContentUnavailableView {
                                Label(workspace.title, systemImage: workspace.icon)
                            } description: {
                                Text("Open Deck on the Q2 under Library → Apps to connect this iPhone or iPad.")
                            } actions: {
                                Button("Connect to Deck") { pairing = true }
                                    .buttonStyle(.glassProminent)
                            }
                        } else {
                            MixesView(deck: deck)
                        }
                    }
                    .navigationTitle(workspace.title)
                    .toolbar {
                        if deck.link != nil {
                            ToolbarItem(placement: .primaryAction) { connectionMenu }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    WorkspaceSwitcher(workspace: $selection, editEQ: editEQ)
                    if workspace == .mixtape, let track = deck.track {
                        Button { player = true } label: {
                            HStack(spacing: 8) {
                                DeckCover(image: deck.cover).frame(width: 32, height: 32)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title).font(.footnote.weight(.semibold)).lineLimit(1)
                                    Text(track.artist).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(6)
                            .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .capsule)
                        Button(deck.playback?.status == "playing" ? "Pause" : "Play",
                               systemImage: deck.playback?.status == "playing" ? "pause.fill" : "play.fill") {
                            Task { await deck.send(DeckCommand(op: "toggle")) }
                        }
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .disabled(!deck.online)
                    } else { Spacer() }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
            }
        }
        .sheet(isPresented: $pairing) { DeckPairing(deck: deck) }
        .fullScreenCover(isPresented: $player) { DeckNowPlaying(deck: deck) }
        .sheet(isPresented: $library, onDismiss: {
            if pairingAfterLibrary {
                pairingAfterLibrary = false
                pairing = true
            }
        }) {
            NavigationStack {
                DeckLibraryView(deck: deck, showPlayer: { library = false })
                    .navigationTitle("Library")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Done") { library = false } }
                        ToolbarItem(placement: .primaryAction) { connectionMenu }
                    }
            }
        }
        .alert("Deck", isPresented: Binding(get: {
            selection == workspace && workspace == .mixtape && !player && deck.commandIssue != nil
        }, set: { if !$0 { deck.commandIssue = nil } })) {
            Button("OK") { deck.commandIssue = nil }
        } message: { Text(deck.commandIssue ?? "") }
    }

    private var connectionMenu: some View {
        Menu("Deck Connection", systemImage: "ellipsis.circle") {
            Button("Connect Again", systemImage: "link") {
                if library {
                    library = false
                    pairingAfterLibrary = true
                } else {
                    pairing = true
                }
            }
            Button("Forget Deck", systemImage: "link.badge.minus") {
                deck.forget()
                library = false
            }
        }
    }
}

private struct DeckPairing: View {
    let deck: DeckSession
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var pin = ""
    @State private var error: String?
    @State private var scanning = false
    @State private var scannedCode: String?
    @State private var scanError: String?
    @State private var connection: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Address or QR link", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("PIN", text: $pin).keyboardType(.numberPad)
                } footer: {
                    Text("Use the address and PIN shown in Deck on your Q2.")
                }
                if DataScannerViewController.isSupported {
                    Button("Scan Deck's Code", systemImage: "qrcode.viewfinder") {
                        scanError = nil
                        scanning = true
                    }
                    .disabled(connection != nil)
                }
                if let error { Text(error).foregroundStyle(.secondary) }
                if connection != nil { ProgressView() }
            }
            .navigationTitle("Connect to Deck")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Connect") { connect() }
                        .disabled(connection != nil || (Q2Link(scanned: address) == nil && (pin.count != 6 || DeckClient.address(address) == nil)))
                }
            }
            .fullScreenCover(isPresented: $scanning, onDismiss: {
                if let scannedCode {
                    address = scannedCode
                    self.scannedCode = nil
                    connect()
                }
            }) {
                NavigationStack {
                    ZStack(alignment: .bottom) {
                        QRScanner(unavailable: { scanError = $0 }) { code in
                            guard scanning, scannedCode == nil, Q2Link(scanned: code) != nil else { return }
                            scannedCode = code
                            scanning = false
                        }
                        .ignoresSafeArea()

                        VStack(spacing: 12) {
                            Text(scanError ?? "Point your camera at the QR code shown in Deck on your Q2.")
                                .font(.subheadline)
                            Button("Enter Address and PIN", systemImage: "keyboard") { scanning = false }
                                .buttonStyle(.glass)
                        }
                        .multilineTextAlignment(.center)
                        .padding(16)
                        .glassEffect(.regular, in: .rect(cornerRadius: 22))
                        .padding()
                        .accessibilityAddTraits(scanError == nil ? [] : .updatesFrequently)
                    }
                    .navigationTitle("Scan Deck's Code")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { scanning = false } }
                    }
                }
            }
        }
        .onDisappear { connection?.cancel() }
    }

    private func connect() {
        guard connection == nil else { return }
        connection = Task {
            defer { connection = nil }
            do {
                let link: Q2Link
                if let scanned = Q2Link(scanned: address) { link = scanned }
                else if let base = DeckClient.address(address) { link = try await DeckClient.signIn(base: base, pin: pin) }
                else { throw DeckError.invalid }
                try await deck.connect(link)
                dismiss()
            } catch is CancellationError {} catch {
                self.error = error.localizedDescription
            }
        }
    }
}

private struct DeckLibraryView: View {
    let deck: DeckSession
    let showPlayer: () -> Void
    @State private var library: DeckLibrary?
    @State private var error: String?
    @State private var search = ""
    @State private var retry = 0

    var body: some View {
        Group {
            if let library {
                List {
                    Section {
                        Button("Now Playing", systemImage: "play.circle", action: showPlayer)
                        if let issue = deck.playbackIssue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
                    }
                    if search.isEmpty {
                        Section("Browse") {
                            NavigationLink {
                                DeckArtistsView(deck: deck, library: library)
                            } label: { Label("Artists", systemImage: "person.2") }
                            NavigationLink {
                                DeckFoldersView(deck: deck, library: library, title: "Folders", path: "")
                            } label: { Label("Folders", systemImage: "folder") }
                            NavigationLink {
                                DeckPlaylistsView(deck: deck, library: library)
                            } label: { Label("Playlists", systemImage: "music.note.list") }
                        }
                    }
                    Section("Albums") {
                        ForEach(library.albums.indices.filter {
                            search.isEmpty || library.albums[$0].title.localizedCaseInsensitiveContains(search)
                                || library.albums[$0].artist.localizedCaseInsensitiveContains(search)
                        }, id: \.self) { index in
                            DeckAlbumLink(deck: deck, library: library, index: index)
                        }
                    }
                    if !search.isEmpty {
                        Section("Songs") {
                            ForEach(library.tracks.filter {
                                $0.t.localizedCaseInsensitiveContains(search) || $0.a.localizedCaseInsensitiveContains(search)
                            }) { track in
                                Button {
                                    Task { await deck.send(DeckCommand(op: "play", tracks: [track.id])) }
                                } label: { DeckRow(title: track.t, subtitle: track.a, icon: "music.note") }
                                .disabled(!deck.online)
                            }
                        }
                    }
                }
                .searchable(text: $search, prompt: "Albums, artists and songs")
                .refreshable { await load() }
            } else if let error {
                ContentUnavailableView {
                    Label("Library Unavailable", systemImage: "opticaldisc")
                } description: { Text(error) } actions: {
                    Button("Retry") { retry += 1 }.buttonStyle(.glassProminent)
                }
            } else { ProgressView("Reading the Q2 library…") }
        }
        .task(id: LoadKey(link: deck.link, retry: retry)) {
            library = nil
            error = nil
            await load()
        }
    }

    private struct LoadKey: Equatable { let link: Q2Link?; let retry: Int }

    private func load() async {
        guard let client = deck.client else { return }
        do {
            let result = try await client.library()
            try Task.checkCancellation()
            library = result
            error = nil
        }
        catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
}

private struct DeckAlbumLink: View {
    let deck: DeckSession
    let library: DeckLibrary
    let index: Int

    var body: some View {
        let album = library.albums[index]
        NavigationLink {
            List {
                DeckTrackRows(deck: deck, tracks: library.tracks.filter { $0.al == index })
            }
            .navigationTitle(album.title)
        } label: {
            DeckRow(title: album.title, subtitle: album.artist, icon: "record.circle")
        }
    }
}

private struct DeckArtistsView: View {
    let deck: DeckSession
    let library: DeckLibrary

    var body: some View {
        let artists = Dictionary(grouping: library.albums.indices) { library.albums[$0].artist }
        List(artists.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, id: \.self) { artist in
            let name = artist.isEmpty ? "Unknown Artist" : artist
            NavigationLink(name) {
                List(artists[artist] ?? [], id: \.self) { index in
                    DeckAlbumLink(deck: deck, library: library, index: index)
                }
                .navigationTitle(name)
            }
        }
        .navigationTitle("Artists")
    }
}

private struct DeckFoldersView: View {
    let deck: DeckSession
    let library: DeckLibrary
    let title: String
    let path: String
    @State private var folder: DeckFolder?
    @State private var error: String?

    var body: some View {
        List {
            if let folder {
                ForEach(folder.dirs ?? []) { directory in
                    NavigationLink {
                        DeckFoldersView(deck: deck, library: library, title: directory.name, path: directory.path)
                    } label: { Label(directory.name, systemImage: "folder") }
                }
                DeckTrackRows(deck: deck, tracks: resolvedTracks(folder.tracks ?? [], in: library))
            } else if let error { Text(error) }
            else { ProgressView() }
        }
        .navigationTitle(title)
        .task {
            guard let client = deck.client else { return }
            do { folder = try await client.folder(path) }
            catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}

private struct DeckPlaylistsView: View {
    let deck: DeckSession
    let library: DeckLibrary
    @State private var playlists: [DeckPlaylists.Playlist]?
    @State private var error: String?

    var body: some View {
        List {
            if let playlists {
                ForEach(playlists) { playlist in
                    NavigationLink {
                        DeckPlaylistTracks(deck: deck, library: library, playlist: playlist)
                    } label: {
                        DeckRow(title: playlist.name, subtitle: "\(playlist.count) tracks", icon: "music.note.list")
                    }
                }
                if playlists.isEmpty { Text("No playlists on the Q2") }
            } else if let error { Text(error) }
            else { ProgressView() }
        }
        .navigationTitle("Playlists")
        .task {
            guard let client = deck.client else { return }
            do { playlists = try await client.playlists().playlists ?? [] }
            catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}

private struct DeckPlaylistTracks: View {
    let deck: DeckSession
    let library: DeckLibrary
    let playlist: DeckPlaylists.Playlist
    @State private var tracks: [DeckLibrary.Track]?
    @State private var error: String?

    var body: some View {
        List {
            if let tracks { DeckTrackRows(deck: deck, tracks: tracks) }
            else if let error { Text(error) }
            else { ProgressView() }
        }
        .navigationTitle(playlist.name)
        .task {
            guard let client = deck.client else { return }
            do { tracks = resolvedTracks(try await client.playlist(playlist.id), in: library) }
            catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}

private func resolvedTracks(_ ids: [String], in library: DeckLibrary) -> [DeckLibrary.Track] {
    let tracks = Dictionary(library.tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    return ids.compactMap { tracks[$0] }
}

private struct DeckTrackRows: View {
    let deck: DeckSession
    let tracks: [DeckLibrary.Track]

    var body: some View {
        ForEach(tracks.indices, id: \.self) { index in
            Button {
                Task { await deck.send(DeckCommand(op: "play", tracks: tracks.map(\.id), start: index)) }
            } label: {
                DeckRow(title: tracks[index].t, subtitle: tracks[index].a, icon: "music.note")
            }
            .disabled(!deck.online)
        }
    }
}

struct DeckRow: View {
    let title: String
    let subtitle: String
    let icon: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                if !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
            }
        } icon: { Image(systemName: icon).foregroundStyle(Color.accentColor) }
    }
}
