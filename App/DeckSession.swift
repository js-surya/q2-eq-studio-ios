// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

@MainActor @Observable
final class DeckSession {
    static let shared = DeckSession()

    private(set) var savedLink: Q2Link?
    private(set) var link: Q2Link?
    private var wifiOnline = false
    let syncLink = SyncLinkRemote()
    private(set) var hasDeckState = false
    private(set) var output: String?
    private(set) var volume: DeckVolume?
    private(set) var modes: DeckModes?
    private(set) var heart: Bool?
    private(set) var queueState: DeckQueueState?
    private(set) var q2AccentHex: String?
    private(set) var track: DeckTrack?

    var q2AccentColor: Color? { BandColor.q2Accent(from: q2AccentHex) }
    private(set) var playback: DeckPlayback?
    private(set) var lyrics: DeckLyrics?
    /// where lyrics came from: the card through Deck, or LRCLIB for a song with none there
    private(set) var lyricsSource: SongLyrics.Source = .card
    private(set) var lyricsError: String?
    private(set) var cover: UIImage?
    private(set) var activityArtwork: DeckActivityArtwork?
    private(set) var playbackIssue: String?
    var commandIssue: String?
    private(set) var libraryRevision = UUID()
    private(set) var reconnectRevision = UUID()
    private(set) var coverSync: (saved: Int, total: Int)?
    private(set) var scanStatus: DeckLibraryStatus?
    private(set) var scanMessage: String?
    @ObservationIgnored private var scanID = UUID()
    @ObservationIgnored private var bluetoothLibrary: (key: String, library: DeckLibrary)?
    private var scanTask: Task<Void, Never>?
    private var coverSyncTask: Task<Void, Never>?
    private var playlistSyncTask: Task<Void, Never>?
    private var bleAutoConnectTask: Task<Void, Never>?
    private var anchor = ContinuousClock.now
    private(set) var mediaID = UUID()

    var wifiLink: Q2Link? { syncLink.connected ? nil : link }
    var online: Bool { wifiLink != nil && wifiOnline }
    var client: DeckClient? { wifiLink.map { DeckClient(link: $0) } }
    var scanningLibrary: Bool { scanTask != nil }
    /// the Deck link a library with none saved yet comes from: Wi-Fi's in use, or with Bluetooth on, Deck's
    /// over Wi-Fi all the same, which leaves Bluetooth connected
    func firstLibraryClient(hasLibrary: Bool) -> DeckClient? {
        Self.libraryLink(link: link, wifiOnline: online, bluetooth: syncLink.connected, hasLibrary: hasLibrary)
            .map { DeckClient(link: $0) }
    }

    /// Where the library is read from (Deck over Wi-Fi), if anywhere. Bluetooth browses the copy saved from
    /// Deck, so with Bluetooth on, Wi-Fi saves a first copy and never refreshes one: Bluetooth stays the link.
    nonisolated static func libraryLink(link: Q2Link?, wifiOnline: Bool, bluetooth: Bool, hasLibrary: Bool) -> Q2Link? {
        guard let link else { return nil }
        if bluetooth { return hasLibrary ? nil : link }
        return wifiOnline ? link : nil
    }

    private init() {
        let saved = DeckLinkStore.load()
        savedLink = saved
        link = DeckLinkStore.isDisconnected ? nil : saved
        syncLink.onPlaybackChange = { DeckLiveActivity.shared.bluetoothChanged() }
        scheduleBluetoothAutoConnect()
    }

    func connect(_ link: Q2Link) async throws {
        try await DeckClient(link: link).verify()
        try Task.checkCancellation()
        try DeckLinkStore.save(link)
        if let savedLink, savedLink.key != link.key {
            DeckLibraryCache.forget(savedLink)
        }
        savedLink = link
        reset()
        self.link = link
    }

    func forget() {
        if let savedLink {
            DeckLibraryCache.forget(savedLink)
        }
        DeckLinkStore.forget()
        savedLink = nil
        bluetoothLibrary = nil
        link = nil
        reset()
    }

    func rememberLibrary(_ library: DeckLibrary, for link: Q2Link) {
        bluetoothLibrary = (link.key, library)
    }

    func rememberActivityArtwork(_ artwork: DeckActivityArtwork?, for id: UUID) {
        guard mediaID == id else { return }
        activityArtwork = artwork
    }

