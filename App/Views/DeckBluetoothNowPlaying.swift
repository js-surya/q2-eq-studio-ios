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
    @State private var showsQueue = false // the Q2's Up Next (#18)
    @State private var showsLink = false
    /// the card's, saved on Wi-Fi, else LRCLIB's (#20)
    @State private var lyrics: SongLyrics?
    @State private var expandsLyrics = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// as Wi-Fi's and Apple Music's: with the lyrics open and the song playing, the controls step aside
    /// after 4 s untouched; a tap on the lyrics brings them back
    @State private var controlsResting = false
    @State private var lastTouch = Date()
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
        .task(id: lyricsKey) { await loadLyrics() }
        .task(id: "\(expandsLyrics && lyrics != nil)|\(remote.isPlaying)|\(scrub != nil)|\(lastTouch.timeIntervalSince1970)") {
            guard expandsLyrics, lyrics != nil, remote.isPlaying, scrub == nil, !voiceOver else {
                if controlsResting { withAnimation(.easeOut(duration: 0.25)) { controlsResting = false } }
                return
            }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.5)) { controlsResting = true }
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
                if expandsLyrics, let lyrics {
                    // as Wi-Fi's: the cover and song small at the top, the lyrics under them (#20)
                    lyricsHeader
                        .frame(maxWidth: widePortrait ? 720 : 500, alignment: .leading)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                    SyncLinkLyricsList(lyrics: lyrics.lyrics, source: lyrics.source,
                                       positionMs: (scrub.map { Int($0) } ?? remote.elapsedSeconds) * 1000,
                                       seek: { remote.seek(to: $0 / 1000) }, onTouch: wakeControls)
                        .frame(maxWidth: widePortrait ? 720 : 500)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(DeckNowPlaying.lyricsArrival(reduceMotion: reduceMotion))
                } else {
                    GeometryReader { space in
                        // 36 points a side on an iPhone, as Wi-Fi's: room for the controls to breathe
                        let coverSize = widePortrait
                            ? min((space.size.width * 0.76).rounded(), max(0, space.size.width - 44), max(0, space.size.height - 16))
                            : min(440, max(140, space.size.height - 16), max(0, space.size.width - 72))
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            coverView(size: coverSize)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .onChange(of: widePortrait ? coverSize : nil, initial: true) { _, size in coverColumn = size }
                    }
                    // the lyric line under the cover, as Wi-Fi's player has it (#20)
                    if let line = previewLine {
                        previewLyrics(line)
                            .frame(maxWidth: widePortrait ? coverColumn ?? 460 : 460)
                            .padding(.horizontal, 28)
                            .padding(.top, 8)
                    }
                    titles
                        .frame(maxWidth: widePortrait ? coverColumn ?? 460 : 460)
                        .padding(.horizontal, 28)
                        .padding(.top, widePortrait ? 8 : 4)
                }
                if !(expandsLyrics && lyrics != nil && controlsResting) {
                    controls(compact: false, column: widePortrait && !expandsLyrics ? coverColumn : nil)
                        .transition(.opacity)
                    Spacer(minLength: widePortrait ? 16 : 8)
                        .frame(maxHeight: widePortrait ? 24 : 12)
                }
            }

        case let .sideBySide(leftWidth, gap):
            let rightWidth = max(0, size.width - leftWidth - gap)
            HStack(spacing: 0) {
                GeometryReader { space in
                    media(size: min(440, max(0, space.size.width - 44), max(0, space.size.height - 32)))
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
                    media(size: max(0, min(320, space.size.width - 44, space.size.height - 22)))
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

    private var lyricsKey: String {
        "\(remote.trackPath ?? "")|\(remote.durationSeconds > 0)|\(matchedTrack?.id ?? "")"
    }

    private func loadLyrics() async {
        lyrics = nil
        guard let title = remote.trackTitle else { return }
        if let id = matchedTrack?.id, let saved = LyricsStore.card(trackID: id) {
            lyrics = SongLyrics(lyrics: saved, source: .card)
            return
        }
        guard let online = await OnlineLyrics.lyrics(title: title, artist: remote.trackArtist ?? "",
                                                     album: albumTitle, seconds: remote.durationSeconds),
              !Task.isCancelled, !online.lines.isEmpty else { return }
        lyrics = SongLyrics(lyrics: online, source: .lrclib)
    }

    /// the lyrics open: the cover small, which closes them, beside the song
    private var lyricsHeader: some View {
        HStack(spacing: 12) {
            Button { withAnimation(.snappy) { expandsLyrics = false } } label: {
                DeckCover(image: cover, radius: 9)
                    .frame(width: 62, height: 62)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show Player")
            VStack(alignment: .leading, spacing: 2) {
                Marquee(text: remote.trackTitle ?? "", font: .headline)
                    .id(remote.trackTitle)
                if let artist = remote.trackArtist, !artist.isEmpty {
                    Marquee(text: artist, font: .subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let favourite = remote.isFavourite {
                Button(favourite ? "Remove from Q2 Favourites" : "Add to Q2 Favourites",
                       systemImage: favourite ? "heart.fill" : "heart") { remote.toggleFavourite() }
                    .labelStyle(.iconOnly)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(favourite ? deckAccent : Color.primary)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
            }
        }
    }

    private func wakeControls() {
        lastTouch = Date()
        if controlsResting { withAnimation(.easeOut(duration: 0.25)) { controlsResting = false } }
    }

    /// the line playing now, or an untimed song's first
    private var previewLine: String? {
        guard let lyrics = lyrics?.lyrics, !lyrics.lines.isEmpty else { return nil }
        guard lyrics.synced else { return lyrics.lines.first?.text }
        let ms = (scrub.map { Int($0) } ?? remote.elapsedSeconds) * 1000
        return lyrics.lines.last { $0.ms <= ms }?.text
    }

    private func previewLyrics(_ line: String) -> some View {
        Button { withAnimation(.snappy) { expandsLyrics = true } } label: {
            Text(line)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary.opacity(0.9))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens lyrics")
    }

    /// the cover, or the lyrics in its place
    @ViewBuilder private func media(size: CGFloat) -> some View {
        if expandsLyrics, let lyrics {
            SyncLinkLyricsList(lyrics: lyrics.lyrics, source: lyrics.source,
                               positionMs: (scrub.map { Int($0) } ?? remote.elapsedSeconds) * 1000) { ms in
                remote.seek(to: ms / 1000)
            }
            .transition(DeckNowPlaying.lyricsArrival(reduceMotion: reduceMotion))
        } else {
            coverView(size: size)
        }
    }

    private var albumTitle: String? {
        let activeLibrary = library ?? cachedLibrary
        return matchedTrack.flatMap { track in
            activeLibrary?.albums.indices.contains(track.al) == true ? activeLibrary?.albums[track.al].title : nil
        }
    }

    private func bottomIcon(_ title: String, _ icon: String, compact: Bool) -> some View {
        Label(title, systemImage: icon)
            .labelStyle(.iconOnly)
            .font(.title3)
            .frame(maxWidth: .infinity, minHeight: compact ? 36 : 44)
            .contentShape(Rectangle())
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
        let canNavigate = onNavigate != nil && (albumRouteID != nil || artistRouteID != nil)
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Button {
                    if let albumID = albumRouteID {
                        dismiss()
                        onNavigate?(.album(albumID))
                    }
                } label: {
                    Marquee(text: remote.trackTitle ?? "Nothing Playing", font: .system(.title2, weight: .semibold))
                        .id(remote.trackTitle)
                        .contentShape(Rectangle())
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

            // the Q2's Favourites, as Deck's heart (#18)
            if remote.trackTitle != nil, let favourite = remote.isFavourite {
                Button(favourite ? "Remove from Q2 Favourites" : "Add to Q2 Favourites",
                       systemImage: favourite ? "heart.fill" : "heart") { remote.toggleFavourite() }
                    .labelStyle(.iconOnly)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(favourite ? deckAccent : Color.primary)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
            }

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
                DeckTimeRow(elapsed: time(elapsed), remaining: time(max(0, duration - elapsed)),
                            format: matchedTrack?.format)
                HStack(spacing: 8) {
                    if let mode = remote.playMode { shuffleButton(mode: mode) }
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
                    if let mode = remote.playMode { repeatButton(mode: mode) }
                }
                .frame(maxWidth: column.map { $0 * 0.6 } ?? 360)
                .frame(maxWidth: .infinity)
                .disabled(remote.trackTitle == nil)
                .padding(.vertical, compact ? 0 : 10)  // as Wi-Fi's: room above and below the transport
            }
            .padding(.horizontal, 8)
            if remote.hasVolume, remote.maxVolume > 0 {
                volumeSlider(compact: compact)
                    .padding(.horizontal, 12)
                    .padding(.vertical, compact ? 0 : 8)
            }
            // as Wi-Fi's: Lyrics, then the link (Wi-Fi's Remote), then Up Next (#20)
            HStack(spacing: 8) {
                Button { withAnimation(.snappy) { expandsLyrics.toggle() } } label: {
                    bottomIcon(expandsLyrics ? "Show Cover" : "Lyrics",
                               expandsLyrics ? "quote.bubble.fill" : "quote.bubble", compact: compact)
                }
                .foregroundStyle(expandsLyrics ? deckAccent : Color.primary)
                .contentTransition(.identity)  // as Wi-Fi's: no symbol morph during the cover's move (#19)
                .transaction { $0.animation = nil }
                .accessibilityAddTraits(expandsLyrics ? .isSelected : [])
                .disabled(lyrics == nil)
                Button { showsLink = true } label: {
                    bottomIcon("SyncLink", "antenna.radiowaves.left.and.right", compact: compact)
                }
                .foregroundStyle(remote.connected ? deckAccent : Color.primary)
                .accessibilityValue(remote.connected ? "Connected" : "Disconnected")
                Button { showsQueue = true } label: {
                    bottomIcon("Up Next", "list.bullet", compact: compact)
                }
                .foregroundStyle(.primary)
                .disabled(remote.trackTitle == nil)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: 306)
        }
        .sheet(isPresented: $showsLink) {
            NavigationStack {
                SyncLinkSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done", systemImage: "checkmark") { showsLink = false }
                        }
                    }
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showsQueue) {
            SyncLinkQueueView(remote: remote)
                .presentationDetents([.medium, .large])
        }
        .frame(maxWidth: column.map { $0 + 16 } ?? 476)  // the cover's width on an iPad held upright (#15)
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, compact ? 4 : 8)
        .frame(maxWidth: .infinity)
    }

    /// The Q2's Play Mode as two buttons (#18): Shuffle is mode 2; Repeat steps off (3, in order), all
    /// (4) and one (1), and from shuffle it leaves it.
    private func shuffleButton(mode: Int) -> some View {
        Button("Shuffle", systemImage: "shuffle") { remote.setPlayMode(mode == 2 ? 4 : 2) }
            .labelStyle(.iconOnly)
            .font(.title3.weight(.semibold))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .buttonStyle(.plain)
            .foregroundStyle(mode == 2 ? deckAccent : Color.primary)
            .accessibilityValue(mode == 2 ? "On" : "Off")
    }

    private func repeatButton(mode: Int) -> some View {
        let next = mode == 4 ? 1 : mode == 1 ? 3 : 4
        let label = mode == 4 ? "All" : mode == 1 ? "One" : "Off"
        return Button("Repeat", systemImage: mode == 1 ? "repeat.1" : "repeat") { remote.setPlayMode(next) }
            .labelStyle(.iconOnly)
            .font(.title3.weight(.semibold))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .buttonStyle(.plain)
            .foregroundStyle(mode == 4 || mode == 1 ? deckAccent : Color.primary)
            .accessibilityValue(label)
    }

    private func volumeSlider(compact: Bool) -> some View {
        let limit = remote.maxVolume
        let level = min(Double(limit), max(0, volumeDraft ?? Double(remote.volume)))
        return HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
            DeckSliderTrack(progress: limit > 0 ? level / Double(limit) : 0,
                            tracking: volumeDraft != nil,
                            fill: .primary.opacity(0.68), relative: true) { fraction in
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

/// The Q2's queue over SyncLink (#18): what plays now and after it, read 50 at a time from the playing one.
private struct SyncLinkQueueView: View {
    let remote: SyncLinkRemote
    @Environment(\.deckAccent) private var deckAccent
    @State private var items: [SyncLinkRemote.QueueItem]?
    @State private var total = 0

    var body: some View {
        NavigationStack {
            List {
                if let items {
                    ForEach(items) { item in
                        let playing = item.index == remote.queuePosition
                        HStack(spacing: 12) {
                            Text("\(item.index + 1)")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 28, alignment: .trailing)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.body.weight(playing ? .semibold : .regular)).lineLimit(1)
                                if !item.artist.isEmpty {
                                    Text(item.artist).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                            if playing {
                                Image(systemName: "speaker.wave.2.fill").foregroundStyle(deckAccent)
                                    .accessibilityLabel("Now Playing")
                            }
                        }
                    }
                    if items.isEmpty { Text("Nothing in the queue") }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(total > 0 ? "Up Next · \(total)" : "Up Next")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task(id: remote.queuePosition) {
            let from = max(0, (remote.queuePosition ?? 0) - 1)
            if let page = await remote.queue(from: from, count: 50) {
                items = page.items
                total = page.total
            } else if items == nil {
                items = []
            }
        }
    }
}
