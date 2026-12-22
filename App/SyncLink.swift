// SPDX-License-Identifier: GPL-3.0-only
import CoreBluetooth
import Foundation
import Observation
import os

private let syncLinkLog = Logger(subsystem: "me.suryajs.eqstudio", category: "SyncLink")

/// Shanling Q2's built-in SyncLink BLE service. Deck's cached paths identify
/// the files, and the Q2's player owns the audio and playback state.
@MainActor @Observable
final class SyncLinkRemote: NSObject {
    struct Device: Identifiable {
        let id: UUID
        let name: String
    }

    private enum TrackLookup {
        case song(query: String, fallback: String?)
        case album(title: String, paths: Set<String>)
        /// The Q2's own listing of the song's folder, a page from offset; title for the song search
        /// it falls back to.
        case folder(directory: String, title: String, offset: Int)
    }

    private(set) var devices: [Device] = []
    private(set) var status = "Bluetooth disconnected"
    private(set) var scanning = false
    private(set) var connected = false
    private(set) var trackPath: String?
    private(set) var trackTitle: String?
    private(set) var trackArtist: String?
    private(set) var elapsedSeconds = 0
    private(set) var durationSeconds = 0
    private(set) var isPlaying = false
    private(set) var volume = 0
    private(set) var maxVolume = 100
    private(set) var hasVolume = false
    /// The playing song in the Q2's Favourites (its song info's field 19; SetFavor's notice) (#18)
    private(set) var isFavourite: Bool?
    /// The Q2's Play Mode (GetPlayMode 0x01, SetPlayMode 0x03), as a Q2 played Next under each: 0 and 3
    /// in order (3 stops at the end), 1 repeat one, 2 shuffle, 4 repeat all (#18)
    private(set) var playMode: Int?
    /// Where the queue is, and its size (the 0x25 notice)
    private(set) var queuePosition: Int?
    private(set) var queueCount: Int?
    private(set) var playRequest: String?
    private(set) var playError: String?

    private static let service = CBUUID(string: "D33C")
    private static let notify = CBUUID(string: "D351")
    private static let write = CBUUID(string: "D353")
    private static let lastDeviceIDKey = "deck.synclink.lastDeviceID"
    private static let lastDeviceNameKey = "deck.synclink.lastDeviceName"
    private static let manualDisconnectKey = "deck.synclink.disconnected"
    private static let restoreIdentifier = "me.suryajs.eqstudio.synclink"

    private(set) var lastDeviceName: String? = UserDefaults.standard.string(forKey: "deck.synclink.lastDeviceName")
    var canReconnectLast: Bool { !connected && !scanning && savedDeviceUUID != nil }
    var canAutoReconnect: Bool {
        canReconnectLast && peripheral == nil && pendingReconnectID == nil
            && !UserDefaults.standard.bool(forKey: Self.manualDisconnectKey)
    }
    var isAttemptingAutoReconnect: Bool { !connected && silentReconnect }

    @ObservationIgnored private var silentReconnect = false
    /// Wi-Fi came back while a quiet reconnect was still setting the link up: finish the setup, then
    /// leave. The Q2's own Bluetooth server (libSL) crashes, and the Q2 restarts, when a link is dropped
    /// halfway through its setup.
    @ObservationIgnored private var leaveWhenReady = false

    @ObservationIgnored private var manager: CBCentralManager?
    @ObservationIgnored private var discovered: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var writer: CBCharacteristic?
    @ObservationIgnored private var discoveryTimeout: Task<Void, Never>?
    @ObservationIgnored private var playTimeout: Task<Void, Never>?
    /// How long a play request may take. A Q2 left alone for half a minute confirmed one after 4.4 s,
    /// else in under 1 s; a song is looked up first, in the same wait.
    private static let playWait = Duration.seconds(10)
    @ObservationIgnored private var statusRefresh: Task<Void, Never>?
    @ObservationIgnored private var lastVolumeSet: (target: Int, at: ContinuousClock.Instant)?
    @ObservationIgnored private var pendingReconnectID: UUID?
    @ObservationIgnored var onPlaybackChange: (() -> Void)?
    @ObservationIgnored private var sequence: UInt32 = 99
    @ObservationIgnored private var statusStamp: UInt32?
    @ObservationIgnored private var trackSearch: (stamp: UInt32, lookup: TrackLookup)?
    /// Requests waiting for their reply (ask), by stamp
    @ObservationIgnored private var replies: [UInt32: CheckedContinuation<[UInt8]?, Never>] = [:]
    /// A playlist's songs (paths, in order) to the Q2's id for it, as found (q2Playlist)
    @ObservationIgnored private var playlistIDs: [String: Int] = [:]
    /// An artist's songs asked for (playArtist): what to do if the Q2 starts none
    @ObservationIgnored private var artistPlay: (@MainActor () -> Void)?
    @ObservationIgnored private var incoming: [UInt8] = []
    @ObservationIgnored private var outgoing = SyncLinkWrites(canConfirm: false)

    private var savedDeviceUUID: UUID? {
        UserDefaults.standard.string(forKey: Self.lastDeviceIDKey).flatMap(UUID.init(uuidString:))
    }

    override init() {
        super.init()
        if savedDeviceUUID != nil {
            ensureManager()
        }
    }

    @discardableResult
    private func ensureManager() -> CBCentralManager {
        if let manager { return manager }
        let created = CBCentralManager(delegate: self, queue: nil,
                                       options: [CBCentralManagerOptionRestoreIdentifierKey: Self.restoreIdentifier])
        manager = created
        return created
    }

    func scan() {
        UserDefaults.standard.set(false, forKey: Self.manualDisconnectKey)
        disconnect()
        devices.removeAll()
        discovered.removeAll()
        pendingReconnectID = nil
        scanning = true
        status = "Looking for a nearby Q2…"
        beginScan(ensureManager())
    }

