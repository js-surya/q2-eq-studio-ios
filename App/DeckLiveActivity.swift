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
    private var bluetoothArtwork: (path: String, artwork: DeckActivityArtwork?)?
    private var latestSync: (snapshot: Snapshot, foreground: Bool, immediate: Bool)?
    private var syncTask: Task<Void, Never>?

    private init() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                await DeckLiveActivity.shared.dismissAllImmediately()
            }
            let activities = Activity<DeckActivityAttributes>.activities
            guard !activities.isEmpty else { return }
            let done = DispatchSemaphore(value: 0)
            Task.detached {
                for item in activities {
                    await item.end(nil, dismissalPolicy: .immediate, timestamp: .now)
                }
                done.signal()
            }
            _ = done.wait(timeout: .now() + .milliseconds(400))
        }
    }

    func dismissAllImmediately() async {
        pendingDisconnect?.cancel()
        pendingDisconnect = nil
        latestSync = nil
        activity = nil
        for item in Activity<DeckActivityAttributes>.activities {
            await item.end(nil, dismissalPolicy: .immediate, timestamp: .now)
        }
    }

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
            if remote.trackTitle != nil, remote.durationSeconds <= 0 {
                // Coalesce track-change metadata (0x0c) with the trailing duration packet (0x0e).
                try? await Task.sleep(for: .milliseconds(160))
                guard !Task.isCancelled, remote.connected else { return }
            }
            let resolvedArtwork: DeckActivityArtwork?
            if let path, bluetoothArtwork?.path == path {
                resolvedArtwork = bluetoothArtwork?.artwork
            } else if let path, UserDefaults.standard.object(forKey: Self.preferenceKey) as? Bool != false {
                let cover = await deck.bluetoothCover(path: path, pixels: DeckLibraryCache.thumbnailSize)
                guard !Task.isCancelled, remote.connected, remote.trackPath == path else { return }
                let stored = DeckActivityArtworkStore.store(cover)
                bluetoothArtwork = (path, stored)
                resolvedArtwork = stored
            } else {
                resolvedArtwork = nil
            }
            let isForeground = foreground || UIApplication.shared.applicationState != .background
            await enqueueSync(.connected(bluetoothState(remote, artwork: resolvedArtwork)), foreground: isForeground)?.value
        }
    }

    private func bluetoothState(_ remote: SyncLinkRemote, artwork: DeckActivityArtwork?) -> DeckActivityAttributes.ContentState {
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

    static func artworkThumbnail(_ image: UIImage?) -> DeckActivityArtwork? {
        DeckActivityArtworkStore.store(image)
    }

    /// A Lock Screen volume press (#15): 5% of the Q2's range, at least one step, down or up.
    nonisolated static func volumeStep(max: Int, up: Bool) -> Int {
        let step = Swift.max(1, (max + 10) / 20)
        return up ? step : -step
    }

    /// A press on the Live Activity or a control, or one of Siri's shortcuts.
    /// `forActivity` false is for those that work with the Live Activity switched off.
    func run(_ action: DeckActivityAction, trackID: String?, isBluetooth: Bool?, forActivity: Bool = true) async throws {
        guard !forActivity || UserDefaults.standard.object(forKey: Self.preferenceKey) as? Bool != false else { return }
        let backgroundTask = BackgroundTaskBox(name: "DeckLiveActivityAction")
        defer { backgroundTask.end() }
        let deck = DeckSession.shared
        let useBluetooth = isBluetooth ?? deck.syncLink.connected
        if action == .disconnect {
            guard useBluetooth == deck.syncLink.connected else { return }
            deck.disconnect()
            await enqueueSync(.disconnected, foreground: false, immediate: true)?.value
            return
        }
        if useBluetooth {
            if !deck.syncLink.connected {
                deck.syncLink.autoReconnectIfNeeded()
                for _ in 0..<30 where !deck.syncLink.connected {
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
            guard deck.syncLink.connected else {
                await enqueueSync(.disconnected, foreground: false, immediate: true)?.value
                return
            }
            switch action {
            case .toggle: await deck.syncLink.togglePlayback()?.value
            case .prev: await deck.syncLink.skip(forward: false)?.value
            case .next: await deck.syncLink.skip(forward: true)?.value
            case .volumeDown, .volumeUp:
                let link = deck.syncLink
                link.setVolume(link.volume + Self.volumeStep(max: link.maxVolume, up: action == .volumeUp))
            case .favourite: deck.syncLink.toggleFavourite()
            case .disconnect: break
            }
            try? await Task.sleep(for: .milliseconds(250))
            await bluetoothUpdate?.value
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
            } else if action == .volumeDown || action == .volumeUp {
                // the Q2's own level, read fresh: the app's may be stale after a while locked
                let before = try await client.playbackSnapshot()
                guard deck.wifiLink == link, let volume = before.volume, volume.max > 0 else { return }
                let level = volume.level + Self.volumeStep(max: volume.max, up: action == .volumeUp)
                try await client.command(DeckCommand(op: "volume", level: min(volume.max, max(0, level))))
                fresh = try await client.playbackSnapshot()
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
            if state.artwork == nil && state.artworkFile == nil, let path = fresh.track?.art, fresh.track?.title != nil {
                let media = deck.mediaID
                let data = try? await client.artwork(path, size: DeckLibraryCache.thumbnailSize)
                let artwork = DeckActivityArtworkStore.store(data.flatMap { UIImage(data: $0) })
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
                await enqueueSync(.disconnected, foreground: false, immediate: true)?.value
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