    func disconnect() {
        bleAutoConnectTask?.cancel()
        syncLink.disconnect(byUser: true)
        DeckLinkStore.isDisconnected = true
        link = nil
        reset()
    }

    func bluetoothCover(path: String, pixels: Int) async -> UIImage? {
        guard let link = savedLink else { return nil }
        let library: DeckLibrary
        if let cached = bluetoothLibrary, cached.key == link.key {
            library = cached.library
        } else {
            guard let cached = await DeckLibraryCache.load(for: link),
                  !Task.isCancelled, savedLink == link else { return nil }
            library = cached
            bluetoothLibrary = (link.key, library)
        }
        guard let track = library.tracks.first(where: { $0.cardPath == path }) else { return nil }
        var routes: [String] = ["/api/art/track/\(track.id)"]
        if library.albums.indices.contains(track.al), let album = library.albums[track.al].artworkPath {
            routes.append(album)
        }
        var sizes: [Int] = []
        for candidate in [pixels, DeckLibraryCache.thumbnailSize, 192, 96] where !sizes.contains(candidate) {
            sizes.append(candidate)
        }
        // Check highest resolution across every route before falling back to legacy 96px thumbnails.
        for size in sizes {
            for route in routes {
                if let data = DeckLibraryCache.cover(route, size: size, for: link, offline: true),
                   let cover = UIImage(data: data) { return cover }
            }
        }
        return nil
    }

    private func reset() {
        wifiOnline = false
        hasDeckState = false
        scanID = UUID()
        scanTask?.cancel()
        scanTask = nil
        coverSyncTask?.cancel()
        coverSyncTask = nil
        coverSync = nil
        scanStatus = nil
        scanMessage = nil
        output = nil
        volume = nil
        modes = nil
        heart = nil
        queueState = nil
        q2AccentHex = nil
        track = nil
        playback = nil
        lyrics = nil
        lyricsSource = .card
        lyricsError = nil
        cover = nil
        activityArtwork = nil
        playbackIssue = nil
        mediaID = UUID()
    }

