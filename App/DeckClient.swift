// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation
import Security

struct DeckTrack: Decodable, Identifiable {
    let id: String?
    let title: String
    let artist: String
    let album: String
    let albumId: String?
    let artistId: String?
    let art: String?
    let format: DeckAudioFormat?
}

struct DeckAudioFormat: Decodable {
    let codec: String?
    let sampleRate: Int?
    let bits: Int?
    let kbps: Int?

    var description: String {
        var details = [codec?.uppercased()].compactMap { $0 }
        if let bits, bits > 0 { details.append("\(bits)-bit") }
        if let sampleRate, sampleRate > 0 {
            details.append("\((Double(sampleRate) / 1000).formatted()) kHz")
        }
        if let kbps, kbps > 0 { details.append("\(kbps) kbps") }
        return details.joined(separator: " · ")
    }

    /// The badge between the times: no kbps, which it shows when tapped.
    var short: String {
        var details = [codec?.uppercased()].compactMap { $0 }
        if let bits, bits > 0 { details.append("\(bits)-bit") }
        if let sampleRate, sampleRate > 0 {
            details.append("\((Double(sampleRate) / 1000).formatted()) kHz")
        }
        return details.joined(separator: " · ")
    }
}

struct DeckModes: Decodable {
    let shuffle: Int
    let repeatMode: Int

    enum CodingKeys: String, CodingKey { case shuffle, repeatMode = "repeat" }
}

struct DeckQueueState: Decodable, Equatable {
    let hash: String
    let pos: Int?
    let upNext: [Int]?
}

struct DeckPlayback: Decodable {
    let status: String
    let posMs: Int
    let lenMs: Int
}

struct DeckVolume: Decodable {
    let level: Int
    let max: Int
}

struct DeckState: Decodable {
    enum CodingKeys: String, CodingKey { case connected, playback, track, output, volume, modes, heart, queue, accent }
    let connected: Bool?
    let playback: DeckPlayback?
    let track: DeckTrack?
    let includesTrack: Bool
    let output: String?
    let volume: DeckVolume?
    let includesVolume: Bool
    let modes: DeckModes?
    let heart: Bool?
    let queue: DeckQueueState?
    let accent: String?
    let includesAccent: Bool

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        connected = try c.decodeIfPresent(Bool.self, forKey: .connected)
        playback = try c.decodeIfPresent(DeckPlayback.self, forKey: .playback)
        track = try c.decodeIfPresent(DeckTrack.self, forKey: .track)
        includesTrack = c.contains(.track)
        output = try c.decodeIfPresent(String.self, forKey: .output)
        volume = try c.decodeIfPresent(DeckVolume.self, forKey: .volume)
        includesVolume = c.contains(.volume)
        modes = try c.decodeIfPresent(DeckModes.self, forKey: .modes)
        heart = try c.decodeIfPresent(Bool.self, forKey: .heart)
        queue = try c.decodeIfPresent(DeckQueueState.self, forKey: .queue)
        accent = try c.decodeIfPresent(String.self, forKey: .accent)
        includesAccent = c.contains(.accent)
    }
}

struct DeckLyrics: Codable, Equatable {
    struct Line: Codable, Equatable {
        let ms: Int
        let text: String
    }
    let synced: Bool
    let lines: [Line]
}

struct DeckQueue: Decodable {
    struct Item: Decodable, Identifiable, Equatable {
        enum CodingKeys: String, CodingKey { case i, trackID = "id", title, artist, album, ms, art }
        let i: Int
        let trackID: String?
        let title: String
        let artist: String
        let album: String?
        let ms: Int?
        let art: String?
        var id: Int { i }
    }
    let pos: Int
    let items: [Item]
    let hash: String?
}

struct DeckLibraryStatus: Decodable, Equatable {
    let state: String
    let scanned: Int?
    let total: Int?
    let etag: String?
}

struct DeckInfo: Decodable {
    let name: String
    let screen: Bool?
    let library: DeckLibraryStatus?
}

struct DeckLibrary: Decodable {
    enum AlbumSort: String, CaseIterable { case artist, title, year }
    enum SongSort: String, CaseIterable {
        case title, artist, album, recentlyAdded = "Recently Added"
    }

    struct Album: Decodable, Identifiable {
        let id: String
        let title: String
        let artist: String
        let art: Bool?
        let year: Int?
        let genre: String?

        var artworkPath: String? { art == false ? nil : "/api/art/album/\(id)" }
    }
    struct Artist: Identifiable {
        let id: String
        let name: String
        var albumIndices: [Int]

        var albumCount: String { albumIndices.count == 1 ? "1 album" : "\(albumIndices.count) albums" }
    }
    struct Track: Decodable, Identifiable {
        let id: String
        let t: String
        let a: String
        let al: Int
        let n: Int
        let d: Int
        let ms: Int?
        let p: String?
        // the format, from a Deck that sends it (c, sr, b and k): for SyncLink, away from Wi-Fi
        let c: String?
        let sr: Int?
        let b: Int?
        let k: Int?

