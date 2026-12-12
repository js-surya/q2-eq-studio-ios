// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation

/// A song's lyrics as the player shows them, and where they came from.
struct SongLyrics: Equatable {
    enum Source: Equatable { case card, lrclib }
    let lyrics: DeckLyrics
    let source: Source
}

/// Lyrics kept on the phone: the card's, saved as each song plays on Wi-Fi so SyncLink can show them
/// away from it, and LRCLIB's, so each song is looked up once. A song LRCLIB has none for is asked
/// again after a week.
enum LyricsStore {
    private static let directory = URL.cachesDirectory.appending(path: "Lyrics", directoryHint: .isDirectory)
    static let retryAfter: TimeInterval = 7 * 24 * 3600

    private struct Entry: Codable {
        var lyrics: DeckLyrics?
        var checked: Date
    }

    private static func file(_ key: String) -> URL {
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: name + ".json", directoryHint: .notDirectory)
    }

    private static func cardKey(_ trackID: String) -> String { "card|" + trackID }

    static func onlineKey(title: String, artist: String, seconds: Int) -> String {
        "lrclib|" + [title, artist].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }.joined(separator: "|")
            + "|\(seconds)"
    }

    private static func read(_ key: String) -> Entry? {
        guard let data = try? Data(contentsOf: file(key)) else { return nil }
        return try? JSONDecoder().decode(Entry.self, from: data)
    }

    private static func write(_ entry: Entry, key: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(entry) { try? data.write(to: file(key), options: .atomic) }
    }

    static func saveCard(_ lyrics: DeckLyrics, trackID: String) {
        guard !lyrics.lines.isEmpty else { return }
        write(Entry(lyrics: lyrics, checked: .now), key: cardKey(trackID))
    }

    static func card(trackID: String) -> DeckLyrics? { read(cardKey(trackID))?.lyrics }

    /// nil: never asked, or a "none" that's a week old; .some(nil): LRCLIB has none.
    static func online(_ key: String, now: Date = .now) -> DeckLyrics?? {
        guard let entry = read(key) else { return nil }
        if entry.lyrics == nil, now.timeIntervalSince(entry.checked) > retryAfter { return nil }
        return .some(entry.lyrics)
    }

    static func saveOnline(_ lyrics: DeckLyrics?, key: String) {
        write(Entry(lyrics: lyrics, checked: .now), key: key)
    }
}

/// LRCLIB (lrclib.net): free lyrics, no account. Asked only for a song with none on the card, when
/// Online Lyrics is on in Settings. It sees the song's title, artist, album and length.
enum OnlineLyrics {
    static let preferenceKey = "deck.online-lyrics"
    static var enabled: Bool { UserDefaults.standard.object(forKey: preferenceKey) as? Bool ?? true }

    private static let base = URL(string: "https://lrclib.net/api/")!
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        configuration.httpAdditionalHeaders = ["User-Agent": "Q2 Studio/\(version)"]
        return URLSession(configuration: configuration)
    }()

    private struct Record: Decodable {
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    /// The saved answer, else LRCLIB's. nil when it couldn't be asked (offline, or turned off): asked
    /// again next time. Empty lines: LRCLIB has none.
    static func lyrics(title: String, artist: String, album: String?, seconds: Int) async -> DeckLyrics? {
        let title = title.trimmingCharacters(in: .whitespaces)
        guard enabled, !title.isEmpty else { return nil }
        let key = LyricsStore.onlineKey(title: title, artist: artist, seconds: seconds)
        if let saved = LyricsStore.online(key) { return saved ?? DeckLyrics(synced: false, lines: []) }
        guard let found = await fetch(title: title, artist: artist, album: album, seconds: seconds) else { return nil }
        LyricsStore.saveOnline(found.lines.isEmpty ? nil : found, key: key)
        return found
    }

    private static func fetch(title: String, artist: String, album: String?, seconds: Int) async -> DeckLyrics? {
        // the exact song first (it needs the length), then a search whose length is within 2 seconds
        if seconds > 0 {
            var query = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist),
                         URLQueryItem(name: "duration", value: String(seconds))]
            if let album, !album.isEmpty { query.append(URLQueryItem(name: "album_name", value: album)) }
            switch await get("get", query: query, as: Record.self) {
            case .found(let record):
                if let lyrics = lyrics(from: record) { return lyrics }
            case .missing: break
            case .failed: return nil
            }
        }
        var query = [URLQueryItem(name: "track_name", value: title)]
        if !artist.isEmpty { query.append(URLQueryItem(name: "artist_name", value: artist)) }
        switch await get("search", query: query, as: [Record].self) {
        case .found(let records):
            let match = records.first { record in
                guard seconds > 0 else { return true }
                return abs((record.duration ?? 0) - Double(seconds)) <= 2
            }
            return match.flatMap(lyrics(from:)) ?? DeckLyrics(synced: false, lines: [])
        case .missing: return DeckLyrics(synced: false, lines: [])
        case .failed: return nil
        }
    }

    private enum Answer<T> { case found(T), missing, failed }

    private static func get<T: Decodable>(_ path: String, query: [URLQueryItem], as: T.Type) async -> Answer<T> {
        let url = base.appending(path: path).appending(queryItems: query)
        guard let (data, response) = try? await session.data(from: url),
              let status = (response as? HTTPURLResponse)?.statusCode else { return .failed }
        if status == 404 { return .missing }
        guard status == 200, let value = try? JSONDecoder().decode(T.self, from: data) else { return .failed }
        return .found(value)
    }

    private static func lyrics(from record: Record) -> DeckLyrics? {
        if record.instrumental == true { return DeckLyrics(synced: false, lines: []) }
        if let synced = record.syncedLyrics, let lyrics = LRC.parse(synced), lyrics.synced { return lyrics }
        if let plain = record.plainLyrics, let lyrics = LRC.parse(plain) { return lyrics }
        return nil
    }
}

/// An .lrc file's text: "[mm:ss.xx]line" lines, timed (several stamps on a line allowed), or plain lines.
enum LRC {
    static func parse(_ text: String) -> DeckLyrics? {
        var timed: [DeckLyrics.Line] = []
        var plain: [String] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            var rest = Substring(raw)
            var stamps: [Int] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                guard let ms = milliseconds(tag) else { break }
                stamps.append(ms)
                rest = rest[rest.index(after: close)...]
            }
            let line = rest.trimmingCharacters(in: .whitespaces)
            if stamps.isEmpty {
                // [ar:…] and the like are tags, not words
                if !line.isEmpty, !(line.hasPrefix("[") && line.hasSuffix("]")) { plain.append(line) }
            } else if !line.isEmpty {
                timed += stamps.map { DeckLyrics.Line(ms: $0, text: line) }
            }
        }
        if !timed.isEmpty { return DeckLyrics(synced: true, lines: timed.sorted { $0.ms < $1.ms }) }
        if !plain.isEmpty { return DeckLyrics(synced: false, lines: plain.map { DeckLyrics.Line(ms: 0, text: $0) }) }
        return nil
    }

    private static func milliseconds(_ tag: Substring) -> Int? {
        let parts = tag.split(separator: ":")
        guard parts.count == 2, let minutes = Int(parts[0]), let seconds = Double(parts[1]),
              minutes >= 0, seconds >= 0, seconds < 60 else { return nil }
        return minutes * 60_000 + Int((seconds * 1000).rounded())
    }
}
