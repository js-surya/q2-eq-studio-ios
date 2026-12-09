// SPDX-License-Identifier: GPL-3.0-only
import ActivityKit
import Foundation

struct DeckActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let isPlaying: Bool
        let title: String?
        let artist: String?
        let artwork: Data?
        let trackID: String?
        let isFavourite: Bool?
        let isBluetooth: Bool?
        let startDate: Date?
        let endDate: Date?
        let elapsedSeconds: Int?
        let durationSeconds: Int?
        let accentHex: String?

        init(isPlaying: Bool, title: String?, artist: String?, artwork: Data? = nil,
             trackID: String? = nil, isFavourite: Bool? = nil, isBluetooth: Bool? = nil,
             startDate: Date? = nil, endDate: Date? = nil,
             elapsedSeconds: Int? = nil, durationSeconds: Int? = nil, accentHex: String? = nil) {
            let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasTrack = trimmedTitle.map { !$0.isEmpty } ?? false
            self.isPlaying = hasTrack && isPlaying
            self.title = hasTrack ? trimmedTitle.map { String(decoding: $0.utf8.prefix(180), as: UTF8.self) } : nil
            self.artist = hasTrack ? artist.map { String(decoding: $0.utf8.prefix(180), as: UTF8.self) } : nil
            self.artwork = hasTrack ? artwork : nil
            self.trackID = hasTrack ? trackID : nil
            self.isFavourite = hasTrack ? isFavourite : nil
            self.isBluetooth = isBluetooth
            self.startDate = (hasTrack && isPlaying) ? startDate : nil
            self.endDate = (hasTrack && isPlaying) ? endDate : nil
            self.elapsedSeconds = hasTrack ? elapsedSeconds : nil
            self.durationSeconds = hasTrack ? durationSeconds : nil
            self.accentHex = accentHex
        }

        func isSignificantlyEqual(to other: Self) -> Bool {
            isPlaying == other.isPlaying
                && title == other.title
                && artist == other.artist
                && artwork == other.artwork
                && trackID == other.trackID
                && isFavourite == other.isFavourite
                && isBluetooth == other.isBluetooth
                && accentHex == other.accentHex
                && durationSeconds == other.durationSeconds
                && (isPlaying
                    ? abs((startDate?.timeIntervalSince1970 ?? 0) - (other.startDate?.timeIntervalSince1970 ?? 0)) < 2.5
                    : elapsedSeconds == other.elapsedSeconds)
        }
    }
}