    func reconnectLastDevice() {
        guard let uuid = savedDeviceUUID, !connected else { return }
        UserDefaults.standard.set(false, forKey: Self.manualDisconnectKey)
        disconnect()
        pendingReconnectID = uuid
        status = "Reconnecting to \(lastDeviceName ?? "Q2")…"
        beginReconnect(ensureManager(), uuid: uuid)
    }

    func autoReconnectIfNeeded() {
        guard let uuid = savedDeviceUUID, !connected, canAutoReconnect else { return }
        disconnect()
        silentReconnect = true
        pendingReconnectID = uuid
        status = "Checking Bluetooth for \(lastDeviceName ?? "saved Q2")…"
        let central = ensureManager()
        if central.state == .poweredOn {
            beginReconnect(central, uuid: uuid)
        }
    }

    func cancelPendingAutoConnect() {
        guard !connected, silentReconnect else { return }
        // a link that's up is mid-setup: dropping it now takes the Q2 down
        if peripheral?.state == .connected {
            leaveWhenReady = true
            return
        }
        disconnect()
    }

    /// The setup is done on both sides: leave a moment later, quietly.
    private func leaveAfterSetup() {
        leaveWhenReady = false
        discoveryTimeout?.cancel()
        let link = peripheral
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, self.peripheral === link, !self.connected else { return }
            self.disconnect()
        }
    }

    func connect(to device: Device) {
        guard let manager, let selected = discovered[device.id], peripheral == nil else { return }
        UserDefaults.standard.set(false, forKey: Self.manualDisconnectKey)
        silentReconnect = false
        manager.stopScan()
        scanning = false
        pendingReconnectID = nil
        rememberDevice(id: device.id, name: device.name)
        connect(peripheral: selected, via: manager, name: device.name)
    }

    private func connect(peripheral selected: CBPeripheral, via manager: CBCentralManager,
                         name: String, waitForAvailability: Bool = false) {
        peripheral = selected
        selected.delegate = self
        status = waitForAvailability ? "Waiting for \(name) over Bluetooth…" : "Connecting to \(name)…"
        manager.connect(selected)
        if !waitForAvailability {
            setTimeout("Couldn't connect. Check that SyncLink is set to Bluetooth on your Q2.")
        }
    }

    private func rememberDevice(id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(id.uuidString, forKey: Self.lastDeviceIDKey)
        if !trimmed.isEmpty {
            UserDefaults.standard.set(trimmed, forKey: Self.lastDeviceNameKey)
            lastDeviceName = trimmed
        }
    }

    func disconnect(byUser: Bool = false) {
        if byUser {
            UserDefaults.standard.set(true, forKey: Self.manualDisconnectKey)
        }
        let wasConnected = connected
        for waiting in replies.values { waiting.resume(returning: nil) }
        replies.removeAll()
        playlistIDs.removeAll()
        silentReconnect = false
        leaveWhenReady = false
        discoveryTimeout?.cancel()
        playTimeout?.cancel()
        statusRefresh?.cancel()
        pendingReconnectID = nil
        manager?.stopScan()
        if let peripheral { manager?.cancelPeripheralConnection(peripheral) }
        peripheral = nil
        writer = nil
        scanning = false
        connected = false
        trackPath = nil
        trackTitle = nil
        trackArtist = nil
        elapsedSeconds = 0
        durationSeconds = 0
        isPlaying = false
        isFavourite = nil
        playMode = nil
        queuePosition = nil
        queueCount = nil
        volume = 0
        maxVolume = 100
        hasVolume = false
        lastVolumeSet = nil
        playRequest = nil
        playError = nil
        trackSearch = nil
        statusStamp = nil
        incoming.removeAll()
        outgoing.reset()
        status = "Bluetooth disconnected"
        if wasConnected { onPlaybackChange?() }
    }

    func play(path: String, title: String) {
        let filename = URL(filePath: path).deletingPathExtension().lastPathComponent
        let query = title.trimmingCharacters(in: .whitespacesAndNewlines)
        play(path: path, using: .song(query: query.isEmpty ? filename : query,
                                    fallback: query.isEmpty || query == filename ? nil : filename))
    }

    func playAlbum(path: String, title: String, paths: Set<String>) {
        play(path: path, using: .album(title: title, paths: paths))
    }

    /// A request whose reply carries its stamp (a kind-2 list): the reply's payload, or nil when none
    /// came within seconds or the link went.
    private func ask(_ command: UInt8, kind: UInt8, payload: [UInt8], seconds: Double = 4) async -> [UInt8]? {
        guard connected else { return nil }
        let stamp = send(command, kind: kind, payload: payload)
        return await withCheckedContinuation { waiting in
            replies[stamp] = waiting
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                self?.replies.removeValue(forKey: stamp)?.resume(returning: nil)
            }
        }
    }

    /// The Q2's id for the playlist whose songs are paths, in that order: its playlists are listed by id
    /// (0, 1, 2…, an empty answer past the last) with GetPlaylistSong (0x2d), and the one with the same
    /// count and the same first songs is it. nil: none, or the Q2 didn't answer.
    private func q2Playlist(matching paths: [String]) async -> Int? {
        let key = paths.joined(separator: "\n")
        if let known = playlistIDs[key] { return known }
        for id in 0..<64 {
            // its size and first songs are enough to tell it: a small answer over Bluetooth, light on the Q2
            guard let reply = await ask(0x2d, kind: 2, payload: SyncLinkPlaylist.songs(id: id, count: min(paths.count, 10)),
                                        seconds: 6)
            else {
                syncLinkLog.error("playlist \(id, privacy: .public): no answer")
                return nil
            }
            guard let page = SyncLinkPlaylist.page(reply) else { return nil }  // past the last playlist
            if page.total == paths.count, page.paths == Array(paths.prefix(page.paths.count)) {
                playlistIDs[key] = id
                return id
            }
        }
        return nil
    }

    /// A playlist's song as the Q2's Playlists page plays it, the playlist its queue (a play request of
    /// type 15 with the Q2's id for it): paths are the playlist's songs in order, and the one at index
    /// plays. fallback runs when the Q2 has no such playlist (#14).
    func playPlaylist(paths: [String], at index: Int, fallback: @escaping @MainActor () -> Void) {
        guard connected, playRequest == nil, trackSearch == nil, paths.indices.contains(index),
              paths[index].hasPrefix("/mnt/mmc/") else { return fallback() }
        let path = paths[index]
        playRequest = path
        playError = nil
        Task { [weak self] in
            guard let self else { return }
            guard let id = await self.q2Playlist(matching: paths), self.playRequest == path else {
                if self.playRequest == path { self.playRequest = nil }
                return fallback()
            }
            self.send(0x18, payload: SyncLinkPlaylist.play(index: index, id: id))
            self.playTimeout?.cancel()
            self.playTimeout = Task { [weak self] in
                try? await Task.sleep(for: Self.playWait)
                guard !Task.isCancelled, let self, self.playRequest == path else { return }
                self.failPlay("The Q2 didn't confirm the track. Refresh the saved library over Wi-Fi if files have changed.")
            }
        }
    }

    /// Every song the Q2 files under artist, in the Q2's own order (a play request of type 9, the
    /// artist in its keyword, from the first): the artist page's Play (#12). For an artist it doesn't
    /// know the Q2 sends a notice (0x1a, "File Not Found"), and fallback runs then, or after playWait with
    /// neither that nor a new queue.
    func playArtist(_ artist: String, fallback: @escaping @MainActor () -> Void) {
        let name = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard connected, playRequest == nil, artistPlay == nil, !name.isEmpty else { return fallback() }
        artistPlay = fallback
        playError = nil
        send(0x18, payload: SyncLinkArtist.play(name))
        playTimeout?.cancel()
        playTimeout = Task { [weak self] in
            try? await Task.sleep(for: Self.playWait)
            guard !Task.isCancelled, let self, let fallback = self.artistPlay else { return }
            self.artistPlay = nil
            fallback()
        }
    }

    /// The song as the Q2's own Folder page plays it: the whole folder is the queue. The Q2 is asked
    /// for its listing of the folder (BrowsePath) to find the song's place in it, then plays it as a
    /// folder song (SyncLinkFolder). A Q2 that lists nothing gets the song search instead.
    func playFolder(path: String, title: String) {
        guard let slash = path.lastIndex(of: "/"), slash > path.startIndex else { return play(path: path, title: title) }
        play(path: path, using: .folder(directory: String(path[..<slash]), title: title, offset: 0))
    }

    private func play(path: String, using lookup: TrackLookup) {
        guard connected, playRequest == nil, path.hasPrefix("/mnt/mmc/"), path.utf8.count <= 4_096 else { return }
        playTimeout?.cancel()
        playRequest = path
        playError = nil
        searchForTrack(lookup)
        playTimeout = Task { [weak self] in
            try? await Task.sleep(for: Self.playWait)
            guard !Task.isCancelled, let self, self.playRequest == path else { return }
            self.failPlay("The Q2 didn't confirm the track. Refresh the saved library over Wi-Fi if files have changed.")
        }
    }

    private func searchForTrack(_ lookup: TrackLookup) {
        let stamp: UInt32
        switch lookup {
        case let .song(query, _):
            stamp = send(0x80, kind: 6, payload: SyncLinkMessage.string(1, query) + SyncLinkMessage.number(4, 50))
        case let .album(title, _):
            stamp = send(0x21, kind: 2, payload: SyncLinkMessage.number(2, 50) + SyncLinkMessage.string(3, title))
        case let .folder(directory, _, offset):
            stamp = send(0x03, kind: 2, payload: SyncLinkFolder.browse(directory, offset: offset))
        }
        trackSearch = (stamp, lookup)
    }

    private func finishSearch(stamp: UInt32, command: UInt8, payload: [UInt8]) {
        guard let trackSearch, trackSearch.stamp == stamp, let path = playRequest else { return }
        if case let .folder(directory, title, offset) = trackSearch.lookup {
            guard command == 0x04 else { return }
            switch SyncLinkFolder.step(payload, path: path, offset: offset) {
            case let .play(index):
                self.trackSearch = nil
                send(0x18, payload: SyncLinkFolder.play(path, index: index))
            case let .next(offset):
                searchForTrack(.folder(directory: directory, title: title, offset: offset))
            case .missing:
                // not listed (an older Q2, a folder it can't read): the song search, as before
                let filename = URL(filePath: path).deletingPathExtension().lastPathComponent
                let query = title.trimmingCharacters(in: .whitespacesAndNewlines)
                searchForTrack(.song(query: query.isEmpty ? filename : query,
                                     fallback: query.isEmpty || query == filename ? nil : filename))
            }
            return
        }
        let songs: [[UInt8]]
        switch trackSearch.lookup {
        case .song:
            guard command == 0x81 else { return }
            songs = SyncLinkMessage.repeatedBytes(5, in: payload)
        case .folder:
            return
        case let .album(_, paths):
            guard command == 0x22 else { return }
            songs = SyncLinkMessage.repeatedBytes(2, in: payload)
            if SyncLinkAlbum.place(of: path, in: payload, album: paths) == nil {
                // one name for two albums (or one Deck makes two of, by its album artists), or more songs
                // than the Q2 lists: the song from its folder, whose songs follow it
                return searchForTrack(.folder(directory: String(path[..<(path.lastIndex(of: "/") ?? path.endIndex)]),
                                              title: "", offset: 0))
            }
        }
        guard let index = songs.firstIndex(where: { SyncLinkMessage.text(3, in: $0) == path }) else {
            if case let .song(_, fallback?) = trackSearch.lookup {
                searchForTrack(.song(query: fallback, fallback: nil))
            } else {
                failPlay("This track isn't in the Q2's music index. Scan the card on the Q2 and try again.")
            }
            return
        }
        // The firmware selects by index within its own search results. The SD path verifies the match.
        self.trackSearch = nil
        switch trackSearch.lookup {
        case let .song(query, _):
            send(0x18, payload: SyncLinkSearch.play(query, index: index))
        case let .album(title, _):
            send(0x18, payload: SyncLinkAlbum.play(SyncLinkMessage.text(6, in: songs[index]) ?? title, index: index))
        case .folder:
            return
        }
    }

    func clearPlayError() { playError = nil }

    private func failPlay(_ message: String) {
        playTimeout?.cancel()
        trackSearch = nil
        playRequest = nil
        playError = message
    }

    @discardableResult
    func togglePlayback() -> Task<Void, Never>? {
        guard connected else { return nil }
        send(0x13, payload: isPlaying ? SyncLinkMessage.number(1, 5) : [])
        return scheduleStatusRefresh(includeTrack: false)
    }

    @discardableResult
    func skip(forward: Bool) -> Task<Void, Never>? {
        guard connected else { return nil }
        send(0x13, payload: SyncLinkMessage.number(1, forward ? 1 : 2))
        return scheduleStatusRefresh(includeTrack: true)
    }

    /// Seek to a position in seconds (PlaySeekReq, 0x16: field 1 the seconds; a Q2 took 60 and played
    /// on from 1:00). Kept inside the song: past its end the Q2 goes to the next one (#14).
    @discardableResult
    func seek(to seconds: Int) -> Task<Void, Never>? {
        guard connected, durationSeconds > 0 else { return nil }
        let at = min(max(0, seconds), max(0, durationSeconds - 1))
        elapsedSeconds = at
        send(0x16, payload: SyncLinkMessage.number(1, UInt64(at)))
        return scheduleStatusRefresh(includeTrack: false)
    }

    /// The playing song into or out of the Q2's Favourites: SetFavor (0x12, kind 5) toggles it, and the
    /// Q2's notice (0x13) says which it is now (#18).
    func toggleFavourite() {
        guard connected, trackPath != nil else { return }
        isFavourite = !(isFavourite ?? false)
        send(0x12, kind: 5, payload: SyncLinkMessage.number(1, 1))
    }

    /// The Q2's Play Mode (0 to 4, as playMode says) (#18).
    func setPlayMode(_ mode: Int) {
        guard connected, (0...4).contains(mode) else { return }
        playMode = mode
        send(0x03, payload: SyncLinkMessage.number(1, UInt64(mode)))
    }

    struct QueueItem: Identifiable, Equatable {
        let index: Int
        let path: String
        let title: String
        let artist: String
        var id: Int { index }
    }

    /// count songs of the Q2's queue from from (GetPlayQueue, 0x21: field 1 the first, 2 how many; its
    /// answer has 1 the queue's size and 2 each song: 2 its file, 3 its path, 4 title, 5 artist) (#18).
    func queue(from: Int, count: Int) async -> (total: Int, items: [QueueItem])? {
        let first = max(0, from)
        guard let reply = await ask(0x21, kind: 3, payload: SyncLinkMessage.number(1, UInt64(first))
                                        + SyncLinkMessage.number(2, UInt64(max(1, count))), seconds: 6) else { return nil }
        let songs = SyncLinkMessage.repeatedBytes(2, in: reply)
        let items = songs.enumerated().compactMap { offset, song -> QueueItem? in
            guard let path = SyncLinkMessage.text(3, in: song) else { return nil }
            let file = SyncLinkMessage.text(2, in: song) ?? URL(filePath: path).lastPathComponent
            return QueueItem(index: first + offset, path: path,
                             title: SyncLinkMessage.text(4, in: song).flatMap { $0.isEmpty ? nil : $0 } ?? file,
                             artist: SyncLinkMessage.text(5, in: song) ?? "")
        }
        return (Int(SyncLinkMessage.integer(1, in: reply) ?? UInt64(items.count)), items)
    }

    func setVolume(_ value: Int) {
        guard connected, hasVolume, maxVolume > 0 else { return }
        let clamped = min(maxVolume, max(0, value))
        volume = clamped
        lastVolumeSet = (clamped, .now)
        let info = SyncLinkMessage.number(1, UInt64(maxVolume))
            + SyncLinkMessage.number(2, UInt64(clamped))
        send(0x08, payload: SyncLinkMessage.blob(1, info))
    }

    @discardableResult
    private func scheduleStatusRefresh(includeTrack: Bool) -> Task<Void, Never> {
        statusRefresh?.cancel()
        let refresh = Task<Void, Never> { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self, connected else { return }
            if includeTrack { _ = send(0x0b) }
            statusStamp = send(0x23)
        }
        statusRefresh = refresh
        return refresh
    }

    private func beginScan(_ manager: CBCentralManager) {
        switch manager.state {
        case .poweredOn:
            manager.scanForPeripherals(withServices: [Self.service])
            setTimeout("No Q2 found. Check that SyncLink is set to Bluetooth on your Q2.")
        case .poweredOff: fail("Turn on Bluetooth to connect to your Q2.")
        case .unauthorized: fail("Allow Bluetooth for Q2 Studio in iPhone Settings.")
        case .unsupported: fail("Bluetooth isn't available on this device.")
        default: break
        }
    }

    private func beginReconnect(_ manager: CBCentralManager, uuid: UUID) {
        switch manager.state {
        case .poweredOn:
            if let known = manager.retrievePeripherals(withIdentifiers: [uuid]).first {
                pendingReconnectID = nil
                connect(peripheral: known, via: manager, name: known.name ?? lastDeviceName ?? "Q2",
                        waitForAvailability: silentReconnect)
            } else {
                pendingReconnectID = nil
                scanning = true
                manager.scanForPeripherals(withServices: [Self.service])
                setTimeout("Couldn't find \(lastDeviceName ?? "your Q2"). Check that SyncLink is set to Bluetooth.")
            }
        case .poweredOff: fail("Turn on Bluetooth to connect to your Q2.")
        case .unauthorized: fail("Allow Bluetooth for Q2 Studio in iPhone Settings.")
        case .unsupported: fail("Bluetooth isn't available on this device.")
        default: break
        }
    }

    private func setTimeout(_ message: String) {
        discoveryTimeout?.cancel()
        let isSilent = silentReconnect
        discoveryTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(isSilent ? 10 : 12))
            guard !Task.isCancelled, let self, !self.connected else { return }
            if isSilent {
                self.disconnect()
            } else if self.scanning && !self.devices.isEmpty {
                self.manager?.stopScan()
                self.scanning = false
                self.status = "Choose your Q2."
            } else {
                self.fail(message)
            }
        }
    }

    private func fail(_ message: String) {
        disconnect()
        status = message
    }

    @discardableResult
    private func send(_ command: UInt8, kind: UInt8 = 3, payload: [UInt8] = []) -> UInt32 {
        sequence = (sequence + 1) & 0x00ff_ffff
        let stamp = sequence | 0x4000_0000
        let frame = SyncLinkMessage.frame(sequence: sequence, command: command, kind: kind, payload: payload)
        guard let peripheral else { return stamp }
        let length = min(180, peripheral.maximumWriteValueLength(for: .withoutResponse))
        guard length > 0 else { return stamp }
        let writes = SyncLinkMessage.writes(frame, limit: length)
        if connected { outgoing.confirmWhenIdle() }
        outgoing.add(writes)
        flush()
        // what went out, for a message the Q2 doesn't answer (#22): waiting is the writes iOS hasn't taken yet
        syncLinkLog.notice("sent \(command, privacy: .public)/\(kind, privacy: .public): \(frame.count, privacy: .public) bytes in \(writes.count, privacy: .public), waiting \(self.outgoing.waiting, privacy: .public)")
        return stamp
    }

    private func flush() {
        guard let peripheral, let writer else { return }
        while let piece = outgoing.next(canSendWithoutResponse: peripheral.canSendWriteWithoutResponse) {
            peripheral.writeValue(piece, for: writer, type: outgoing.type)
        }
    }

    private func receive(_ data: Data) {
        let before = (connected, isPlaying, trackPath, trackTitle, trackArtist)
        let beforeElapsed = elapsedSeconds
        let beforeDuration = durationSeconds
        defer {
            let timingJumped = durationSeconds != beforeDuration || abs(elapsedSeconds - beforeElapsed) >= 3
            if before != (connected, isPlaying, trackPath, trackTitle, trackArtist) || timingJumped {
                onPlaybackChange?()
            }
        }
        incoming.append(contentsOf: data)
        while incoming.count >= 12 {
            let count = SyncLinkMessage.word(incoming, at: 8)
            guard count <= 64 * 1_024 else {
                fail("The Q2 sent an unsupported SyncLink message.")
                return
            }
            let end = 12 + Int(count)
            guard incoming.count >= end else { return }
            let (command, kind) = (incoming[4], incoming[5])
            let stamp = SyncLinkMessage.word(incoming, at: 0)
            let payload = Array(incoming[12..<end])
            incoming.removeFirst(end)
            if let waiting = replies.removeValue(forKey: stamp) {  // a reply ask() waits for
                waiting.resume(returning: payload)
                continue
            }
            if command == 0x02, kind == 1, !connected, leaveWhenReady {
                leaveAfterSetup()
            } else if command == 0x02, kind == 1, !connected {
                discoveryTimeout?.cancel()
                silentReconnect = false
                connected = true
                status = "Connected via Bluetooth"
                send(0x06)
                send(0x0b)
                send(0x01)  // the Play Mode
                statusStamp = send(0x23)
            } else if (command == 0x81 && kind == 6) || (command == 0x22 && kind == 2) || (command == 0x04 && kind == 2) {
                finishSearch(stamp: stamp, command: command, payload: payload)
            } else if command == 0x0c || command == 0x0d {
                if let song = SyncLinkMessage.bytes(1, in: payload), let path = SyncLinkMessage.text(3, in: song) {
                    if trackPath != path {
                        elapsedSeconds = 0
                        durationSeconds = 0
                    }
                    trackPath = path
                    isFavourite = SyncLinkMessage.integer(19, in: song) == 1
                    trackTitle = SyncLinkMessage.text(4, in: song)
                    trackArtist = SyncLinkMessage.text(5, in: song)
                    if trackSearch == nil, playRequest == path {
                        playTimeout?.cancel()
                        playRequest = nil
                        isPlaying = true
                    }
                }
            } else if command == 0x0e, kind == 3 {
                let elapsed = Int(clamping: SyncLinkMessage.integer(1, in: payload) ?? 0)
                if elapsedSeconds != elapsed { elapsedSeconds = elapsed }
                if let length = SyncLinkMessage.integer(2, in: payload) {
                    let duration = Int(clamping: length)
                    if durationSeconds != duration { durationSeconds = duration }
                }
            } else if command == 0x13, kind == 5 {  // SetFavor's notice: the playing song's heart now
                isFavourite = SyncLinkMessage.integer(1, in: payload) == 1
            } else if command == 0x02, kind == 3 {  // the Play Mode (asked, or set from here)
                playMode = Int(SyncLinkMessage.integer(1, in: payload) ?? 0)
            } else if kind == 3 && (command == 0x25 || (command == 0x24 && stamp == statusStamp)) {
                if command == 0x24 { statusStamp = nil }
                if command == 0x25 {
                    queuePosition = Int(SyncLinkMessage.integer(2, in: payload) ?? 0)  // 0 is left out
                    if let count = SyncLinkMessage.integer(3, in: payload) { queueCount = Int(count) }
                }
                // a new queue (its size, field 3) after an artist's songs were asked for: they play
                if command == 0x25, artistPlay != nil, SyncLinkMessage.integer(3, in: payload) != nil {
                    artistPlay = nil
                    playTimeout?.cancel()
                }
                // SyncLink omits field 1 for the default (playing) state.
                isPlaying = (SyncLinkMessage.integer(1, in: payload) ?? 0) == 0
            } else if (command == 0x07 && kind == 3) || (command == 0x0a && (kind == 3 || kind == 0x40)) {
                if let info = SyncLinkMessage.bytes(1, in: payload) {
                    let parsedMax = Int(SyncLinkMessage.integer(1, in: info) ?? UInt64(maxVolume > 0 ? maxVolume : 100))
                    let parsedVol = Int(SyncLinkMessage.integer(2, in: info) ?? 0)
                    if parsedMax > 0 {
                        maxVolume = parsedMax
                        let nextVol = min(parsedMax, max(0, parsedVol))
                        if let pending = lastVolumeSet,
                           ContinuousClock.now - pending.at < .milliseconds(450),
                           nextVol != pending.target {
                            // Wait for Q2 to finish applying the latest volume change.
                        } else {
                            volume = nextVol
                            if nextVol == lastVolumeSet?.target { lastVolumeSet = nil }
                        }
                        hasVolume = true
                    }
                }
            } else if command == 0x19 {
                send(0x0b)
            } else if command == 0x1a, kind == 5, let fallback = artistPlay {
                // the Q2's notice ("File Not Found") for an artist it doesn't know: the fallback now
                artistPlay = nil
                playTimeout?.cancel()
                fallback()
            }
        }
    }
}

