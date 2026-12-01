// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Security

struct DeckTrack: Decodable, Identifiable {
    let id: String?
    let title: String
    let artist: String
    let album: String
    let art: String?
}

struct DeckPlayback: Decodable {
    let status: String
    let posMs: Int
    let lenMs: Int
}

struct DeckState: Decodable {
    enum CodingKeys: String, CodingKey { case connected, playback, track, output }
    let connected: Bool?
    let playback: DeckPlayback?
    let track: DeckTrack?
    let includesTrack: Bool
    let output: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        connected = try c.decodeIfPresent(Bool.self, forKey: .connected)
        playback = try c.decodeIfPresent(DeckPlayback.self, forKey: .playback)
        track = try c.decodeIfPresent(DeckTrack.self, forKey: .track)
        includesTrack = c.contains(.track)
        output = try c.decodeIfPresent(String.self, forKey: .output)
    }
}

struct DeckLyrics: Decodable {
    struct Line: Decodable {
        let ms: Int
        let text: String
    }
    let synced: Bool
    let lines: [Line]
}

struct DeckQueue: Decodable {
    struct Item: Decodable, Identifiable {
        let i: Int
        let title: String
        let artist: String
        var id: Int { i }
    }
    let pos: Int
    let items: [Item]
}

struct DeckLibrary: Decodable {
    struct Album: Decodable, Identifiable {
        let id: String
        let title: String
        let artist: String
    }
    struct Track: Decodable, Identifiable {
        let id: String
        let t: String
        let a: String
        let al: Int
        let n: Int
        let d: Int
    }
    let albums: [Album]
    let tracks: [Track]
}

struct DeckFolder: Decodable {
    struct Directory: Decodable, Identifiable {
        let name: String
        let path: String
        var id: String { path }
    }
    let dirs: [Directory]?
    let tracks: [String]?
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
}

struct DeckCommand: Encodable {
    let op: String
    var ms: Int? = nil
    var index: Int? = nil
    var tracks: [String]? = nil
    var start: Int? = nil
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
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 24 * 60 * 60
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    static func address(_ text: String) -> URL? {
        Q2Link.base(typed: text, port: 8030)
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
        struct Info: Decodable { let name: String }
        let info: Info = try await read("api/info")
        guard info.name == "Deck" else { throw DeckError.invalid }
    }

    @MainActor func monitor(_ receive: (DeckState, Bool) -> Void) async throws {
        let (bytes, response) = try await Self.session.bytes(for: request("api/events", timeout: 35))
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
                    receive(state, event == "state")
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
    func library() async throws -> DeckLibrary { try await read("api/library", timeout: 45) }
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

    func mix(_ key: String, operation: String? = nil, ids: [Int]? = nil) async throws -> DeckMix {
        struct Request: Encodable { let key: String; let op: String?; let ids: [Int]? }
        return try await read("api/mix", method: "POST",
                              json: JSONEncoder().encode(Request(key: key, op: operation, ids: ids)), timeout: 65)
    }

    func save(_ mix: DeckMix) async throws -> String {
        struct Request: Encodable { let key: String; let op = "save"; let ids: [Int] }
        struct Reply: Decodable { let saved: Bool; let said: String }
        let reply: Reply = try await read("api/mix", method: "POST",
                                          json: JSONEncoder().encode(Request(key: mix.key, ids: mix.songs.map(\.id))), timeout: 65)
        if !reply.saved { throw DeckError.refused(reply.said) }
        return reply.said
    }

    func artwork(_ path: String) async throws -> Data {
        guard let route = URLComponents(string: path), route.scheme == nil, route.host == nil,
              route.path.hasPrefix("/api/art/"), !route.path.split(separator: "/").contains("..") else {
            throw DeckError.invalid
        }
        var request = request(String(route.path.dropFirst()))
        request.url?.append(queryItems: (route.queryItems ?? []).filter { $0.name != "s" } + [.init(name: "s", value: "384")])
        let (data, response) = try await Self.session.data(for: request)
        _ = try Self.checked(response, data: data)
        return data
    }
}

@MainActor enum DeckLinkStore {
    private static let address = "deck.base"
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "EQ Studio Deck",
        kSecAttrAccount as String: "q2"
    ]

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
    }

    static func forget() {
        SecItemDelete(query as CFDictionary)
        UserDefaults.standard.removeObject(forKey: address)
    }
}
