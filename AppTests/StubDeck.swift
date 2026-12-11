// SPDX-License-Identifier: GPL-3.0-only
// A stand-in for Deck on 127.0.0.1: canned answers by method and path, and every request kept, so
// DeckClient is tested as it ships, through its own URLSession.
import Foundation
import Network
@testable import Q2_Studio

final class StubDeck: @unchecked Sendable {
    struct Request: Sendable {
        let method: String
        let path: String
        let query: [URLQueryItem]
        let headers: [String: String]
        let body: Data

        func header(_ name: String) -> String? {
            headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
        }

        var json: [String: Any]? { try? JSONSerialization.jsonObject(with: body) as? [String: Any] }
    }

    struct Reply: Sendable {
        var status = 200
        var headers: [String: String] = ["Content-Type": "application/json"]
        var body = Data()

        static func json(_ text: String, status: Int = 200, headers: [String: String] = [:]) -> Reply {
            Reply(status: status, headers: ["Content-Type": "application/json"].merging(headers) { $1 }, body: Data(text.utf8))
        }

        static func events(_ text: String) -> Reply {
            Reply(status: 200, headers: ["Content-Type": "text/event-stream"], body: Data(text.utf8))
        }

        static func status(_ code: Int) -> Reply { Reply(status: code, headers: [:]) }
    }

    private let lock = NSLock()
    private var kept: [Request] = []
    private var routes: [String: Reply] = [:]
    private let listener: NWListener
    private let queue = DispatchQueue(label: "StubDeck")
    private(set) var base: URL!

    var requests: [Request] { lock.withLock { kept } }

    init() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        let port: UInt16 = try await withCheckedThrowingContinuation { done in
            let once = OnceBox()
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready: once.run { done.resume(returning: listener.port?.rawValue ?? 0) }
                case let .failed(error): once.run { done.resume(throwing: error) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
        base = URL(string: "http://127.0.0.1:\(port)")!
    }

    deinit { listener.cancel() }

    /// What Deck answers to method and path (the query aside); anything else is a 404.
    func on(_ method: String, _ path: String, _ reply: Reply) {
        lock.withLock { routes["\(method) \(path)"] = reply }
    }

    var link: Q2Link { Q2Link(base: base, key: "KEY123") }
    var client: DeckClient { DeckClient(link: link) }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, Data())
    }

    private func receive(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, done, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let request = Self.parse(buffer) {
                self.answer(request, on: connection)
            } else if done || error != nil {
                connection.cancel()
            } else {
                self.receive(connection, buffer)
            }
        }
    }

    private static func parse(_ data: Data) -> Request? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let start = head[0].split(separator: " ")
        guard start.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in head.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[String(line[..<colon])] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = headers.first { $0.key.lowercased() == "content-length" }.flatMap { Int($0.value) } ?? 0
        let body = data[end.upperBound...]
        guard body.count >= length else { return nil }
        let target = URLComponents(string: String(start[1]))
        return Request(method: String(start[0]), path: target?.path ?? "", query: target?.queryItems ?? [],
                       headers: headers, body: Data(body.prefix(length)))
    }

    private func answer(_ request: Request, on connection: NWConnection) {
        let reply = lock.withLock {
            kept.append(request)
            return routes["\(request.method) \(request.path)"] ?? .json(#"{"error":"not found"}"#, status: 404)
        }
        var head = "HTTP/1.1 \(reply.status) Stub\r\nConnection: close\r\nContent-Length: \(request.method == "HEAD" ? 0 : reply.body.count)\r\n"
        for (name, value) in reply.headers { head += "\(name): \(value)\r\n" }
        var bytes = Data((head + "\r\n").utf8)
        if request.method != "HEAD" { bytes.append(reply.body) }
        connection.send(content: bytes, completion: .contentProcessed { _ in connection.cancel() })
    }
}

private final class OnceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func run(_ body: () -> Void) {
        let first = lock.withLock { () -> Bool in
            defer { done = true }
            return !done
        }
        if first { body() }
    }
}

/// The DeckError a call threw, as text a test can compare.
func deckError(isolation: isolated (any Actor)? = #isolation, _ body: () async throws -> Void) async -> String? {
    do {
        try await body()
        return nil
    } catch let error as DeckError {
        switch error {
        case .signIn: return "signIn"
        case .missing: return "missing"
        case .invalid: return "invalid"
        case let .refused(message): return "refused: \(message)"
        }
    } catch {
        return "other: \(error)"
    }
}