extension SyncLinkRemote: @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if let uuid = pendingReconnectID {
            beginReconnect(central, uuid: uuid)
        } else if scanning {
            beginScan(central)
        } else if central.state != .poweredOn, peripheral != nil {
            fail("Bluetooth disconnected.")
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard let peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral],
              let restored = peripherals.first else { return }
        peripheral = restored
        restored.delegate = self
        if restored.state == .connected {
            restored.discoverServices([Self.service])
        } else if restored.state == .connecting {
            status = "Connecting to \(restored.name ?? lastDeviceName ?? "Q2")…"
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard scanning, discovered[peripheral.identifier] == nil else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        guard name.localizedCaseInsensitiveContains("Q2") else { return }
        discovered[peripheral.identifier] = peripheral
        devices.append(Device(id: peripheral.identifier, name: name))
        if let saved = savedDeviceUUID, peripheral.identifier == saved, self.peripheral == nil {
            central.stopScan()
            scanning = false
            rememberDevice(id: peripheral.identifier, name: name)
            connect(peripheral: peripheral, via: central, name: name)
        } else {
            status = "Choose your Q2."
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard self.peripheral === peripheral else { return }
        guard silentReconnect else {
            peripheral.discoverServices([Self.service])
            return
        }
        // a quiet reconnect connects the moment the Q2 is seen, which after a restart can be before its
        // player is ready for SyncLink: give it a moment first
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.peripheral === peripheral, peripheral.state == .connected else { return }
            peripheral.discoverServices([Self.service])
        }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        fail(error?.localizedDescription ?? "Couldn't connect to the Q2.")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        fail("The Q2 disconnected.")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard self.peripheral === peripheral else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else {
            fail("The Q2's SyncLink service is unavailable.")
            return
        }
        peripheral.discoverCharacteristics([Self.notify, Self.write], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard self.peripheral === peripheral else { return }
        guard error == nil, let notify = service.characteristics?.first(where: { $0.uuid == Self.notify }),
              let writer = service.characteristics?.first(where: { $0.uuid == Self.write }),
              let canConfirm = SyncLinkWrites.canConfirm(writer.properties) else {
            fail("The Q2's SyncLink characteristics are unavailable.")
            return
        }
        self.writer = writer
        outgoing = SyncLinkWrites(canConfirm: canConfirm)
        syncLinkLog.notice("confirmed writes after setup: \(canConfirm ? "yes" : "no, the Q2 takes only unconfirmed", privacy: .public)")
        peripheral.setNotifyValue(true, for: notify)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral else { return }
        guard error == nil, characteristic.isNotifying else {
            fail("Couldn't subscribe to SyncLink playback updates.")
            return
        }
        send(0x01, kind: 1)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, error == nil, let data = characteristic.value else { return }
        receive(data)
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard self.peripheral === peripheral else { return }
        flush()
    }

    /// The Q2 answered a confirmed piece: the next one may go.
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, characteristic === writer else { return }
        if let error {
            outgoing.failed()
            syncLinkLog.error("a confirmed write failed (\(error.localizedDescription, privacy: .public)): now \(self.outgoing.type == .withResponse ? "confirmed" : "unconfirmed", privacy: .public)")
        } else {
            outgoing.confirmed()
        }
        flush()
    }
}