    func follow(_ link: Q2Link) async {
        let client = DeckClient(link: link)
        while !Task.isCancelled {
            do {
                if !wifiOnline {
                    try await client.probe()
                }
                try await client.monitor { [weak self] state, full in
                    guard !Task.isCancelled, let self, self.link == link else { return }
                    self.applyPlaybackState(state, full: full)
                }
            } catch {
                guard !Task.isCancelled, self.link == link else { return }
                if let playback {
                    self.playback = DeckPlayback(status: "paused", posMs: position(), lenMs: playback.lenMs)
                }
                wifiOnline = false
                hasDeckState = true
                if !syncLink.connected {
                    // a request that failed as the app went to the background isn't Wi-Fi gone: give
                    // Deck its moment before Bluetooth, which coming back would then have to drop
                    scheduleBluetoothAutoConnect(immediate: UIApplication.shared.applicationState == .active)
                }
                if case DeckError.signIn = error {
                    playbackIssue = error.localizedDescription
                    return
                }
                playbackIssue = "Can't reach Deck. Check that it's open on your Q2."
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func applyPlaybackState(_ state: DeckState, full: Bool) {
        hasDeckState = true
        playbackIssue = nil
        if full || state.output != nil { output = state.output }
        if full || state.includesVolume { volume = state.volume }
        if full || state.modes != nil { modes = state.modes }
        if full || state.heart != nil { heart = state.heart }
        if full || state.queue != nil { queueState = state.queue }
        if full || state.includesAccent { q2AccentHex = state.accent }
        if full || state.connected != nil {
            wifiOnline = state.connected ?? false
            if wifiOnline {
                bleAutoConnectTask?.cancel()
                syncLink.cancelPendingAutoConnect()
            }
        }
        if full || state.playback != nil {
            playback = state.playback
            anchor = .now
        }
        if full || state.includesTrack {
            if track?.id != state.track?.id || track?.art != state.track?.art {
                lyrics = nil
                lyricsSource = .card
                lyricsError = nil
                cover = nil
                activityArtwork = nil
                mediaID = UUID()
            }
            track = state.track
        }
    }

    func wakeConnectionIfNeeded() {
        if wifiLink != nil, !online {
            reconnectRevision = UUID()
        }
        scheduleBluetoothAutoConnect()
    }

    func scheduleBluetoothAutoConnect(immediate: Bool = false) {
        bleAutoConnectTask?.cancel()
        guard !online, !syncLink.connected, syncLink.canAutoReconnect else { return }
        if wifiLink == nil || immediate {
            syncLink.autoReconnectIfNeeded()
            return
        }
        bleAutoConnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled, let self, !self.online, !self.syncLink.connected else { return }
            self.syncLink.autoReconnectIfNeeded()
        }
    }

    func downloadLibrary(using client: DeckClient, ifNoneMatch: String? = nil) async throws
        -> (library: DeckLibrary, data: Data, etag: String?)? {
        let box = BackgroundTaskBox(name: "DeckLibraryDownload")
        defer { box.end() }
        return try await client.downloadLibrary(ifNoneMatch: ifNoneMatch)
    }

    /// The playlists saved for SyncLink (#14): the list, then each playlist's songs, read one at a time
    /// after the covers and a playlist read again only when its size changed, so the Q2 isn't loaded.
    func syncPlaylists(using client: DeckClient) {
        guard playlistSyncTask == nil else { return }
        let link = client.link
        playlistSyncTask = Task { [weak self] in
            defer { self?.playlistSyncTask = nil }
            while self?.coverSyncTask != nil {  // one thing at a time on the Q2
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            guard let list = try? await client.playlists().playlists, !Task.isCancelled else { return }
            var saved = [String: DeckLibraryCache.SavedPlaylist]()
            for playlist in DeckLibraryCache.playlists(for: link) { saved[playlist.id] = playlist }
            var entries = list.map { playlist in
                var entry = saved[playlist.id].flatMap { $0.count == playlist.count ? $0 : nil }
                    ?? .init(id: playlist.id, name: playlist.name, count: playlist.count, tracks: nil)
                entry.name = playlist.name
                return entry
            }
            DeckLibraryCache.savePlaylists(entries, for: link)
            for index in entries.indices where entries[index].tracks == nil {
                guard !Task.isCancelled, self?.link?.key == link.key else { return }
                if let ids = try? await client.playlist(entries[index].id) {
                    entries[index].tracks = ids
                    DeckLibraryCache.savePlaylists(entries, for: link)
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    /// A playlist's song: over SyncLink the Q2 plays its playlist from it, or, when the Q2 has none like
    /// it, the song's album; on Wi-Fi Deck queues the playlist's songs (#14).
    func playPlaylistSong(_ tracks: [DeckLibrary.Track], startingAt index: Int, library: DeckLibrary) async {
        guard syncLink.connected, tracks.indices.contains(index) else { return await playSongs(tracks, startingAt: index) }
        let paths = tracks.compactMap(\.cardPath)
        guard paths.count == tracks.count else { return await playArtistSong(tracks, startingAt: index, library: library) }
        syncLink.playPlaylist(paths: paths, at: index) { [weak self] in
            Task { await self?.playArtistSong(tracks, startingAt: index, library: library) }
        }
    }

    /// Failures in a row before cover syncing stops: with Bluetooth the link, Wi-Fi may be gone, so one.
    nonisolated static func coverFailuresAllowed(bluetooth: Bool) -> Int { bluetooth ? 1 : 6 }

    func syncAlbumCovers(_ library: DeckLibrary, for client: DeckClient) {
        let size = DeckLibraryCache.thumbnailSize
        let missing = library.albums.compactMap(\.artworkPath).filter {
            !DeckLibraryCache.hasThumbnail($0, for: client.link)
        }
        guard !missing.isEmpty, coverSyncTask == nil else { return }
        let targetKey = client.link.key
        let failuresAllowed = Self.coverFailuresAllowed(bluetooth: syncLink.connected)
        coverSync = (0, missing.count)
        let box = BackgroundTaskBox(name: "DeckCoverSync")
        coverSyncTask = Task { [weak self] in
            defer {
                box.end()
                if let self {
                    self.coverSync = nil
                    self.coverSyncTask = nil
                }
            }
            var saved = 0
            var consecutiveFailures = 0
            for path in missing {
                // link, not wifiLink: a first library saved with Bluetooth on takes its covers over Wi-Fi too
                guard let self, !Task.isCancelled, !box.expired, self.link?.key == targetKey else { return }
                let outcome = await Self.fetchAndSaveCover(path: path, size: size, client: client)
                switch outcome {
                case true:
                    saved += 1
                    consecutiveFailures = 0
                case nil: // 404 / no artwork
                    saved += 1
                    consecutiveFailures = 0
                case false:
                    consecutiveFailures += 1
                    if consecutiveFailures >= failuresAllowed { return }
                }
                self.coverSync = (saved, missing.count)
                // Pace sequential requests so Q2's single thumbnail worker doesn't hit thumbWait and OOM.
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        box.onExpire = { [weak self] in
            self?.coverSyncTask?.cancel()
        }
    }

    private static func fetchAndSaveCover(path: String, size: Int, client: DeckClient) async -> Bool? {
        if DeckLibraryCache.hasThumbnail(path, for: client.link) { return true }
        for attempt in 0..<2 {
            guard !Task.isCancelled else { return false }
            do {
                let data = try await client.artwork(path, size: size)
                if UIImage(data: data) != nil {
                    DeckLibraryCache.saveCover(data, path: path, size: size, for: client.link)
                }
                return true
            } catch DeckError.missing {
                return nil
            } catch is CancellationError {
                return false
            } catch {
                if attempt == 0 {
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        }
        return false
    }

    func rescanLibrary() {
        guard let client, scanTask == nil else { return }
        let id = UUID()
        scanID = id
        scanMessage = nil
        scanStatus = nil
        scanTask = Task {
            defer {
                if scanID == id {
                    scanTask = nil
                    scanStatus = nil
                }
            }
            do {
                try await client.rescanLibrary()
                let deadline = ContinuousClock.now.advanced(by: .seconds(300))
                repeat {
                    try await Task.sleep(for: .seconds(1))
                    let info = try await client.info()
                    try Task.checkCancellation()
                    guard scanID == id else { return }
                    scanStatus = info.library
                    if info.library?.state != "scanning" {
                        libraryRevision = UUID()
                        scanMessage = "Card scan complete."
                        return
                    }
                } while ContinuousClock.now < deadline
                scanMessage = "The Q2 is still scanning. Refresh Library when it finishes."
            } catch {
                guard !Task.isCancelled, scanID == id else { return }
                scanMessage = error.localizedDescription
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
        async let captions: Void = loadLyrics(for: track, from: client, generation: generation)
        if let path = track.art {
            if let data = DeckLibraryCache.cover(path, size: DeckLibraryCache.thumbnailSize, for: client.link, offline: false),
               let cachedCover = UIImage(data: data) {
                cover = cachedCover
                activityArtwork = DeckLiveActivity.artworkThumbnail(cachedCover)
            } else {
                let data = try? await client.artwork(path, size: DeckLibraryCache.thumbnailSize)
                if !Task.isCancelled, mediaID == generation {
                    let image = data.flatMap { UIImage(data: $0) }
                    if let data, image != nil {
                        DeckLibraryCache.saveCover(data, path: path, size: DeckLibraryCache.thumbnailSize, for: client.link)
                    }
                    cover = image
                    activityArtwork = DeckLiveActivity.artworkThumbnail(image)
                }
            }
        }
        await captions
    }

    private func loadLyrics(for track: DeckTrack, from client: DeckClient, generation: UUID) async {
        guard let id = track.id, !id.isEmpty else { return }
        var card: DeckLyrics?
        do {
            card = try await client.lyrics(for: id)
        } catch {
            guard !Task.isCancelled, mediaID == generation else { return }
            guard case DeckError.missing = error else {
                lyricsError = "Lyrics couldn't be loaded."
                return
            }
        }
        guard !Task.isCancelled, mediaID == generation else { return }
        if let card, !card.lines.isEmpty {
            LyricsStore.saveCard(card, trackID: id)  // for SyncLink, away from Wi-Fi
            lyrics = card
            return
        }
        // none on the card: LRCLIB's, when Online Lyrics is on
        let seconds = (playback?.lenMs ?? 0) / 1000
        if let online = await OnlineLyrics.lyrics(title: track.title, artist: track.artist, album: track.album,
                                                  seconds: seconds),
           !online.lines.isEmpty {
            guard !Task.isCancelled, mediaID == generation else { return }
            lyricsSource = .lrclib
            lyrics = online
            return
        }
        guard !Task.isCancelled, mediaID == generation else { return }
        lyrics = DeckLyrics(synced: false, lines: [])
    }

    func send(_ command: DeckCommand) async {
        guard let client else { return }
        do { try await client.command(command) }
        catch is CancellationError {}
        catch {
            if self.link == client.link { commandIssue = error.localizedDescription }
        }
    }

    func canPlay(_ track: DeckLibrary.Track) -> Bool {
        online || (syncLink.connected && syncLink.playRequest == nil && track.cardPath != nil)
    }

    func play(_ track: DeckLibrary.Track, wifiCommand: DeckCommand) async {
        if syncLink.connected, let path = track.cardPath {
            syncLink.play(path: path, title: track.t)
        } else {
            await send(wifiCommand)
        }
    }

    static let queueLimit = 5_000

    func playSongs(_ tracks: [DeckLibrary.Track], startingAt index: Int = 0) async {
        guard tracks.indices.contains(index) else { return }
        let first = min(index, max(0, tracks.count - Self.queueLimit))
        let ids = tracks.dropFirst(first).prefix(Self.queueLimit).map(\.id)
        await play(tracks[index], wifiCommand: DeckCommand(op: "play", tracks: ids, start: index - first))
    }

    /// A song of an artist's (their page's Songs): on Wi-Fi Deck queues the artist's songs; over SyncLink,
    /// which plays a list the Q2 makes, it plays the song's album from that song, so play goes on after
    /// it (#12).
    func playArtistSong(_ tracks: [DeckLibrary.Track], startingAt index: Int, library: DeckLibrary) async {
        guard tracks.indices.contains(index) else { return }
        let track = tracks[index]
        if syncLink.connected, library.albums.indices.contains(track.al) {
            let albumTracks = library.tracks.filter { $0.al == track.al }
            if let at = albumTracks.firstIndex(where: { $0.id == track.id }) {
                return await playAlbum(library.albums[track.al], tracks: albumTracks, startingAt: at)
            }
        }
        await playSongs(tracks, startingAt: index)
    }

    /// An artist page's Play: on Wi-Fi Deck queues their songs in the library's order; over SyncLink the
    /// Q2 plays every song whose artist tag names them (q2Name), in its own order, or, when it starts none (it
    /// knows the artist by another name), the first song's album (#12).
    func playArtist(_ artist: DeckLibrary.Artist, tracks: [DeckLibrary.Track], library: DeckLibrary) async {
        guard syncLink.connected, tracks.first?.cardPath != nil else { return await playSongs(tracks) }
        let album: @MainActor () -> Void = { [weak self] in
            Task { await self?.playArtistSong(tracks, startingAt: 0, library: library) }
        }
        let name = library.q2Name(of: artist)
        syncLink.playArtist(name) { [weak self] in
            guard let self, name.contains("%") else { return album() }
            self.syncLink.playArtist(artist.name, fallback: album)  // a Q2 that takes no wildcards
        }
    }

    /// A song of a folder (Library → Folders): over SyncLink the Q2 plays the folder as its own Folder
    /// page does, the folder its queue (#17); on Wi-Fi Deck queues the folder's songs.
    func playFolder(_ tracks: [DeckLibrary.Track], startingAt index: Int) async {
        guard tracks.indices.contains(index) else { return }
        if syncLink.connected, let path = tracks[index].cardPath {
            syncLink.playFolder(path: path, title: tracks[index].t)
        } else {
            await playSongs(tracks, startingAt: index)
        }
    }

    func playAlbum(_ album: DeckLibrary.Album, tracks: [DeckLibrary.Track], startingAt index: Int) async {
        guard tracks.indices.contains(index) else { return }
        let track = tracks[index]
        if syncLink.connected, let path = track.cardPath {
            syncLink.playAlbum(path: path, title: album.title, paths: Set(tracks.compactMap(\.cardPath)))
        } else {
            await playSongs(tracks, startingAt: index)
        }
    }
}

@MainActor
final class BackgroundTaskBox {
    private var id = UIBackgroundTaskIdentifier.invalid
    private(set) var expired = false
    var onExpire: (() -> Void)?

    init(name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.expired = true
                self.onExpire?()
                self.end()
            }
        }
    }

    func end() {
        guard id != .invalid else { return }
        let ended = id
        id = .invalid
        UIApplication.shared.endBackgroundTask(ended)
    }
}