        /// the format as Deck gave it, else the codec the file's name says
        var format: DeckAudioFormat? {
            if let c, !c.isEmpty { return DeckAudioFormat(codec: c, sampleRate: sr, bits: b, kbps: k) }
            guard let p, let dot = p.lastIndex(of: "."), p.index(after: dot) < p.endIndex else { return nil }
            let ext = p[p.index(after: dot)...].lowercased()
            let codecs = ["flac": "FLAC", "mp3": "MP3", "m4a": "AAC", "aac": "AAC", "alac": "ALAC", "wav": "WAV",
                          "aif": "AIFF", "aiff": "AIFF", "ogg": "Vorbis", "opus": "Opus", "ape": "APE",
                          "wv": "WavPack", "dsf": "DSD", "dff": "DSD"]
            return codecs[ext].map { DeckAudioFormat(codec: $0, sampleRate: nil, bits: nil, kbps: nil) }
        }

        var cardPath: String? {
            guard let p, !p.isEmpty, !p.hasPrefix("/"),
                  !p.split(separator: "/").contains("..") else { return nil }
            return "/mnt/mmc/" + p
        }
    }
    struct Genre: Identifiable {
        let id: String
        let name: String
        var albums: [Int] = []
        var songCount = 0
    }
    let albums: [Album]
    let tracks: [Track]
    let artists: [Artist]
    let genres: [Genre]
    let albumOrder: [AlbumSort: [Int]]
    let songOrder: [SongSort: [Int]]
    /// each song credit (artistKey) to the albums with a song of it
    private let creditAlbums: [String: Set<Int>]