/// The pieces waiting for the Q2 (#22), message by message. A piece lost on the way glues the next
/// message onto a broken one, which the Q2 reads as bad UTF-8 and can restart on. Setup keeps the
/// unconfirmed writes it was proven with: a link dropped mid-setup restarts the Q2. Once set up, where
/// the Q2 takes confirmed writes, each piece waits for the one before it. The first failure goes back to
/// unconfirmed writes for the rest of the link and sends that message again whole; a later one drops the
/// rest of its message.
struct SyncLinkWrites {
    private(set) var type: CBCharacteristicWriteType = .withoutResponse
    private var canConfirm: Bool
    private var messages: [[Data]] = []
    private var sent = 0 // pieces of the first message already written
    private var inFlight = false
    private var everConfirmed = false

    init(canConfirm: Bool) { self.canConfirm = canConfirm }

    /// Whether the characteristic takes confirmed writes; nil when it takes no writes at all.
    static func canConfirm(_ properties: CBCharacteristicProperties) -> Bool? {
        if properties.contains(.write) { return true }
        if properties.contains(.writeWithoutResponse) { return false }
        return nil
    }

    var waiting: Int { messages.reduce(0) { $0 + $1.count } - sent }

    mutating func add(_ pieces: [Data]) {
        if !pieces.isEmpty { messages.append(pieces) }
    }

