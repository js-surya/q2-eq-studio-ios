// SPDX-License-Identifier: GPL-3.0-only
import ActivityKit
import CryptoKit
import Foundation
import UIKit

struct DeckActivityArtwork: Hashable, Sendable {
    let file: String?
    let data: Data?
}

enum DeckActivityArtworkStore {
    static let appGroupID = "group.me.suryajs.eqstudio"

    private static var directoryURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent("liveactivity", isDirectory: true)
    }

    static func store(_ image: UIImage?) -> DeckActivityArtwork? {
        guard let image, image.size.width > 0, image.size.height > 0 else { return nil }
        if let file = saveToAppGroup(image) {
            return DeckActivityArtwork(file: file, data: nil)
        }
        if let data = inlineThumbnail(image) {
            return DeckActivityArtwork(file: nil, data: data)
        }
        return nil
    }

    static func load(file: String?, data: Data?, maxPixels: CGFloat? = nil) -> UIImage? {
        let loaded: UIImage?
        if let file, !file.isEmpty, !file.contains("/"), !file.contains(".."),
           let url = directoryURL?.appendingPathComponent(file),
           let image = UIImage(contentsOfFile: url.path) {
            loaded = image
        } else {
            loaded = data.flatMap { UIImage(data: $0) }
        }
        guard let loaded else { return nil }
        if let maxPixels, maxPixels > 0,
           max(loaded.size.width * loaded.scale, loaded.size.height * loaded.scale) > maxPixels {
            return renderSquare(loaded, pixels: maxPixels)
        }
        return loaded
    }

    private static func saveToAppGroup(_ image: UIImage) -> String? {
        guard let dir = directoryURL,
              let rendered = renderSquare(image, pixels: 240),
              let data = rendered.jpegData(compressionQuality: 0.86) else { return nil }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let digest = SHA256.hash(data: data)
            let name = digest.prefix(8).map { String(format: "%02x", $0) }.joined() + ".jpg"
            let url = dir.appendingPathComponent(name)
            if !fm.fileExists(atPath: url.path) {
                try data.write(to: url, options: .atomic)
            }
            prune(in: dir, keeping: name)
            return name
        } catch {
            return nil
        }
    }

    private static func prune(in directory: URL, keeping currentName: String) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ), files.count > 8 else { return }
        let sorted = files
            .filter { $0.lastPathComponent != currentName }
            .sorted {
                let lhs = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let rhs = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return lhs < rhs
            }
        for url in sorted.prefix(max(0, sorted.count - 7)) {
            try? fm.removeItem(at: url)
        }
    }

    static func inlineThumbnail(_ image: UIImage) -> Data? {
        let maxBytes = 2_100
        for pixels in [96.0, 84.0, 72.0, 56.0, 48.0, 36.0] {
            guard let rendered = renderSquare(image, pixels: pixels) else { continue }
            for quality in [0.65, 0.52] {
                if let data = rendered.jpegData(compressionQuality: quality), data.count <= maxBytes {
                    return data
                }
            }
        }
        return nil
    }

    private static func renderSquare(_ image: UIImage, pixels: CGFloat) -> UIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: pixels, height: pixels)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let scale = pixels / min(image.size.width, image.size.height)
            let width = image.size.width * scale, height = image.size.height * scale
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(x: (pixels - width) / 2, y: (pixels - height) / 2, width: width, height: height))
        }
    }
}

struct DeckActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let isPlaying: Bool
        let title: String?
        let artist: String?
        let artwork: Data?
        let artworkFile: String?
        let trackID: String?
        let isFavourite: Bool?
        let isBluetooth: Bool?
        let startDate: Date?
        let endDate: Date?
        let elapsedSeconds: Int?
        let durationSeconds: Int?
        let accentHex: String?

        init(isPlaying: Bool, title: String?, artist: String?, artwork: DeckActivityArtwork? = nil,
             trackID: String? = nil, isFavourite: Bool? = nil, isBluetooth: Bool? = nil,
             startDate: Date? = nil, endDate: Date? = nil,
             elapsedSeconds: Int? = nil, durationSeconds: Int? = nil, accentHex: String? = nil) {
            let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasTrack = trimmedTitle.map { !$0.isEmpty } ?? false
            self.isPlaying = hasTrack && isPlaying
            self.title = hasTrack ? trimmedTitle.map { String(decoding: $0.utf8.prefix(180), as: UTF8.self) } : nil
            self.artist = hasTrack ? artist.map { String(decoding: $0.utf8.prefix(180), as: UTF8.self) } : nil
            self.artwork = hasTrack ? artwork?.data : nil
            self.artworkFile = hasTrack ? artwork?.file : nil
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
                && artworkFile == other.artworkFile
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
