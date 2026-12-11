// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct DeckBluetoothNowPlaying: View {
    let deck: DeckSession
    var library: DeckLibrary? = nil
    var onNavigate: ((DeckLibraryRoute) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.deckAccent) private var deckAccent
    @State private var cover: UIImage?
    @State private var cachedLibrary: DeckLibrary?
    @State private var volumeDraft: Double?
    @State private var scrub: Double? // seconds while the position is dragged (#14)
    /// an iPad held upright: the cover's width, which the titles and controls take (#15)
    @State private var coverColumn: CGFloat?
    @State private var lastVolumeSentAt: ContinuousClock.Instant = .now - .seconds(1)

    private var remote: SyncLinkRemote { deck.syncLink }

    private enum Layout {
        case single(widePortrait: Bool)
        case sideBySide(leftWidth: CGFloat, gap: CGFloat)
        case stacked(topHeight: CGFloat, gap: CGFloat)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { space in
                if remote.trackTitle != nil {
                    layoutContent(for: layout(in: space), size: space.size)
                } else {
                    ContentUnavailableView("Nothing Playing", systemImage: "play.circle",
                                           description: Text("Choose a song from your Q2 or cached library."))
                }
            }
            .background {
                DeckArtworkBackdrop(image: cover)
                    .ignoresSafeArea()
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close Player", systemImage: "chevron.down") { dismiss() }
                        .labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 5) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .foregroundStyle(deckAccent)
                        Text("SyncLink")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption.weight(.semibold))
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Connected via SyncLink")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Library", systemImage: "music.note.house") { dismiss() }
                        .labelStyle(.iconOnly)
                        .tint(deckAccent)
                }
            }
            .settingsButton()
        }
        .task(id: deck.savedLink?.key) {
            guard library == nil, cachedLibrary == nil, let link = deck.savedLink else { return }
            cachedLibrary = await DeckLibraryCache.load(for: link)
        }
        .task(id: remote.trackPath) {
            cover = nil
            guard let path = remote.trackPath else { return }
            let image = await deck.bluetoothCover(path: path, pixels: 384)
            if !Task.isCancelled, remote.trackPath == path { cover = image }
        }
        .onChange(of: remote.connected) {
            if !remote.connected { dismiss() }
        }
    }

    private func layout(in space: GeometryProxy) -> Layout {
        guard Orientations.usesAdaptiveDeckLayout else { return .single(widePortrait: false) }
        if let fold = Orientations.activeInteriorFold(space) {
            if fold.height > fold.width {
                return .sideBySide(leftWidth: fold.minX, gap: fold.width)
            }
            return .stacked(topHeight: fold.minY, gap: fold.height)
        }
        let window = Orientations.windowSize() ?? space.size
        if space.size.width >= 760, window.width > window.height * 1.15 {
            return .sideBySide(leftWidth: (space.size.width * 0.5).rounded(), gap: 16)
        }
        return .single(widePortrait: space.size.width >= 600)
    }

    @ViewBuilder private func layoutContent(for layout: Layout, size: CGSize) -> some View {
        switch layout {
        case let .single(widePortrait):
            VStack(spacing: 0) {
                GeometryReader { space in
                    let coverSize = widePortrait
                        ? min((space.size.width * 0.76).rounded(), max(0, space.size.width - 44), max(0, space.size.height - 16))
                        : min(440, max(140, space.size.height - 16), max(0, space.size.width - 48))  // as Apple Music's (#15)
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        coverView(size: coverSize)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onChange(of: widePortrait ? coverSize : nil, initial: true) { _, size in coverColumn = size }
                }
                titles
                    .frame(maxWidth: widePortrait ? coverColumn ?? 460 : 460)
                    .padding(.horizontal, 28)
                    .padding(.top, widePortrait ? 8 : 4)
                controls(compact: false, column: widePortrait ? coverColumn : nil)
                Spacer(minLength: widePortrait ? 24 : 52)
                    .frame(maxHeight: widePortrait ? 40 : 68)
            }

        case let .sideBySide(leftWidth, gap):
            let rightWidth = max(0, size.width - leftWidth - gap)
            HStack(spacing: 0) {
                GeometryReader { space in
                    coverView(size: min(440, max(0, space.size.width - 44), max(0, space.size.height - 32)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(width: leftWidth)
                Color.clear.frame(width: gap).accessibilityHidden(true)
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    titles
                        .frame(maxWidth: 460)
                        .padding(.horizontal, 28)
                    controls(compact: true)
                    Spacer(minLength: 0)
                }
                .frame(width: rightWidth)
            }

        case let .stacked(topHeight, gap):
            VStack(spacing: 0) {
                GeometryReader { space in
                    coverView(size: max(0, min(320, space.size.width - 44, space.size.height - 22)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(height: topHeight)
                Color.clear.frame(height: gap).accessibilityHidden(true)
                VStack(spacing: 0) {
                    titles
                        .frame(maxWidth: 420)
                        .padding(.horizontal, 28)
                        .padding(.top, 6)
                    controls(compact: true)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func coverView(size: CGFloat) -> some View {
        DeckCover(image: cover)
            .frame(width: max(0, size), height: max(0, size))
            .shadow(color: .black.opacity(0.24), radius: 22, y: 12)
    }

    private var matchedTrack: DeckLibrary.Track? {
        guard let path = remote.trackPath, let activeLibrary = library ?? cachedLibrary else { return nil }
        return activeLibrary.tracks.first { $0.cardPath == path }
    }

    private var albumRouteID: String? {
        guard let activeLibrary = library ?? cachedLibrary, let track = matchedTrack,
              activeLibrary.albums.indices.contains(track.al) else { return nil }
        return activeLibrary.albums[track.al].id
    }

    private var artistRouteID: String? {
        guard let activeLibrary = library ?? cachedLibrary, let track = matchedTrack else { return nil }
        return activeLibrary.artistID(forAlbumIndex: track.al)
            ?? activeLibrary.artist(matching: remote.trackArtist ?? "")?.id
    }

    private var titles: some View {
        let activeLibrary = library ?? cachedLibrary
        let albumTitle = matchedTrack.flatMap { track in
            activeLibrary?.albums.indices.contains(track.al) == true ? activeLibrary?.albums[track.al].title : nil
        }
        let canNavigate = onNavigate != nil && (albumRouteID != nil || artistRouteID != nil)
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Button {
                    if let albumID = albumRouteID {
                        dismiss()
                        onNavigate?(.album(albumID))
                    }
                } label: {
                    Text(remote.trackTitle ?? "Nothing Playing")
                        .font(.system(.title2, weight: .semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
                .disabled(albumRouteID == nil || onNavigate == nil)
                .accessibilityAddTraits(.isHeader)

                if let artist = remote.trackArtist, !artist.isEmpty {
                    Button {
                        if let artistID = artistRouteID {
                            dismiss()
                            onNavigate?(.artist(artistID))
                        } else if let albumID = albumRouteID {
                            dismiss()
                            onNavigate?(.album(albumID))
                        }
                    } label: {
                        Marquee(text: artist, font: .subheadline)
                            .foregroundStyle(.secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled((artistRouteID == nil && albumRouteID == nil) || onNavigate == nil)
                }

                if let albumTitle, !albumTitle.isEmpty {
                    Button {
                        if let albumID = albumRouteID {
                            dismiss()
                            onNavigate?(.album(albumID))
                        }
                    } label: {
                        Marquee(text: albumTitle, font: .caption)
                            .foregroundStyle(.tertiary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(albumRouteID == nil || onNavigate == nil)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if canNavigate {
                Menu {
                    if let albumID = albumRouteID {
                        Button {
                            dismiss()
                            onNavigate?(.album(albumID))
                        } label: {
                            Label("Go to Album", systemImage: "square.stack")
                            if let albumTitle, !albumTitle.isEmpty { Text(albumTitle) }
                        }
                    }
                    if let artistID = artistRouteID {
                        Button {
                            dismiss()
                            onNavigate?(.artist(artistID))
                        } label: {
                            Label("Go to Artist", systemImage: "person")
                            if let artist = remote.trackArtist, !artist.isEmpty { Text(artist) }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .background(.fill.tertiary, in: .circle)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More for \(remote.trackTitle ?? "track")")
            }
        }
    }

    private func controls(compact: Bool, column: CGFloat? = nil) -> some View {
        let duration = max(0, remote.durationSeconds)
        let live = duration > 0 ? min(max(0, remote.elapsedSeconds), duration) : max(0, remote.elapsedSeconds)
        let elapsed = scrub.map { Int($0) } ?? live
        let progress = duration > 0 ? Double(elapsed) / Double(duration) : 0
        let canSeek = remote.connected && duration > 0
        return VStack(spacing: 4) {
            VStack(spacing: compact ? 2 : 4) {
                // SyncLink seeks in seconds (SyncLinkRemote.seek): dragged, then sent as the finger lifts
                DeckSliderTrack(progress: progress, tracking: scrub != nil, fill: .primary.opacity(0.86)) { fraction in
                    if canSeek { scrub = fraction * Double(duration) }
                } onEnd: { fraction in
                    guard canSeek else { return }
                    remote.seek(to: Int(fraction * Double(duration)))
                    scrub = nil
                }
                    .frame(height: 32)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Playback Position")
                    .accessibilityValue(duration > 0 ? "\(time(elapsed)) of \(time(duration))" : time(elapsed))
                    .accessibilityAdjustableAction { direction in
                        guard canSeek else { return }
                        switch direction {
                        case .increment: remote.seek(to: live + 10)
                        case .decrement: remote.seek(to: live - 10)
                        @unknown default: break
                        }
                    }
                    .disabled(!canSeek)
                HStack {
                    Text(time(elapsed))
                    Spacer()
                    Text("−" + time(max(0, duration - elapsed)))
                        .accessibilityLabel("\(time(max(0, duration - elapsed))) remaining")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    DeckTransportButton(title: "Previous Track", icon: "backward.fill", compact: compact) {
                        remote.skip(forward: false)
                    }
                    DeckTransportButton(title: remote.isPlaying ? "Pause" : "Play",
                                        icon: remote.isPlaying ? "pause.fill" : "play.fill",
                                        primary: true, compact: compact) {
                        remote.togglePlayback()
                    }
                    DeckTransportButton(title: "Next Track", icon: "forward.fill", compact: compact) {
                        remote.skip(forward: true)
                    }
                }
                .frame(maxWidth: column.map { $0 * 0.6 } ?? 360)
                .frame(maxWidth: .infinity)
                .disabled(remote.trackTitle == nil)
            }
            .padding(.horizontal, 8)
            if remote.hasVolume, remote.maxVolume > 0 {
                volumeSlider(compact: compact)
                    .padding(.horizontal, 12)
            }
        }
        .frame(maxWidth: column.map { $0 + 16 } ?? 476)  // the cover's width on an iPad held upright (#15)
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, compact ? 4 : 8)
        .frame(maxWidth: .infinity)
    }

    private func volumeSlider(compact: Bool) -> some View {
        let limit = remote.maxVolume
        let level = min(Double(limit), max(0, volumeDraft ?? Double(remote.volume)))
        return HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
            DeckSliderTrack(progress: limit > 0 ? level / Double(limit) : 0,
                            tracking: volumeDraft != nil,
                            fill: .primary.opacity(0.68)) { fraction in
                guard remote.connected else { return }
                let next = fraction * Double(limit)
                volumeDraft = next
                let target = min(limit, max(0, Int(next.rounded())))
                if target != remote.volume, ContinuousClock.now - lastVolumeSentAt >= .milliseconds(140) {
                    lastVolumeSentAt = .now
                    remote.setVolume(target)
                }
            } onEnd: { fraction in
                let target = min(limit, max(0, Int((fraction * Double(limit)).rounded())))
                lastVolumeSentAt = .now
                remote.setVolume(target)
                volumeDraft = nil
            }
            Image(systemName: "speaker.wave.3.fill")
        }
        .frame(height: compact ? 36 : 44)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Q2 Volume")
        .accessibilityValue("\(Int(level.rounded())) of \(limit)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: remote.setVolume(remote.volume + 1)
            case .decrement: remote.setVolume(remote.volume - 1)
            @unknown default: break
            }
        }
        .disabled(!remote.connected)
    }

    private func time(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