    /// Confirmed writes from here, if the Q2 takes them and no message is half-way.
    mutating func confirmWhenIdle() {
        if canConfirm, messages.isEmpty, !inFlight { type = .withResponse }
    }

    mutating func reset() {
        messages = []
        sent = 0
        inFlight = false
    }

    /// The next piece to write, if one may go now: unconfirmed ones only while iOS takes them, since a
    /// write it isn't ready for is lost.
    mutating func next(canSendWithoutResponse: Bool) -> Data? {
        guard let message = messages.first else { return nil }
        let piece = message[sent]
        if type == .withResponse {
            guard !inFlight else { return nil }
            inFlight = true
        } else {
            guard canSendWithoutResponse else { return nil }
            advance()
        }
        return piece
    }

    mutating func confirmed() {
        guard inFlight else { return }
        inFlight = false
        everConfirmed = true
        advance()
    }

    mutating func failed() {
        guard inFlight else { return }
        inFlight = false
        if everConfirmed {
            messages.removeFirst()
        } else {
            canConfirm = false
            type = .withoutResponse
        }
        sent = 0
    }

    private mutating func advance() {
        sent += 1
        if sent == messages[0].count {
            messages.removeFirst()
            sent = 0
        }
    }
}

enum SyncLinkMessage {
    static func frame(sequence: UInt32, command: UInt8, kind: UInt8, payload: [UInt8]) -> [UInt8] {
        let stamp = withUnsafeBytes(of: (sequence | 0x4000_0000).littleEndian) { Array($0) }
        let length = withUnsafeBytes(of: UInt32(payload.count).littleEndian) { Array($0) }
        return stamp + [command, kind, 0, 0] + length + payload
    }

