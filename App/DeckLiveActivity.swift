// SPDX-License-Identifier: GPL-3.0-only
@preconcurrency import ActivityKit
import Foundation
import os
import UIKit

@MainActor
final class DeckLiveActivity {
    static let shared = DeckLiveActivity()
    static let preferenceKey = "deck.liveActivity.enabled"
    private let logger = Logger(subsystem: "me.suryajs.eqstudio", category: "LiveActivity")

    enum Snapshot: Hashable {
        case waiting
        case disconnected
        case connected(DeckActivityAttributes.ContentState)
    }

    private var activity: Activity<DeckActivityAttributes>?
    private var sendingCommand = false
    private var bluetoothUpdate: Task<Void, Never>?
    private var pendingDisconnect: Task<Void, Never>?
    private var bluetoothArtwork: (path: String, data: Data?)?
    private var latestSync: (snapshot: Snapshot, foreground: Bool, immediate: Bool)?
    private var syncTask: Task<Void, Never>?

    private static func accentHex() -> String? {
        UserDefaults.standard.bool(forKey: "deck.follow-q2-accent") ? DeckSession.shared.q2AccentHex : nil
    }

    func bluetoothChanged() {
        bluetoothUpdate?.cancel()
        bluetoothUpdate = Task {
            let deck = DeckSession.shared
            let remote = deck.syncLink
            guard remote.connected else {
                bluetoothArtwork = nil
                if !deck.online { await enqueueSync(.disconnected, foreground: false, immediate: true)?.value }
                return
            }
            let foreground = UIApplication.shared.applicationState != .background
            let path = remote.trackPath
            let cached = bluetoothArtwork.flatMap { $0.path == path ? $0.data : nil }
            await enqueueSync(.connected(bluetoothState(remote, artwork: cached)), foreground: foreground)?.value
            guard !Task.isCancelled, remote.connected, let path, remote.trackPath == path,
                  bluetoothArtwork?.path != path,
                  UserDefaults.standard.object(forKey: Self.preferenceKey) as? Bool != false else { return }
            let cover = await deck.bluetoothCover(path: path, pixels: DeckLibraryCache.thumbnailSize)
            guard !Task.isCancelled, remote.connected, remote.trackPath == path else { return }
            let data = Self.artworkThumbnail(cover)
            bluetoothArtwork = (path, data)
            if let data {
                let isForeground = UIApplication.shared.applicationState != .background
                await enqueueSync(.connected(bluetoothState(remote, artwork: data)), foreground: isForeground)?.value
            }
        }
    }

    private func bluetoothState(_ remote: SyncLinkRemote, artwork: Data?) -> DeckActivityAttributes.ContentState {
        let elapsed = max(0, remote.elapsedSeconds)
        let duration = max(0, remote.durationSeconds)
        let (startDate, endDate) = timerRange(isPlaying: remote.isPlaying, elapsedSeconds: elapsed, durationSeconds: duration)
        return .init(isPlaying: remote.isPlaying, title: remote.trackTitle, artist: remote.trackArtist,
                     artwork: artwork, isBluetooth: true, startDate: startDate, endDate: endDate,
                     elapsedSeconds: elapsed, durationSeconds: duration, accentHex: Self.accentHex())
    }

    func timerRange(isPlaying: Bool, elapsedSeconds: Int, durationSeconds: Int) -> (Date?, Date?) {
        guard isPlaying, durationSeconds > 0 else { return (nil, nil) }
        let clamped = min(max(0, elapsedSeconds), durationSeconds)
        let wholeStart = floor(Date.now.timeIntervalSince1970) - Double(clamped)
        let start = Date(timeIntervalSince1970: wholeStart)
        return (start, start.addingTimeInterval(Double(durationSeconds)))
    }