    private enum CodingKeys: String, CodingKey { case albums, tracks }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let albums = try values.decode([Album].self, forKey: .albums)
        let tracks = try values.decode([Track].self, forKey: .tracks)
        self.albums = albums
        self.tracks = tracks
        artists = Self.groupArtists(albums)
        let byAlbum = Dictionary(grouping: tracks.indices, by: { tracks[$0].al })
        var albumsByCredit: [String: Set<Int>] = [:]
        for track in tracks where albums.indices.contains(track.al) { albumsByCredit[track.a, default: []].insert(track.al) }
        creditAlbums = Dictionary(albumsByCredit.map { (Self.artistKey($0.key), $0.value) }, uniquingKeysWith: { $0.union($1) })
        let albumOrder = Self.sortAlbums(albums)
        self.albumOrder = albumOrder
        let unfiled = tracks.indices.filter { !albums.indices.contains(tracks[$0].al) }
        let trackArtists = tracks.map { Self.sortKey($0.a) }
        songOrder = [
            .title: tracks.indices.sorted { Self.compare(tracks[$0].t, tracks[$1].t, fallback: $0 < $1) },
            .artist: tracks.indices.sorted { lhs, rhs in
                let artist = trackArtists[lhs].localizedStandardCompare(trackArtists[rhs])
                if artist != .orderedSame { return artist == .orderedAscending }
                return Self.compare(tracks[lhs].t, tracks[rhs].t, fallback: lhs < rhs)
            },
            .album: albumOrder[.title, default: []].flatMap { byAlbum[$0, default: []] } + unfiled
        ]
        var genres: [String: Genre] = [:]
        for index in albumOrder[.artist, default: []] {
            guard let name = albums[index].genre?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty else { continue }
            let key = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            genres[key, default: Genre(id: key, name: name)].albums.append(index)
            genres[key, default: Genre(id: key, name: name)].songCount += byAlbum[index]?.count ?? 0
        }
        self.genres = genres.values.sorted { Self.compare($0.name, $1.name, fallback: $0.id < $1.id) }
    }

    private static func sortAlbums(_ albums: [Album]) -> [AlbumSort: [Int]] {
        let titles = albums.map { sortKey($0.title) }
        let artists = albums.map { sortKey($0.artist) }
        return Dictionary(uniqueKeysWithValues: AlbumSort.allCases.map { order in
            let indices = albums.indices.sorted { lhs, rhs in
                let yearA = albums[lhs].year ?? 0, yearB = albums[rhs].year ?? 0
                let title = titles[lhs].localizedStandardCompare(titles[rhs])
                let artist = artists[lhs].localizedStandardCompare(artists[rhs])
                if order == .year, yearA != yearB { return yearA > yearB }
                if order == .title, title != .orderedSame { return title == .orderedAscending }
                if artist != .orderedSame { return artist == .orderedAscending }
                if order == .artist, yearA != yearB { return yearA < yearB }
                return title == .orderedSame ? lhs < rhs : title == .orderedAscending
            }
            return (order, indices)
        })
    }

    func sortedSongs(by sort: SongSort, recentIDs: [String], onlyRecent: Bool = false) -> [Track] {
        let sorted = songOrder[sort == .recentlyAdded ? .title : sort, default: []].map { tracks[$0] }
        guard onlyRecent || sort == .recentlyAdded else { return sorted }
        let ids = Set(recentIDs)
        if sort != .recentlyAdded { return sorted.filter { ids.contains($0.id) } }

        let byID = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let recent = recentIDs.compactMap { byID[$0] }
        return onlyRecent ? recent : recent + sorted.filter { !ids.contains($0.id) }
    }

    func artistID(forAlbumIndex index: Int) -> String? {
        guard albums.indices.contains(index) else { return nil }
        return artists.first { $0.albumIndices.contains(index) }?.id
    }

    func artist(matching identifier: String) -> Artist? {
        if let exact = artists.first(where: { $0.id == identifier }) { return exact }
        let key = Self.artistKey(identifier)
        if let byName = artists.first(where: { $0.id == key || Self.artistKey($0.name) == key }) { return byName }
        if let first = Self.artistParts(identifier).first.map(Self.artistKey),
           let primary = artists.first(where: { $0.id == first }) { return primary }
        return nil
    }

    func tracks(forArtist artist: Artist) -> [Track] {
        let albumSet = Set(artist.albumIndices)
        let byAlbum = Dictionary(grouping: tracks.filter { albumSet.contains($0.al) }, by: \.al)
        return artist.albumIndices.flatMap { byAlbum[$0, default: []] }
    }

    /// Others' albums with a song that names the artist, newest first: a soundtrack, a compilation, a
    /// "B feat. A" (the Q2's own Also Appears On…) (#24).
    func alsoAppearsOn(_ artist: Artist) -> [Int] {
        guard !artist.id.isEmpty, artist.id != Self.compilationKey else { return [] }
        var found = Set<Int>()
        for (credit, albums) in creditAlbums where Self.names(artist.id, in: credit) { found.formUnion(albums) }
        var seen = Set(artist.albumIndices.map { albums[$0].id })  // an album can be listed twice
        return Self.newestFirst(found.sorted().filter { seen.insert(albums[$0].id).inserted }, of: albums)
    }

    /// What to ask the Q2 for to play the artist over SyncLink. It finds songs whose artist tag is LIKE
    /// the name sent, so the name alone misses "A.R. Rahman, Vairamuthu"; with wildcards it finds those
    /// too, and is used when every song it brings names the artist (%Air% would bring Fair Play's).
    func q2Name(of artist: Artist) -> String {
        let name = artist.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = name.replacingOccurrences(of: ".", with: ". ").split(whereSeparator: \.isWhitespace)
        let credits = Set(tracks.map(\.a))
        let page = Dictionary(grouping: tracks(forArtist: artist), by: \.a).mapValues(\.count)
        func found(_ pattern: String) -> Int {
            page.reduce(0) { $0 + (Self.like(pattern, $1.key) ? $1.value : 0) }
        }
        var best = name
        for pattern in ["%\(name)%", "%\(parts.joined(separator: "%"))%"] where found(pattern) > found(best) {
            let brought = credits.filter { Self.like(pattern, $0) }
            if brought.allSatisfy({ Self.names(artist.id, in: Self.artistKey($0)) }) { best = pattern }
        }
        return best
    }

    /// SQLite's LIKE, for % (its _ is taken as itself: a name with one only finds less here).
    static func like(_ pattern: String, _ text: String) -> Bool {
        let pieces = pattern.lowercased().components(separatedBy: "%")
        var rest = text.lowercased()[...]
        guard let first = pieces.first, let last = pieces.last, pieces.count > 1 else { return rest == pattern.lowercased() }
        guard rest.hasPrefix(first) else { return false }
        rest = rest.dropFirst(first.count)
        for piece in pieces.dropFirst().dropLast() where !piece.isEmpty {
            guard let match = rest.range(of: piece) else { return false }
            rest = rest[match.upperBound...]
        }
        return rest.hasSuffix(last)
    }

    /// Whether a credit has the name whole: "air" is in "beck feat. air", not in "fair play". Scripts
    /// written without spaces have no such edge, so there it counts anywhere.
    private static func names(_ name: String, in credit: String) -> Bool {
        func joins(_ a: Character?, _ b: Character?) -> Bool {
            guard let a, let b, let x = a.unicodeScalars.first, let y = b.unicodeScalars.first else { return false }
            // up to 0x52f: Latin, Greek and Cyrillic
            return (a.isLetter || a.isNumber) && (b.isLetter || b.isNumber) && x.value < 0x530 && y.value < 0x530
        }
        var from = credit.startIndex
        while let match = credit.range(of: name, range: from..<credit.endIndex) {
            let before = match.lowerBound > credit.startIndex ? credit[credit.index(before: match.lowerBound)] : nil
            let after = match.upperBound < credit.endIndex ? credit[match.upperBound] : nil
            if !joins(before, name.first), !joins(name.last, after) { return true }
            from = credit.index(after: match.lowerBound)
        }
        return false
    }

    static func letterGroup(for title: String, ignoreLeadingThe: Bool = true) -> String {
        let trimmed = ignoreLeadingThe ? sortKey(title) : title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let scalar = trimmed.unicodeScalars.first, CharacterSet.letters.contains(scalar) else { return "#" }
        return String(scalar).uppercased()
    }

    func offlineFolder(at path: String) -> DeckFolder {
        let prefix = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let needle = prefix.isEmpty ? "" : "\(prefix)/"
        var dirs: [String: (name: String, art: String?)] = [:]
        var files: [(name: String, id: String)] = []

        for track in tracks {
            guard let rawPath = track.p?.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
                  !rawPath.isEmpty else { continue }
            let rest: Substring
            if needle.isEmpty {
                rest = Substring(rawPath)
            } else if rawPath.hasPrefix(needle) {
                rest = Substring(rawPath.dropFirst(needle.count))
            } else {
                continue
            }
            if let slash = rest.firstIndex(of: "/") {
                let name = String(rest[..<slash])
                let childPath = prefix.isEmpty ? name : "\(prefix)/\(name)"
                let art = albums.indices.contains(track.al) ? albums[track.al].artworkPath : nil
                if var existing = dirs[childPath] {
                    if existing.art == nil, art != nil {
                        existing.art = art
                        dirs[childPath] = existing
                    }
                } else {
                    dirs[childPath] = (name: name, art: art)
                }
            } else {
                files.append((name: String(rest), id: track.id))
            }
        }

        let sortedDirs = dirs.map { path, info in
            DeckFolder.Directory(name: info.name, path: path, art: info.art)
        }.sorted { Self.compare($0.name, $1.name, fallback: $0.path < $1.path) }
        let sortedTracks = files
            .sorted { Self.compare($0.name, $1.name, fallback: $0.id < $1.id) }
            .map(\.id)
        return DeckFolder(dirs: sortedDirs, tracks: sortedTracks)
    }

    static func durationSummary(for tracks: [Track]) -> String {
        let count = tracks.count == 1 ? "1 song" : "\(tracks.count) songs"
        let seconds = tracks.reduce(0) { $0 + max(0, $1.ms ?? 0) } / 1000
        guard seconds > 0 else { return count }
        let duration = Duration.seconds(seconds).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2)
        )
        return "\(count) · \(duration)"
    }

    private static func sortKey(_ name: String) -> String {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return key.hasPrefix("the ") ? String(key.dropFirst(4)) : key
    }

    private static func compare(_ lhs: String, _ rhs: String, fallback: Bool) -> Bool {
        let order = sortKey(lhs).localizedStandardCompare(sortKey(rhs))
        return order == .orderedSame ? fallback : order == .orderedAscending
    }

    private static let spacedInitials = try! NSRegularExpression(pattern: #"(\p{L})\.\s*(?=\p{L}\.)"#)

    static func artistKey(_ name: String) -> String {
        let compact = spacedInitials.stringByReplacingMatches(in: name, range: NSRange(name.startIndex..., in: name), withTemplate: "$1")
        return compact.replacingOccurrences(of: ".", with: "")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    private static func artistParts(_ credit: String) -> [String] {
        var seen = Set<String>()
        return credit.split(separator: ",").compactMap { part in
            let name = part.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !name.isEmpty, seen.insert(artistKey(name)).inserted else { return nil }
            return name
        }
    }

    static func artistDisplayName(_ credit: String) -> String {
        artistParts(credit).joined(separator: ", ")
    }

    private static let compilationKey = artistKey("Various Artists")

    private static func newestFirst(_ indices: some Sequence<Int>, of albums: [Album]) -> [Int] {
        indices.sorted { lhs, rhs in
            let a = albums[lhs], b = albums[rhs]
            let yearA = a.year ?? 0, yearB = b.year ?? 0
            if yearA != yearB { return yearA > yearB }
            let order = a.title.localizedStandardCompare(b.title)
            return order == .orderedSame ? lhs < rhs : order == .orderedAscending
        }
    }

    private static func groupArtists(_ albums: [Album]) -> [Artist] {
        let credits = Dictionary(uniqueKeysWithValues: Set(albums.map(\.artist)).map { ($0, artistParts($0)) })
        let knownNames = Set(credits.values.map { artistKey($0.joined(separator: ", ")) })
        var groups: [String: Artist] = [:]
        var seenAlbums: [String: Set<String>] = [:]
        for (index, album) in albums.enumerated() {
            let parts = credits[album.artist] ?? []
            let name = parts.joined(separator: ", ")
            var groupName = name
            // A long credit can extend a known album artist. Keep short comma names intact
            // and keep the original credit on each album.
            if parts.count >= 3 || parts.dropFirst().contains(where: { artistKey($0) == compilationKey }) {
                for count in (1..<parts.count).reversed() {
                    let prefix = parts.prefix(count).joined(separator: ", ")
                    if knownNames.contains(artistKey(prefix)) {
                        groupName = prefix
                        break
                    }
                }
            }
            let key = artistKey(groupName)
            guard seenAlbums[key, default: []].insert(album.id).inserted else { continue }
            groups[key, default: Artist(id: key, name: groupName.isEmpty ? "Unknown Artist" : groupName, albumIndices: [])]
                .albumIndices.append(index)
        }
        return groups.values.map { group in
            Artist(id: group.id, name: group.name, albumIndices: newestFirst(group.albumIndices, of: albums))
        }.sorted { lhs, rhs in
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
    }
}

struct DeckFolder: Decodable {
    struct Directory: Decodable, Identifiable {
        let name: String
        let path: String
        let art: String?
        var id: String { path }

        init(name: String, path: String, art: String?) {
            self.name = name
            self.path = path
            self.art = art
        }
    }
    let dirs: [Directory]?
    let tracks: [String]?

    init(dirs: [Directory]?, tracks: [String]?) {
        self.dirs = dirs
        self.tracks = tracks
    }
}

struct DeckPlaylists: Decodable {
    struct Playlist: Decodable, Identifiable {
        let id: String
        let name: String
        let count: Int
    }
    let playlists: [Playlist]?
}

struct DeckMix: Decodable, Hashable {
    struct Song: Decodable, Hashable {
        let id: Int
        let title: String
        let artist: String
        let track: String?
    }
    let key: String
    let name: String
    let said: String?
    let songs: [Song]
}

struct DeckMixMenu: Decodable {
    struct Choice: Decodable, Identifiable {
        let name: String
        let sub: String?
        let key: String
        var id: String { key }
    }
    let today: Choice?
    let recent: [Choice]?
    let listenbrainz: Bool?
}

struct DeckCommand: Encodable {
    let op: String
    var ms: Int? = nil
    var level: Int? = nil
    var index: Int? = nil
    var tracks: [String]? = nil
    var start: Int? = nil
    var mode: Int? = nil
    var on: Bool? = nil
    var destination: String? = nil
    var name: String? = nil
    var action: String? = nil
    var ticks: Int? = nil
    var phase: String? = nil
    var x: Int? = nil
    var y: Int? = nil

    enum CodingKeys: String, CodingKey {
        case op, ms, level, index, tracks, start, mode, on, destination = "where", name, action, ticks, phase, x, y
    }
}

enum DeckError: LocalizedError {
    case signIn, missing, invalid, refused(String)

    var errorDescription: String? {
        switch self {
        case .signIn: "Sign in to Deck again."
        case .missing: "This feature isn't available on the Q2."
        case .invalid: "Deck's answer couldn't be read."
        case let .refused(message): message
        }
    }
}

struct DeckClient: Sendable {
    let link: Q2Link

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.httpMaximumConnectionsPerHost = 3
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 24 * 60 * 60
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    static func address(_ text: String) -> URL? {
        Q2Link.base(typed: text, port: 8030)
    }

    enum ServiceSignIn: Sendable {
        case deck(Q2Link)
        case eq(Q2Link)
    }

    static func signInUnified(base: URL, pin: String) async throws -> ServiceSignIn {
        var request = URLRequest(url: base.appending(path: "api/login"), timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("1", forHTTPHeaderField: "X-Q2")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["pin": pin])
        let (data, response) = try await session.data(for: request)
        let http = try checked(response, data: data, signingIn: true)
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: http.allHeaderFields as? [String: String] ?? [:], for: base)
        if let key = cookies.first(where: { $0.name == "q2deck" })?.value {
            return .deck(Q2Link(base: base, key: key))
        }
        if let key = cookies.first(where: { $0.name == "q2eq" })?.value {
            return .eq(Q2Link(base: base, key: key))
        }
        throw DeckError.invalid
    }

    static func signIn(base: URL, pin: String) async throws -> Q2Link {
        var request = URLRequest(url: base.appending(path: "api/login"), timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("1", forHTTPHeaderField: "X-Q2")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["pin": pin])
        let (data, response) = try await session.data(for: request)
        let http = try checked(response, data: data, signingIn: true)
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: http.allHeaderFields as? [String: String] ?? [:], for: base)
        guard let key = cookies.first(where: { $0.name == "q2deck" })?.value else { throw DeckError.invalid }
        return Q2Link(base: base, key: key)
    }

    private static func checked(_ response: URLResponse, data: Data? = nil,
                                signingIn: Bool = false) throws -> HTTPURLResponse {
        struct Problem: Decodable { let error: String? }
        guard let http = response as? HTTPURLResponse else { throw DeckError.invalid }
        if http.statusCode == 401, !signingIn { throw DeckError.signIn }
        if http.statusCode == 404 { throw DeckError.missing }
        if !(200..<300).contains(http.statusCode) {
            let message = data.flatMap { try? JSONDecoder().decode(Problem.self, from: $0).error }
            throw DeckError.refused(message ?? "Deck answered with HTTP \(http.statusCode).")
        }
        return http
    }

    private func request(_ path: String, method: String = "GET", json: Data? = nil, query: [URLQueryItem] = [],
                         timeout: TimeInterval = 10) -> URLRequest {
        var url = link.base.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("q2deck=\(link.key)", forHTTPHeaderField: "Cookie")
        request.setValue("1", forHTTPHeaderField: "X-Q2")
        if let json {
            request.httpBody = json
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func read<Value: Decodable>(_ path: String, method: String = "GET",
                                        json: Data? = nil, query: [URLQueryItem] = [],
                                        timeout: TimeInterval = 10) async throws -> Value {
        let (data, response) = try await Self.session.data(for: request(path, method: method, json: json, query: query, timeout: timeout))
        _ = try Self.checked(response, data: data)
        return try JSONDecoder().decode(Value.self, from: data)
    }

    func verify() async throws {
        guard try await info().name == "Deck" else { throw DeckError.invalid }
    }

    func probe() async throws {
        let info: DeckInfo = try await read("api/info", timeout: 3.5)
        guard info.name == "Deck" else { throw DeckError.invalid }
    }

    func info() async throws -> DeckInfo { try await read("api/info") }

    func hasEQStudio() async throws -> Bool {
        struct Reply: Decodable { let installed: Bool }
        do {
            let reply: Reply = try await read("api/eq")
            return reply.installed
        } catch DeckError.missing {
            return false
        }
    }

    @MainActor func monitor(_ receive: (DeckState, Bool) -> Void) async throws {
        try await readEvents(timeout: 35) { state, full in
            receive(state, full)
            return true
        }
    }

    @MainActor func playbackSnapshot() async throws -> DeckState {
        var snapshot: DeckState?
        try await readEvents(timeout: 5) { state, full in
            if full { snapshot = state }
            return !full
        }
        guard let snapshot else { throw DeckError.invalid }
        return snapshot
    }

    @MainActor private func readEvents(timeout: TimeInterval, _ receive: (DeckState, Bool) -> Bool) async throws {
        let (bytes, response) = try await Self.session.bytes(for: request("api/events", timeout: timeout))
        defer { bytes.task.cancel() }
        _ = try Self.checked(response)
        var event = ""
        var data: [String] = []
        var lineBytes: [UInt8] = []
        for try await byte in bytes {
            if byte != 10 {
                guard lineBytes.count < 256 * 1024 else { throw DeckError.invalid }
                lineBytes.append(byte)
                continue
            }
            try Task.checkCancellation()
            if lineBytes.last == 13 { lineBytes.removeLast() }
            let line = String(decoding: lineBytes, as: UTF8.self)
            lineBytes.removeAll(keepingCapacity: true)
            if line.isEmpty {
                if event == "state" || event == "patch", !data.isEmpty {
                    let state = try JSONDecoder().decode(DeckState.self, from: Data(data.joined(separator: "\n").utf8))
                    if !receive(state, event == "state") { return }
                }
                event = ""
                data.removeAll(keepingCapacity: true)
            } else if line.hasPrefix("event:") {
                event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("data:") {
                guard data.count < 32 else { throw DeckError.invalid }
                data.append(String(line.dropFirst(5)))
            }
        }
        throw DeckError.refused("Deck disconnected.")
    }

    func command(_ command: DeckCommand) async throws {
        struct Reply: Decodable { let ok: Bool; let error: String? }
        let reply: Reply = try await read("api/cmd", method: "POST", json: JSONEncoder().encode(command))
        if !reply.ok { throw DeckError.refused(reply.error ?? "The Q2 couldn't do that.") }
    }

    func lyrics(for id: String) async throws -> DeckLyrics { try await read("api/lyrics/\(id)") }
    func queue() async throws -> DeckQueue { try await read("api/queue") }
    func library() async throws -> DeckLibrary {
        guard let download = try await downloadLibrary() else { throw DeckError.invalid }
        return download.library
    }

    /// The library index, or nil when Deck answers 304: it's the one whose ETag is ifNoneMatch, unchanged
    /// since (Deck's own page keeps it the same way). etag: Deck's for the answer, to send next time.
    func downloadLibrary(ifNoneMatch: String? = nil) async throws -> (library: DeckLibrary, data: Data, etag: String?)? {
        var get = request("api/library", timeout: 45)
        if let ifNoneMatch { get.setValue(ifNoneMatch, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await Self.session.data(for: get)
        if (response as? HTTPURLResponse)?.statusCode == 304 { return nil }
        let http = try Self.checked(response, data: data)
        return (try JSONDecoder().decode(DeckLibrary.self, from: data), data, http.value(forHTTPHeaderField: "ETag"))
    }

    func rescanLibrary() async throws {
        struct Reply: Decodable { let ok: Bool }
        let reply: Reply = try await read("api/library/rescan", method: "POST")
        guard reply.ok else { throw DeckError.refused("Deck couldn't rescan the card.") }
    }

    func screen() async throws -> URLSession.AsyncBytes {
        let (bytes, response) = try await Self.session.bytes(for: request("api/screen", query: [.init(name: "fps", value: "15")], timeout: 25))
        _ = try Self.checked(response)
        return bytes
    }
    func folder(_ path: String) async throws -> DeckFolder {
        try await read("api/folders", query: [.init(name: "path", value: path)])
    }

    func playlists() async throws -> DeckPlaylists { try await read("api/playlists") }

    func playlist(_ id: String) async throws -> [String] {
        struct Playlist: Decodable { let tracks: [String]? }
        let result: Playlist = try await read("api/playlists/\(id)")
        return result.tracks ?? []
    }

    func mixes() async throws -> DeckMixMenu { try await read("api/mixes") }

    func hasMixtape() async throws -> Bool {
        let (_, response) = try await Self.session.data(for: request("api/mixes", method: "HEAD"))
        if (response as? HTTPURLResponse)?.statusCode == 404 { return false }
        _ = try Self.checked(response)
        return true
    }

    func mix(_ key: String, track: String? = nil, operation: String? = nil, ids: [Int]? = nil) async throws -> DeckMix {
        struct Request: Encodable { let key: String; let track: String?; let op: String?; let ids: [Int]? }
        return try await read("api/mix", method: "POST",
                              json: JSONEncoder().encode(Request(key: key, track: track, op: operation, ids: ids)), timeout: 65)
    }

    func save(_ mix: DeckMix) async throws -> String {
        struct Request: Encodable { let key: String; let op = "save"; let ids: [Int] }
        struct Reply: Decodable { let saved: Bool; let said: String }
        let reply: Reply = try await read("api/mix", method: "POST",
                                          json: JSONEncoder().encode(Request(key: mix.key, ids: mix.songs.map(\.id))), timeout: 65)
        if !reply.saved { throw DeckError.refused(reply.said) }
        return reply.said
    }

    func artwork(_ path: String, size: Int = 384) async throws -> Data {
        let normalized = path.contains("?") ? path.replacingOccurrences(of: "+", with: "%20") : path
        guard let route = URLComponents(string: normalized), route.scheme == nil, route.host == nil,
              route.path.hasPrefix("/api/art/"), !route.path.split(separator: "/").contains("..") else {
            throw DeckError.invalid
        }
        var items = (route.queryItems ?? []).filter { $0.name != "s" }
        items.append(.init(name: "s", value: String(size)))
        let request = request(String(route.path.dropFirst()), query: items, timeout: 25)
        let (data, response) = try await Self.session.data(for: request)
        _ = try Self.checked(response, data: data)
        return data
    }
}

enum DeckLibraryCache {
    static let thumbnailSize = 384
    private static let directory = URL.cachesDirectory.appending(path: "Deck Library", directoryHint: .isDirectory)

    private static func identity(for link: Q2Link) -> String {
        SHA256.hash(data: Data(link.key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func file(for link: Q2Link) -> URL {
        directory.appending(path: identity(for: link) + ".json", directoryHint: .notDirectory)
    }

    static func load(for link: Q2Link) async -> DeckLibrary? {
        guard let data = try? Data(contentsOf: file(for: link), options: .mappedIfSafe) else { return nil }
        return try? JSONDecoder().decode(DeckLibrary.self, from: data)
    }

    static func save(_ data: Data, etag: String? = nil, for link: Q2Link) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: file(for: link), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        if let etag {
            try? Data(etag.utf8).write(to: etagFile(for: link), options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: etagFile(for: link))
        }
    }

    private static func etagFile(for link: Q2Link) -> URL {
        directory.appending(path: identity(for: link) + ".etag", directoryHint: .notDirectory)
    }

    /// Deck's ETag for the saved library: sent so an unchanged library isn't sent again.
    static func etag(for link: Q2Link) -> String? {
        (try? Data(contentsOf: etagFile(for: link))).map { String(decoding: $0, as: UTF8.self) }
    }

    /// A playlist as saved for Bluetooth: Deck's id, name and size, and its songs' track ids once read.
    struct SavedPlaylist: Codable, Identifiable, Equatable {
        let id: String
        var name: String
        var count: Int
        var tracks: [String]?
    }

    private static func playlistsFile(for link: Q2Link) -> URL {
        directory.appending(path: identity(for: link) + ".playlists.json", directoryHint: .notDirectory)
    }

    /// The playlists saved on Wi-Fi, for SyncLink (#14).
    static func playlists(for link: Q2Link) -> [SavedPlaylist] {
        (try? Data(contentsOf: playlistsFile(for: link))).flatMap { try? JSONDecoder().decode([SavedPlaylist].self, from: $0) } ?? []
    }

    static func savePlaylists(_ playlists: [SavedPlaylist], for link: Q2Link) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(playlists).write(to: playlistsFile(for: link),
                                                   options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Deck said the saved library is still its library (304): it counts as read now.
    static func confirm(for link: Q2Link) {
        try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: file(for: link).path)
    }

    /// When the saved library was last read from Deck, or confirmed unchanged.
    static func savedAt(for link: Q2Link) -> Date? {
        try? file(for: link).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    static func forget(_ link: Q2Link) {
        try? FileManager.default.removeItem(at: file(for: link))
        try? FileManager.default.removeItem(at: etagFile(for: link))
        try? FileManager.default.removeItem(at: playlistsFile(for: link))
        try? FileManager.default.removeItem(at: coverDirectory(for: link))
        try? FileManager.default.removeItem(at: historyFile(for: link))
    }

    private struct SongHistory: Codable {
        let known: Set<String>
        let recent: [String]
    }

    private static let historyDirectory = URL.applicationSupportDirectory
        .appending(path: "Deck Library History", directoryHint: .isDirectory)

    private static func historyFile(for link: Q2Link) -> URL {
        historyDirectory.appending(path: identity(for: link) + ".plist")
    }

    private static func songHistory(for link: Q2Link) -> SongHistory? {
        guard let data = try? Data(contentsOf: historyFile(for: link)) else { return nil }
        return try? PropertyListDecoder().decode(SongHistory.self, from: data)
    }

    static func recentlyAdded(for link: Q2Link) -> [String] {
        songHistory(for: link)?.recent ?? []
    }

    @MainActor static func recordSongs(in library: DeckLibrary, previous: DeckLibrary?, for link: Q2Link) -> [String] {
        let history = songHistory(for: link)
        let ids = library.tracks.map(\.id)
        let current = Set(ids)
        let known = history?.known ?? previous.map { Set($0.tracks.map(\.id)) } ?? current
        let added = ids.filter { !known.contains($0) }
        let recent = added + (history?.recent ?? []).filter { current.contains($0) }
        if history?.known != current {
            do {
                try FileManager.default.createDirectory(at: historyDirectory, withIntermediateDirectories: true)
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                try encoder.encode(SongHistory(known: current, recent: recent))
                    .write(to: historyFile(for: link), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch {}
        }
        return recent
    }

    private static let covers = URL.cachesDirectory.appending(path: "Deck Artwork", directoryHint: .isDirectory)
    @MainActor private static var coverWrites = 0

    private static func coverDirectory(for link: Q2Link) -> URL {
        covers.appending(path: identity(for: link), directoryHint: .isDirectory)
    }

    private static func coverFile(_ path: String, size: Int, for link: Q2Link) -> URL {
        let name = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return coverDirectory(for: link).appending(path: "\(size)-\(name).jpg", directoryHint: .notDirectory)
    }

    static func cover(_ path: String, size: Int, for link: Q2Link, offline: Bool) -> Data? {
        let file = coverFile(path, size: size, for: link)
        if !offline {
            guard let saved = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  Date.now.timeIntervalSince(saved) < 7 * 24 * 60 * 60 else { return nil }
        }
        return try? Data(contentsOf: file)
    }

    static func hasThumbnail(_ path: String, for link: Q2Link) -> Bool {
        FileManager.default.fileExists(atPath: coverFile(path, size: thumbnailSize, for: link).path)
    }

    @MainActor static func saveCover(_ data: Data, path: String, size: Int, for link: Q2Link) {
        let directory = coverDirectory(for: link)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: coverFile(path, size: size, for: link), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            coverWrites += 1
            if coverWrites == 64 {
                coverWrites = 0
                trimCovers(in: directory)
            }
        } catch { }
    }

    private static func trimCovers(in directory: URL) {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else { return }
        let entries = files.compactMap { file -> (url: URL, size: Int, date: Date)? in
            guard let values = try? file.resourceValues(forKeys: keys), let size = values.fileSize else { return nil }
            return (file, size, values.contentModificationDate ?? .distantPast)
        }
        let limit = 96 * 1_024 * 1_024
        var total = entries.reduce(0) { $0 + $1.size }
        guard total > limit else { return }
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            guard total > limit else { break }
            if (try? manager.removeItem(at: entry.url)) != nil { total -= entry.size }
        }
    }
}

@MainActor enum DeckLinkStore {
    private static let address = "deck.base"
    private static let disconnected = "deck.disconnected"
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "EQ Studio Deck",
        kSecAttrAccount as String: "q2"
    ]

    static var isDisconnected: Bool {
        get { UserDefaults.standard.bool(forKey: disconnected) }
        set { UserDefaults.standard.set(newValue, forKey: disconnected) }
    }

    static func load() -> Q2Link? {
        guard let text = UserDefaults.standard.string(forKey: address), let base = URL(string: text) else { return nil }
        var result: CFTypeRef?
        var read = query
        read[kSecReturnData as String] = true
        guard SecItemCopyMatching(read as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return Q2Link(base: base, key: String(decoding: data, as: UTF8.self))
    }

    static func save(_ link: Q2Link) throws {
        let value: [String: Any] = [kSecValueData as String: Data(link.key.utf8)]
        var status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            var entry = query.merging(value) { _, new in new }
            entry[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(entry as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw DeckError.refused("Deck's sign-in couldn't be saved to Keychain.") }
        UserDefaults.standard.set(link.base.absoluteString, forKey: address)
        isDisconnected = false
    }

    static func forget() {
        SecItemDelete(query as CFDictionary)
        UserDefaults.standard.removeObject(forKey: address)
        UserDefaults.standard.removeObject(forKey: disconnected)
    }
}