    /// The frame in pieces of at most limit bytes, in order.
    static func writes(_ frame: [UInt8], limit: Int) -> [Data] {
        stride(from: 0, to: frame.count, by: limit).map { Data(frame[$0..<min($0 + limit, frame.count)]) }
    }

    static func word(_ data: [UInt8], at offset: Int) -> UInt32 {
        data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
    }

    static func number(_ field: UInt8, _ value: UInt64) -> [UInt8] {
        [field << 3] + varint(value)
    }

    static func string(_ field: UInt8, _ text: String) -> [UInt8] {
        blob(field, Array(text.utf8))
    }

    static func blob(_ field: UInt8, _ bytes: [UInt8]) -> [UInt8] {
        return [field << 3 | 2] + varint(UInt64(bytes.count)) + bytes
    }

    private static func varint(_ value: UInt64) -> [UInt8] {
        var value = value
        var bytes: [UInt8] = []
        while value >= 128 {
            bytes.append(UInt8(value & 127) | 128)
            value >>= 7
        }
        bytes.append(UInt8(value))
        return bytes
    }

    private enum Field {
        case integer(UInt64)
        case bytes([UInt8])
    }

    private static func fields(_ number: UInt64, in data: [UInt8], firstOnly: Bool = true) -> [Field] {
        var offset = 0
        var matches: [Field] = []
        func readVarint() -> UInt64? {
            var value: UInt64 = 0
            for shift in stride(from: 0, through: 63, by: 7) {
                guard offset < data.count else { return nil }
                let byte = data[offset]
                offset += 1
                guard shift < 63 || byte <= 1 else { return nil }
                value |= UInt64(byte & 127) << shift
                if byte < 128 { return value }
            }
            return nil
        }
        while let key = readVarint() {
            switch key & 7 {
            case 0:
                guard let value = readVarint() else { return matches }
                if key >> 3 == number { matches.append(.integer(value)) }
            case 2:
                guard let count = readVarint(), count <= UInt64(data.count - offset) else { return matches }
                let end = offset + Int(count)
                if key >> 3 == number { matches.append(.bytes(Array(data[offset..<end]))) }
                offset = end
            case 1, 5:
                offset += key & 7 == 1 ? 8 : 4
            default: return matches
            }
            if firstOnly && !matches.isEmpty { return matches }
        }
        return matches
    }