    static func artworkThumbnail(_ image: UIImage?) -> Data? {
        guard let image, image.size.width > 0, image.size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        // The entire Live Activity payload must fit within 4 KB, including base64 and metadata.
        for pixels in [72.0, 56.0, 48.0, 36.0] {
            let size = CGSize(width: pixels, height: pixels)
            let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.65) { context in
                let scale = pixels / min(image.size.width, image.size.height)
                let width = image.size.width * scale, height = image.size.height * scale
                UIColor.black.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                image.draw(in: CGRect(x: (pixels - width) / 2, y: (pixels - height) / 2, width: width, height: height))
            }
            if data.count <= 1_900 { return data }
        }
        return nil
    }

    func run(_ action: DeckActivityAction, trackID: String?, isBluetooth: Bool?) async throws {
        guard UserDefaults.standard.object(forKey: Self.preferenceKey) as? Bool != false else { return }
        let deck = DeckSession.shared
        let useBluetooth = isBluetooth ?? deck.syncLink.connected
        if action == .disconnect {
            guard useBluetooth == deck.syncLink.connected else { return }
            deck.disconnect()
            await enqueueSync(.disconnected, foreground: false, immediate: true)?.value
            return
        }
        if useBluetooth {
            guard deck.syncLink.connected else { return }
            switch action {
            case .toggle: await deck.syncLink.togglePlayback()?.value
            case .prev: deck.syncLink.skip(forward: false)
            case .next: deck.syncLink.skip(forward: true)
            case .disconnect, .favourite: break
            }
            return
        }
        guard !sendingCommand, let link = deck.wifiLink else { return }
        sendingCommand = true
        defer { sendingCommand = false }
        let client = DeckClient(link: link)
        do {
            let fresh: DeckState
            if action == .favourite {
                let before = try await client.playbackSnapshot()
                guard deck.wifiLink == link else { return }
                let matchesTarget = trackID == nil || before.track?.id == trackID
                if before.connected == true, matchesTarget, let favourite = before.heart {
                    try await client.command(DeckCommand(op: "heart", on: !favourite))
                    fresh = try await client.playbackSnapshot()
                } else {
                    fresh = before
                }
            } else {
                try await client.command(DeckCommand(op: action.rawValue))
                fresh = try await client.playbackSnapshot()
            }
            guard deck.wifiLink == link else { return }
            deck.applyPlaybackState(fresh, full: true)
            guard fresh.connected == true else {
                await enqueueSync(.disconnected, foreground: false)?.value
                return
            }
            let playing = fresh.playback?.status == "playing"
            let elapsed = max(0, (fresh.playback?.posMs ?? 0) / 1000)
            let duration = max(0, (fresh.playback?.lenMs ?? 0) / 1000)
            let (startDate, endDate) = timerRange(isPlaying: playing, elapsedSeconds: elapsed, durationSeconds: duration)
            let state = DeckActivityAttributes.ContentState(isPlaying: playing, title: fresh.track?.title,
                                                            artist: fresh.track?.artist, artwork: deck.activityArtwork,
                                                            trackID: fresh.track?.id, isFavourite: fresh.heart,
                                                            startDate: startDate, endDate: endDate,
                                                            elapsedSeconds: elapsed, durationSeconds: duration,
                                                            accentHex: Self.accentHex())
            let foreground = UIApplication.shared.applicationState != .background
            await enqueueSync(.connected(state), foreground: foreground)?.value
            if state.artwork == nil, let path = fresh.track?.art, fresh.track?.title != nil {
                let media = deck.mediaID
                let data = try? await client.artwork(path, size: DeckLibraryCache.thumbnailSize)
                let artwork = Self.artworkThumbnail(data.flatMap { UIImage(data: $0) })
                guard !Task.isCancelled, deck.wifiLink == link, deck.mediaID == media, let artwork else { return }
                deck.rememberActivityArtwork(artwork, for: media)
                let refreshedPlaying = deck.playback?.status == "playing"
                let refreshedElapsed = max(0, (deck.playback?.posMs ?? 0) / 1000)
                let refreshedDuration = max(0, (deck.playback?.lenMs ?? 0) / 1000)
                let (refreshedStart, refreshedEnd) = timerRange(isPlaying: refreshedPlaying, elapsedSeconds: refreshedElapsed,
                                                                durationSeconds: refreshedDuration)
                let isForeground = UIApplication.shared.applicationState != .background
                await enqueueSync(.connected(.init(isPlaying: refreshedPlaying, title: deck.track?.title,
                                                   artist: deck.track?.artist, artwork: artwork,
                                                   trackID: deck.track?.id, isFavourite: deck.heart,
                                                   startDate: refreshedStart, endDate: refreshedEnd,
                                                   elapsedSeconds: refreshedElapsed, durationSeconds: refreshedDuration,
                                                   accentHex: Self.accentHex())),
                                  foreground: isForeground)?.value
            }
        } catch {
            guard !Task.isCancelled, deck.wifiLink == link else { return }
            switch error {
            case is URLError, DeckError.signIn:
                await enqueueSync(.disconnected, foreground: false)?.value
            default:
                break
            }
            throw error
        }
    }

    private func activeActivity() -> Activity<DeckActivityAttributes>? {
        if let activity, activity.activityState == .active || activity.activityState == .stale {
            return activity
        }
        self.activity = nil
        return Activity<DeckActivityAttributes>.activities.first {
            $0.activityState == .active || $0.activityState == .stale
        }
    }

    @discardableResult
    func enqueueSync(_ snapshot: Snapshot, foreground: Bool, immediate: Bool = false) -> Task<Void, Never>? {
        if case .waiting = snapshot {
            pendingDisconnect?.cancel()
            pendingDisconnect = nil
            if latestSync == nil { return syncTask }
        } else {
            let mergedForeground = foreground || (latestSync?.foreground ?? false)
            latestSync = (snapshot, mergedForeground, immediate)
        }
        if let syncTask { return syncTask }
        let task = Task {
            while let next = latestSync {
                latestSync = nil
                await sync(next.snapshot, foreground: next.foreground, immediate: next.immediate)
            }
            syncTask = nil
        }
        syncTask = task
        return task
    }

    private func sync(_ snapshot: Snapshot, foreground: Bool, immediate: Bool = false) async {
        guard !Task.isCancelled else { return }
        let current = activeActivity()
        let timestamp = Date.now
        switch snapshot {
        case .waiting:
            pendingDisconnect?.cancel()
            pendingDisconnect = nil
            return
        case .disconnected:
            guard let current else {
                pendingDisconnect?.cancel()
                pendingDisconnect = nil
                activity = nil
                return
            }
            if immediate {
                pendingDisconnect?.cancel()
                pendingDisconnect = nil
                activity = nil
                await current.end(nil, dismissalPolicy: .immediate, timestamp: timestamp)
            } else if pendingDisconnect == nil {
                pendingDisconnect = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(12))
                    guard !Task.isCancelled, let self else { return }
                    self.pendingDisconnect = nil
                    let target = self.activeActivity()
                    self.activity = nil
                    await target?.end(nil, dismissalPolicy: .immediate, timestamp: .now)
                }
            }
        case .connected(let state):
            pendingDisconnect?.cancel()
            pendingDisconnect = nil
            let prefEnabled = UserDefaults.standard.object(forKey: Self.preferenceKey) as? Bool != false
            let sourceAllowed = state.isBluetooth == true ? DeckSession.shared.syncLink.connected : !DeckLinkStore.isDisconnected
            let systemAllowed = ActivityAuthorizationInfo().areActivitiesEnabled
            guard prefEnabled, sourceAllowed, systemAllowed else {
                logger.notice("Skipping Live Activity: pref=\(prefEnabled) source=\(sourceAllowed) system=\(systemAllowed)")
                return
            }
            let content = ActivityContent(state: state, staleDate: nil)
            if let current {
                activity = current
                guard !current.content.state.isSignificantlyEqual(to: state) || current.activityState == .stale else { return }
                await current.update(content, alertConfiguration: nil, timestamp: timestamp)
                logger.notice("Updated Live Activity title=\(state.title ?? "<idle>", privacy: .public)")
            } else if foreground {
                do {
                    activity = try Activity.request(attributes: DeckActivityAttributes(), content: content, pushType: nil)
                    logger.notice("Started Live Activity title=\(state.title ?? "<idle>", privacy: .public) id=\(self.activity?.id ?? "", privacy: .public)")
                } catch {
                    logger.error("Activity.request failed: \(String(describing: error), privacy: .public)")
                }
            } else {
                logger.notice("Skipped starting Live Activity because app is not foreground (activities=\(Activity<DeckActivityAttributes>.activities.count))")
            }
        }
    }
}
