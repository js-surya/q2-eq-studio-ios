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

    private var remote: SyncLinkRemote { deck.syncLink }

    private enum Layout {
        case single(maxWidth: CGFloat, maxCover: CGFloat?)
        case sideBySide(leftWidth: CGFloat, gap: CGFloat)
        case stacked(topHeight: CGFloat, gap: CGFloat)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { space in
                layoutContent(for: layout(in: space), size: space.size)
            }
            .background {
                if let cover {
                    GeometryReader { space in
                        Image(uiImage: cover)
                            .resizable()
                            .scaledToFill()
                            .frame(width: space.size.width, height: space.size.height)
                            .clipped()
                            .blur(radius: 48)
                            .overlay(.background.opacity(0.8))
                    }
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
                } else {
                    LinearGradient(colors: [deckAccent.opacity(0.22), Color.groupedBackgroundBase],
                                   startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea()
                        .accessibilityHidden(true)
                }
            }
            .navigationTitle("SyncLink")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close Player", systemImage: "chevron.down") { dismiss() }
                        .labelStyle(.iconOnly)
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
        guard Orientations.usesAdaptiveDeckLayout else {
            return .single(maxWidth: 420, maxCover: nil)
        }
        if let fold = Orientations.activeInteriorFold(space) {
            if fold.height > fold.width {
                return .sideBySide(leftWidth: fold.minX, gap: fold.width)
            }
            return .stacked(topHeight: fold.minY, gap: fold.height)
        }
        let window = Orientations.windowSize() ?? space.size
        if space.size.width >= 700, window.width > window.height * 1.15 {
            return .sideBySide(leftWidth: (space.size.width * 0.48).rounded(), gap: 24)
        }
        if space.size.width >= 600 {
            return .single(maxWidth: 480, maxCover: max(220, min(440, space.size.height * 0.48)))
        }
        return .single(maxWidth: 420, maxCover: nil)
    }

    @ViewBuilder private func layoutContent(for layout: Layout, size: CGSize) -> some View {
        switch layout {
        case let .single(maxWidth, maxCover):
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    coverView(maxSize: maxCover)
                    detailsAndControls
                }
                .frame(maxWidth: maxWidth)
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: size.height)
            }
            .scrollBounceBehavior(.basedOnSize)

        case let .sideBySide(leftWidth, gap):
            let rightWidth = max(0, size.width - leftWidth - gap)
            HStack(spacing: 0) {
                coverView(maxSize: max(160, min(440, leftWidth - 48, size.height - 48)))
                    .frame(width: leftWidth, height: size.height)
                Color.clear.frame(width: gap).accessibilityHidden(true)
                ScrollView {
                    detailsAndControls
                        .frame(maxWidth: 420)
                        .padding(24)
                        .frame(maxWidth: .infinity, minHeight: size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: rightWidth)
            }

        case let .stacked(topHeight, gap):
            let bottomHeight = max(0, size.height - topHeight - gap)
            VStack(spacing: 0) {
                coverView(maxSize: max(140, min(360, size.width - 56, topHeight - 24)))
                    .frame(maxWidth: .infinity)
                    .frame(height: topHeight)
                Color.clear.frame(height: gap).accessibilityHidden(true)
                ScrollView {
                    detailsAndControls
                        .frame(maxWidth: 440)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 16)
                        .frame(maxWidth: .infinity, minHeight: bottomHeight)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private func coverView(maxSize: CGFloat?) -> some View {
        DeckCover(image: cover, radius: 24)
            .frame(maxWidth: maxSize ?? .infinity, maxHeight: maxSize ?? .infinity)
            .shadow(color: .black.opacity(0.18), radius: 24, y: 12)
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

    private var detailsAndControls: some View {
        let activeLibrary = library ?? cachedLibrary
        let albumTitle = matchedTrack.flatMap { track in
            activeLibrary?.albums.indices.contains(track.al) == true ? activeLibrary?.albums[track.al].title : nil
        }
        return VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 5) {
                Button {
                    if let albumID = albumRouteID {
                        dismiss()
                        onNavigate?(.album(albumID))
                    }
                } label: {
                    Marquee(text: remote.trackTitle ?? "Nothing Playing", font: .title2.bold())
                        .foregroundStyle(.primary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(albumRouteID == nil || onNavigate == nil)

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

                Label(albumTitle.map { "Bluetooth · \($0)" } ?? "Bluetooth · SyncLink",
                      systemImage: "antenna.radiowaves.left.and.right")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if remote.durationSeconds > 0 {
                let elapsed = min(remote.elapsedSeconds, remote.durationSeconds)
                VStack(spacing: 6) {
                    ProgressView(value: Double(elapsed), total: Double(remote.durationSeconds))
                        .tint(deckAccent)
                        .accessibilityLabel("Playback position")
                    HStack {
                        Text(time(elapsed))
                        Spacer()
                        Text(time(remote.durationSeconds))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 24) {
                control("Previous Track", symbol: "backward.fill") {
                    remote.skip(forward: false)
                }
                control(remote.isPlaying ? "Pause" : "Play", symbol: remote.isPlaying ? "pause.fill" : "play.fill",
                        primary: true) {
                    remote.togglePlayback()
                }
                control("Next Track", symbol: "forward.fill") {
                    remote.skip(forward: true)
                }
            }
            .frame(maxWidth: .infinity)
            .disabled(remote.trackTitle == nil)
        }
    }

    private func control(_ title: String, symbol: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: primary ? 28 : 20, weight: .semibold))
                .frame(width: primary ? 72 : 54, height: primary ? 72 : 54)
                .contentShape(.circle)
        }
        .buttonStyle(.glassCircle(tint: primary ? deckAccent.opacity(0.28) : nil))
        .accessibilityLabel(title)
    }

    private func time(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