    static func bytes(_ number: UInt64, in data: [UInt8]) -> [UInt8]? {
        if case .bytes(let bytes) = fields(number, in: data).first { return bytes }
        return nil
    }

    static func text(_ number: UInt64, in data: [UInt8]) -> String? {
        bytes(number, in: data).flatMap { String(bytes: $0, encoding: .utf8) }
    }

    static func integer(_ number: UInt64, in data: [UInt8]) -> UInt64? {
        if case .integer(let value) = fields(number, in: data).first { return value }
        return nil
    }

    static func repeatedBytes(_ number: UInt64, in data: [UInt8]) -> [[UInt8]] {
        fields(number, in: data, firstOnly: false).compactMap {
            if case .bytes(let bytes) = $0 { return bytes }
            return nil
        }
    }
}

/// An album's song over SyncLink: a play request of type 8, the Q2's own name for the album in its keyword
/// and the song's place in the Q2's list of it. No path: handlePlayUrlResponse (V1.39's demo) reads one for
/// type 16, a folder's songs, alone, and a long one splits the request over two writes (#22).
enum SyncLinkAlbum {
    /// The song's place in the Q2's list of the album (its answer's field 1 the size, 2 each song), or nil
    /// when the list isn't that album: the Q2 goes by the name alone, so it can hold another's songs.
    static func place(of path: String, in payload: [UInt8], album paths: Set<String>) -> Int? {
        let songs = SyncLinkMessage.repeatedBytes(2, in: payload).map { SyncLinkMessage.text(3, in: $0) }
        let count = SyncLinkMessage.integer(1, in: payload) ?? UInt64(songs.count)
        guard count <= UInt64(paths.count), songs.allSatisfy({ $0.map(paths.contains) == true }) else { return nil }
        return songs.firstIndex(of: path)
    }

    static func play(_ album: String, index: Int) -> [UInt8] {
        SyncLinkMessage.number(1, 8) + SyncLinkMessage.blob(2, SyncLinkMessage.string(8, album))
            + (index == 0 ? [] : SyncLinkMessage.number(4, UInt64(index)))
    }
}

/// A song found by the Q2's search: type 18, the search and the song's place in its results. No path, as
/// for an album's (#22).
enum SyncLinkSearch {
    static func play(_ query: String, index: Int) -> [UInt8] {
        SyncLinkMessage.number(1, 18) + (index == 0 ? [] : SyncLinkMessage.number(4, UInt64(index)))
            + SyncLinkMessage.string(8, query)
    }
}

/// Folder play over SyncLink, as the Q2's stock firmware does it (handleBrowseFolderResponse and
/// startPlayFolderSong in V1.39's demo):
/// - BrowsePathReq, command 0x03 kind 2: 1 the first item, 2 how many, 3 the list (4: a directory),
///   4 the directory's path. BrowsePathResp, 0x04 kind 2: 1 how many items the folder has (-1: none
///   listed), 2 the path, 3 each item (PathItem: 1 its kind, 8 a song; 2 its name; 3 its path), in
///   the order the Q2's own Folder page lists them (toolsLoadDirectory).
/// - A play request (0x18) of type 16 with the song's path and its index in that listing: the Q2
///   lists the folder again and plays it from there, the folder its queue.
enum SyncLinkFolder {
    static let pageSize = 100

    enum Step: Equatable {
        case play(index: Int)
        case next(offset: Int)
        case missing
    }

    static func browse(_ directory: String, offset: Int, count: Int = pageSize) -> [UInt8] {
        SyncLinkMessage.number(1, UInt64(max(0, offset))) + SyncLinkMessage.number(2, UInt64(count))
            + SyncLinkMessage.number(3, 4) + SyncLinkMessage.string(4, directory)
    }

    /// What a BrowsePathResp for the page at offset says to do for the song at path.
    static func step(_ payload: [UInt8], path: String, offset: Int) -> Step {
        guard let raw = SyncLinkMessage.integer(1, in: payload) else { return .missing }
        let total = Int(truncatingIfNeeded: Int64(bitPattern: raw))
        let items = SyncLinkMessage.repeatedBytes(3, in: payload)
        guard total > 0, !items.isEmpty else { return .missing }
        if let found = items.firstIndex(where: { SyncLinkMessage.text(3, in: $0) == path }) {
            return .play(index: offset + found)
        }
        let next = offset + items.count
        return next < total ? .next(offset: next) : .missing
    }

    static func play(_ path: String, index: Int) -> [UInt8] {
        SyncLinkMessage.number(1, 16) + SyncLinkMessage.string(3, path) + SyncLinkMessage.number(4, UInt64(index))
    }
}

/// An artist's songs over SyncLink (handlePlayUrlResponse in V1.39's demo, type 9: getMusicBySonger,
/// played with startPlayClassSong): the Q2 makes the list and plays the entry at field 4. Its order is
/// the Q2's own (a Q2 gave "Speak to Me", "The Great Gig in the Sky", "Breathe" for 0, 1, 2), and no
/// request lists it, so only the first is asked for. A Q2 queued the artist's 18 songs. No path (#22).
enum SyncLinkArtist {
    static func play(_ artist: String) -> [UInt8] {
        SyncLinkMessage.number(1, 9) + SyncLinkMessage.blob(2, SyncLinkMessage.string(2, artist))
            + SyncLinkMessage.number(4, 0)
    }
}

/// Playlists over SyncLink (V1.39's demo; tried on a Q2): GetPlaylistSong, command 0x2d kind 2, field 1
/// the first song, 2 how many, 3 the Q2's playlist id, answers 0x2f with 1 the playlist's size and 2 each
/// song (3 its path), in the Q2's order; an id past the last answers nothing. A play request of type 15
/// (getMusicByPlayList) with 4 the song's index and 5 the id plays the playlist from it: a Q2 gave 2 of 30
/// for playlist 1's third song. No path (#22).
enum SyncLinkPlaylist {
    static func songs(id: Int, count: Int) -> [UInt8] {
        SyncLinkMessage.number(1, 0) + SyncLinkMessage.number(2, UInt64(max(1, count))) + SyncLinkMessage.number(3, UInt64(id))
    }

    /// A GetPlaylistSong answer: the playlist's size and the page's paths; nil for none (past the last).
    static func page(_ payload: [UInt8]) -> (total: Int, paths: [String])? {
        let paths = SyncLinkMessage.repeatedBytes(2, in: payload).compactMap { SyncLinkMessage.text(3, in: $0) }
        let total = Int(truncatingIfNeeded: SyncLinkMessage.integer(1, in: payload) ?? 0)
        return total == 0 && paths.isEmpty ? nil : (total, paths)
    }

    static func play(index: Int, id: Int) -> [UInt8] {
        SyncLinkMessage.number(1, 15) + SyncLinkMessage.number(4, UInt64(index))
            + SyncLinkMessage.number(5, UInt64(id))
    }
}
