// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct DeckCover: View {
    let image: UIImage?
    var radius: CGFloat = 16

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(.quaternary)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "music.note").imageScale(.large).foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .accessibilityHidden(true)
    }
}

struct DeckNowPlaying: View {
    let deck: DeckSession
    var workspace: Binding<StudioWorkspace>?
    let libraryNavigation: DeckLibraryNavigation
    var openPairing: (() -> Void)?
    var openPhoneLibrary: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.deckAccent) private var deckAccent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ScaledMetric(relativeTo: .title2) private var lyricSize: CGFloat = 24
    @Namespace private var artworkTransition
    @State private var expandsLyrics = false
    @State private var panel: Panel = .library
    @State private var portraitPanel: Panel?
    @State private var layout = Layout.phone
    @State private var wideMode = WideMode.split
    @State private var followsLyrics = true
    /// when the lyrics were last scrolled by hand: they follow the song again at the next line after
    /// that, as Apple Music's do, rather than waiting for a Follow button
    @State private var lastLyricsScroll = Date.distantPast
    /// as Apple Music's: with the lyrics open and the song playing, the controls step aside after a
    /// few seconds untouched, and a touch brings them back
    @State private var controlsResting = false
    @State private var lastTouch = Date()
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var showsQueue = false
    @State private var showsRemote = false
    @State private var scrub: Double?
    @State private var seeking = false
    @State private var volumeDraft: Double?
    /// an iPad held upright: the cover's width, which the titles and controls take (#15)
    @State private var coverColumn: CGFloat?
    @State private var settingVolume = false
    @State private var lastShuffleMode = 1
    private let shuffleModes = ["Off", "All Songs", "Songs in Album", "Albums", "Albums and Songs"]
    private let repeatModes = ["One Song", "One Album", "All", "Repeat Song", "Repeat Album", "Repeat All"]

    init(deck: DeckSession, workspace: Binding<StudioWorkspace>? = nil,
         libraryNavigation: DeckLibraryNavigation, openPairing: (() -> Void)? = nil,
         openPhoneLibrary: (() -> Void)? = nil) {
        self.deck = deck
        self.workspace = workspace
        self.libraryNavigation = libraryNavigation
        self.openPairing = openPairing
        self.openPhoneLibrary = openPhoneLibrary
    }

    private enum Panel: String, CaseIterable, Identifiable {
        case library, lyrics, queue

        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .library: "Library"
            case .lyrics: "Lyrics"
            case .queue: "Up Next"
            }
        }
    }

    private enum WideMode {
        case split, player, browse
    }

    private enum Layout: Equatable {
        case phone, compact, portrait, sideBySide(CGFloat, CGFloat, canFocus: Bool), stacked(CGFloat, CGFloat)

        var hasCompanion: Bool {
            switch self {
            case .sideBySide, .stacked: true
            default: false
            }
        }

        var canFocus: Bool {
            if case .sideBySide(_, _, let canFocus) = self { return canFocus }
            return false
        }
    }

    var body: some View {
        NavigationStack {
            GeometryReader { space in
                let current = playerLayout(in: space)
                layoutContent(current, availableWidth: space.size.width)
                    .onChange(of: current, initial: true) { _, next in
                        if layout == .phone, next != .phone, !next.hasCompanion, workspace != nil {
                            portraitPanel = .library
                        } else if next == .phone {
                            portraitPanel = nil
                        }
                        if next.hasCompanion && !layout.hasCompanion {
                            if showsQueue { panel = .queue; showsQueue = false }
                            else if let portraitPanel {
                                panel = portraitPanel
                                self.portraitPanel = nil
                            }
                            else if expandsLyrics { panel = .lyrics }
                        }
                        if layout.hasCompanion, !next.hasCompanion, wideMode != .player, workspace != nil {
                            if panel == .lyrics && wideMode != .browse {
                                expandsLyrics = true
                            } else {
                                portraitPanel = panel
                            }
                        }
                        if !next.canFocus { wideMode = .split }
                        layout = next
                    }
            }
            .background {
                if let focusedPanel, focusedPanel != .lyrics {
                    Color.groupedBackgroundBase.ignoresSafeArea()
                } else {
                artworkBackdrop(lyrics: layout != .phone && (focusedPanel == .lyrics || playerShowsLyrics))
                    .ignoresSafeArea()
                }
            }
            .navigationTitle(layout.hasCompanion ? "" : (portraitPanel?.title ?? (expandsLyrics ? "Lyrics" : "")))
            #if DEBUG
            .task {
                // for screenshots: EQS_PLAYER opens the player over the panel an iPad starts on
                guard ProcessInfo.processInfo.environment["EQS_PLAYER"] != nil else { return }
                try? await Task.sleep(for: .seconds(1))
                portraitPanel = nil
            }
            #endif
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if let workspace {
                    WorkspaceToolbar(workspace: workspace)
                }
                if !layout.hasCompanion, portraitPanel != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { portraitPanel = nil }
                    }
                }
                if layout.canFocus && wideMode != .browse {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(wideMode == .split ? "Hide Browse Pane" : "Show Split View",
                               systemImage: "sidebar.right") {
                            wideMode = wideMode == .split ? .player : .split
                        }
                        .labelStyle(.iconOnly)
                    }
                }
                if workspace != nil {
                    if !layout.hasCompanion && portraitPanel == nil {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Library", systemImage: "music.note.house") {
                                if layout == .phone { openPhoneLibrary?() }
                                else { portraitPanel = .library }
                            }
                            .labelStyle(.iconOnly)
                            .tint(deckAccent)
                        }
                    }
                    if focusedPanel == .library, let openPairing {
                        ToolbarItem(placement: .topBarTrailing) {
                            DeckConnectionMenu(deck: deck, connect: openPairing)
                        }
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close Player", systemImage: "chevron.down") { dismiss() }
                            .labelStyle(.iconOnly)
                    }
                }
            }
            .settingsButton()
            .sheet(isPresented: $showsQueue) {
                NavigationStack {
                    DeckQueueView(deck: deck, library: libraryNavigation.catalog, presented: true) { route in
                        showsQueue = false
                        navigateToLibrary(route)
                    }
                }
            }
            .sheet(isPresented: $showsRemote) {
                if let client = deck.client { DeckRemoteView(client: client, output: outputName) }
            }
            .task(id: deck.savedLink) {
                guard let savedLink = deck.savedLink,
                      libraryNavigation.catalogKey != savedLink.key || libraryNavigation.catalog == nil,
                      let cached = await DeckLibraryCache.load(for: savedLink),
                      !Task.isCancelled, deck.savedLink == savedLink else { return }
                libraryNavigation.catalogKey = savedLink.key
                libraryNavigation.catalog = cached
                libraryNavigation.recentSongIDs = DeckLibraryCache.recentlyAdded(for: savedLink)
            }
            .onChange(of: deck.mediaID) { scrub = nil; seeking = false; followsLyrics = true }
            .task(id: RestKey(lyrics: playerShowsLyrics, playing: deck.playback?.status == "playing",
                              scrubbing: scrub != nil, touch: lastTouch)) {
                guard playerShowsLyrics, deck.playback?.status == "playing", scrub == nil, !voiceOver else {
                    if controlsResting { wakeControls() }
                    return
                }
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.5)) { controlsResting = true }
            }
            .onChange(of: deck.online) {
                if !deck.online {
                    scrub = nil
                    volumeDraft = nil
                }
            }
            .alert("Deck", isPresented: Binding(get: { deck.commandIssue != nil }, set: { if !$0 { deck.commandIssue = nil } })) {
                Button("OK") { deck.commandIssue = nil }
            } message: { Text(deck.commandIssue ?? "") }
        }
    }

    private var focusedPanel: Panel? {
        if !layout.hasCompanion { return portraitPanel }
        if layout.canFocus, wideMode == .browse { return panel }
        return nil
    }

    private var playerShowsLyrics: Bool {
        expandsLyrics && (!layout.hasCompanion || (layout.canFocus && wideMode == .player))
    }

    private func playerLayout(in space: GeometryProxy) -> Layout {
        guard Orientations.usesAdaptiveDeckLayout else { return .phone }
        // Use the window's aspect ratio so the Library keyboard doesn't switch layouts.
        let window = Orientations.windowSize() ?? space.size
        if let fold = Orientations.interiorFold(space), fold.height > fold.width {
            return .sideBySide(fold.minX, fold.width, canFocus: false)
        }
        if let fold = Orientations.activeInteriorFold(space) {
            return .stacked(fold.minY, fold.height)
        }
        if space.size.width >= 760, window.width > window.height * 1.15 {
            return .sideBySide((space.size.width * 0.58).rounded(), 16, canFocus: true)
        }
        return space.size.width >= 600 ? .portrait : .compact
    }

    @ViewBuilder private func layoutContent(_ layout: Layout, availableWidth: CGFloat) -> some View {
        switch layout {
        case .phone:
            player(phoneLayout: true)
        case let .sideBySide(width, gap, canFocus):
            let mode = canFocus ? wideMode : .split
            ZStack(alignment: .leading) {
                if mode != .browse {
                    player(companion: mode == .split)
                        .frame(width: mode == .split ? max(0, availableWidth - width - gap) : availableWidth)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                companionPanel(canFocus: canFocus, focused: mode == .browse)
                    .frame(width: mode == .browse ? availableWidth : width)
                    .safeAreaBar(edge: .bottom, spacing: 0) {
                        if mode == .browse {
                            floatingMiniPlayer { wideMode = .split }
                        }
                    }
                    .opacity(mode == .player ? 0 : 1)
                    .allowsHitTesting(mode != .player)
                    .accessibilityHidden(mode == .player)
            }
        case let .stacked(height, gap):
            tabletopPlayer(mediaHeight: height, gap: gap)
        case .portrait, .compact:
            if let portraitPanel {
                panelContent(portraitPanel)
                    .safeAreaBar(edge: .bottom, spacing: 0) {
                        if portraitPanel == .library || portraitPanel == .lyrics {
                            floatingMiniPlayer { self.portraitPanel = nil; expandsLyrics = false }
                        }
                    }
            } else {
                player(widePortrait: layout == .portrait)
            }
        }
    }

    private func tabletopPlayer(mediaHeight: CGFloat, gap: CGFloat) -> some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let position = scrub.map(Int.init) ?? deck.position()
            VStack(spacing: 0) {
                Group {
                    if panel == .lyrics {
                        lyricScroller(position: position, maxWidth: 720)
                    } else if deck.track != nil {
                        GeometryReader { space in
                            playerCover(size: max(0, min(320, space.size.width - 44, space.size.height - 22)))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    } else {
                        ContentUnavailableView("Nothing Playing", systemImage: "play.circle")
                    }
                }
                .frame(height: mediaHeight)
                Color.clear.frame(height: gap).accessibilityHidden(true)
                if let track = deck.track {
                    titles(track, compact: true)
                        .frame(maxWidth: 420)
                        .padding(.horizontal, 28)
                        .padding(.top, 6)
                    controls(position: position, companion: true)
                }
                if panel == .lyrics {
                    panelPicker()
                        .frame(maxWidth: 480)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                    Spacer(minLength: 0)
                } else {
                    companionPanel()
                }
            }
        }
    }

    @ViewBuilder private func floatingMiniPlayer(open: @escaping () -> Void) -> some View {
        if let track = deck.track {
            DeckMiniPlayer(deck: deck, track: track, open: open)
                .glassEffect(.regular.tint(Color(uiColor: .systemBackground).opacity(0.35)), in: .capsule)
                .frame(maxWidth: 420)
                .padding(.horizontal, 21)
                .padding(.top, 6)
                .padding(.bottom, 8)
        } else if !deck.online, let openPairing {
            Button("Connect Q2", systemImage: "link", action: openPairing)
                .buttonStyle(.glass)
                .padding(.bottom, 8)
        }
    }

    private func companionPanel(canFocus: Bool = false, focused: Bool = false) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                panelPicker()
                .frame(maxWidth: 480)
                if canFocus {
                    Button(focused ? "Restore Split View" : "Expand Browse Pane",
                           systemImage: focused ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                        wideMode = focused ? .split : .browse
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 14)
            .padding(.top, 8)
            panelContent(panel)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if panel != .lyrics {
                Color.groupedBackgroundBase
            } else if !focused {
                artworkBackdrop(lyrics: true)
            }
        }
        .clipShape(.rect(cornerRadius: 20))
    }

    private func panelPicker() -> some View {
        Picker("Deck Panel", selection: $panel) {
            ForEach(Panel.allCases) { choice in
                Text(choice.title).tag(choice)
            }
        }
        .pickerStyle(.segmented)
    }

    @ViewBuilder private func panelContent(_ panel: Panel) -> some View {
        switch panel {
        case .library:
            DeckLibraryView(deck: deck, navigation: libraryNavigation, embedded: true, connect: openPairing)
        case .queue:
            DeckQueueView(deck: deck, library: libraryNavigation.catalog) { route in
                navigateToLibrary(route)
            }
        case .lyrics:
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                lyricScroller(position: scrub.map(Int.init) ?? deck.position(), maxWidth: 720)
            }
        }
    }

    private func player(companion: Bool = false, widePortrait: Bool = false, phoneLayout: Bool = false) -> some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let position = scrub.map(Int.init) ?? deck.position()
            let fullLyrics = expandsLyrics && !companion
            if let track = deck.track {
                VStack(spacing: 0) {
                    if fullLyrics {
                        HStack(spacing: 12) {
                            Button(action: toggleLyrics) {
                                DeckCover(image: deck.cover, radius: 9)
                                    .matchedGeometryEffect(id: "artwork", in: artworkTransition)
                                    .frame(width: 62, height: 62)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Show Player")
                            titles(track, compact: true)
                        }
                        .frame(maxWidth: widePortrait ? 720 : 500, alignment: .leading)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                        lyricScroller(position: position, maxWidth: widePortrait ? 720 : 500, phoneLayout: phoneLayout)
                            .transition(Self.experiment.contains("notransition") ? .identity : Self.lyricsArrival(reduceMotion: reduceMotion))
                    } else if phoneLayout {
                        phoneArtwork(position: position)
                        titles(track)
                            .frame(maxWidth: 460)
                            .padding(.horizontal, 28)
                            .padding(.top, 4)
                    } else {
                        GeometryReader { space in
                            VStack(spacing: 0) {
                                Spacer(minLength: 0)
                                // an iPad held upright: three quarters of the width, as Apple Music's (#15)
                                playerCover(size: min(widePortrait ? (space.size.width * 0.76).rounded() : 400,
                                                      max(0, space.size.width - 44),
                                                      max(0, space.size.height - 16)))
                                // centred in its space on an iPad held upright too, as the SyncLink
                                // player's is: a capped space below it left the rest above (#16)
                                Spacer(minLength: widePortrait ? 10 : 0)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .onGeometryChange(for: CGFloat?.self) { geometry in
                                widePortrait ? min((geometry.size.width * 0.76).rounded(), max(0, geometry.size.width - 44),
                                                   max(0, geometry.size.height - 16)) : nil
                            } action: { coverColumn = $0 }
                        }
                        trackDetails(track, position: position, companion: companion)
                            .frame(maxWidth: widePortrait ? coverColumn ?? 460 : 460)
                            .padding(.horizontal, 28)
                            .padding(.top, 8)
                    }
                    if !(fullLyrics && controlsResting) {
                        controls(position: position, companion: companion,
                                 column: widePortrait && !fullLyrics && !phoneLayout ? coverColumn : nil)
                            .transition(.opacity)
                    }
                }
            } else {
                ContentUnavailableView("Nothing Playing", systemImage: "play.circle",
                                       description: Text(deck.playbackIssue ?? "Choose a song from your Q2 library."))
                    .safeAreaBar(edge: .bottom) {
                        Button("Live Q2 Remote", systemImage: "display") { showsRemote = true }
                            .buttonStyle(.glass)
                            .disabled(deck.link == nil)
                            .padding(.bottom, 8)
                    }
            }
        }
    }

    private func phoneArtwork(position: Int) -> some View {
        GeometryReader { space in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    // 36 points a side, a little inside the controls' width, and as tall as the space
                    // leaves beside the lyric line under it (#15): room for the controls below to breathe
                    let reserve: CGFloat = previewLine(position: position) == nil ? 40 : 96
                    playerCover(size: min(440, max(140, space.size.height - reserve), max(0, space.size.width - 72)))
                        .frame(maxWidth: .infinity)
                        .padding(.top, min(22, space.size.height * 0.04))
                    Spacer(minLength: 14)
                    if let line = previewLine(position: position) {
                        previewLyrics(line, open: toggleLyrics)
                        Spacer(minLength: 18)
                    }
                }
                .frame(maxWidth: 500)
                .padding(.horizontal, 24)
                .padding(.top, 14)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, minHeight: space.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func playerCover(size: CGFloat) -> some View {
        DeckCover(image: deck.cover)
            .matchedGeometryEffect(id: "artwork", in: artworkTransition)
            .frame(width: size, height: size)
            .shadow(color: Color.black.opacity(0.24), radius: 22, y: 12)
    }

    private func trackDetails(_ track: DeckTrack, position: Int, companion: Bool) -> some View {
        // the lyric line right under the cover, then the song: as the iPhone's player has it
        VStack(alignment: .leading, spacing: 14) {
            if let line = previewLine(position: position) {
                previewLyrics(line) {
                    if companion { panel = .lyrics }
                    else { toggleLyrics() }
                }
            }
            titles(track)
        }
    }

    private func lyricScroller(position: Int, maxWidth: CGFloat, phoneLayout: Bool = false) -> some View {
        GeometryReader { space in
            let synced = deck.lyrics?.synced == true
            let current = activeLine(position: position)
            let spacious = space.size.width >= 600
            ScrollViewReader { reader in
                ScrollView {
                    expandedLyrics(current: current, spacious: spacious, phoneLayout: phoneLayout)
                        .frame(maxWidth: maxWidth, alignment: .leading)
                        .padding(.horizontal, spacious ? 36 : 24)
                        // Leave room for the first and last timed lines to reach the reading position.
                        .padding(.top, synced && !phoneLayout ? space.size.height * 0.32 : 20)
                        .padding(.bottom, synced && !phoneLayout ? space.size.height * 0.60 : 20)
                        .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .mask {
                    if reduceTransparency || Self.experiment.contains("nomask") {
                        Rectangle()
                    } else {
                        VStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                                .frame(height: 17)
                            Rectangle()
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                                .frame(height: 28)
                        }
                    }
                }
                // scrolling reads ahead: every line in focus, the controls left as they are
                .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in
                    if synced { followsLyrics = false }
                    lastLyricsScroll = Date()
                })
                .simultaneousGesture(TapGesture().onEnded { wakeControls() })
                .onChange(of: current) { _, line in
                    if !followsLyrics, Date().timeIntervalSince(lastLyricsScroll) > 3 {
                        withAnimation(.easeOut(duration: 0.3)) { followsLyrics = true }
                    }
                    if followsLyrics { scrollToLyric(line, using: reader) }
                }
                .task(id: deck.mediaID) {
                    followsLyrics = true
                    await Task.yield()
                    if !Task.isCancelled, followsLyrics {
                        scrollToLyric(current, using: reader)
                    }
                }
            }
        }
    }

    private func artworkBackdrop(lyrics: Bool) -> some View {
        DeckArtworkBackdrop(image: deck.cover, dimmed: lyrics && !reduceTransparency,
                            hiddenImage: lyrics && reduceTransparency)
    }

    private func scrollToLyric(_ line: Int?, using reader: ScrollViewProxy) {
        guard let line else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
            reader.scrollTo(line, anchor: UnitPoint(x: 0.5, y: 0.38))
        }
    }

    private func navigateToLibrary(_ route: DeckLibraryRoute) {
        libraryNavigation.path = [route]
        if layout.hasCompanion {
            panel = .library
            if layout.canFocus && wideMode == .player { wideMode = .split }
        } else if layout == .phone {
            if let openPhoneLibrary {
                openPhoneLibrary()
            } else {
                dismiss()
            }
        } else {
            portraitPanel = .library
        }
    }

    private func trackRouteIDs(for track: DeckTrack) -> (albumID: String?, artistID: String?) {
        guard let catalog = libraryNavigation.catalog else {
            return (track.albumId, track.artistId)
        }
        let albumIndex = track.albumId.flatMap { id in catalog.albums.firstIndex(where: { $0.id == id }) }
            ?? track.id.flatMap { id in catalog.tracks.first(where: { $0.id == id })?.al }
        let albumID = track.albumId ?? albumIndex.flatMap { catalog.albums.indices.contains($0) ? catalog.albums[$0].id : nil }
        let directArtist = track.artistId.flatMap { catalog.artist(matching: $0) }
        let artistID = directArtist?.id
            ?? albumIndex.flatMap { catalog.artistID(forAlbumIndex: $0) }
            ?? catalog.artist(matching: track.artist)?.id
        return (albumID, artistID)
    }

    /// The player redraws four times a second for the slider; the titles, their menu and the library
    /// lookup behind it are only built again when what they show changes. Rebuilt each tick, an open
    /// menu was laid out again four times a second, and stuttered.
    private func titles(_ track: DeckTrack, compact: Bool = false) -> some View {
        let key = [track.id ?? "", track.title, track.artist, track.album, track.albumId ?? "", track.artistId ?? "",
                   "\(compact)", "\(String(describing: deck.heart))", "\(deck.online)",
                   "\(libraryNavigation.catalog?.tracks.count ?? -1)"]
        return BuiltOnChange(key: key) { titlesContent(track, compact: compact) }.equatable()
    }

    private func titlesContent(_ track: DeckTrack, compact: Bool) -> some View {
        let routes = trackRouteIDs(for: track)
        return HStack(alignment: compact ? .center : .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Button {
                    if let albumID = routes.albumID { navigateToLibrary(.album(albumID)) }
                } label: {
                    // one line that scrolls when it's too long, as Apple Music's: two lines pushed the controls down
                    Marquee(text: track.title, font: .system(compact ? .headline : .title2, weight: .semibold))
                        .id(track.title)  // each song's starts from its beginning
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(routes.albumID == nil)
                .accessibilityAddTraits(.isHeader)

                if !track.artist.isEmpty {
                    Button {
                        if let artistID = routes.artistID { navigateToLibrary(.artist(artistID)) }
                        else if let albumID = routes.albumID { navigateToLibrary(.album(albumID)) }
                    } label: {
                        Marquee(text: track.artist, font: .subheadline)
                            .foregroundStyle(.secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(routes.artistID == nil && routes.albumID == nil)
                }

            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contextMenu {
                trackActionsMenu(track, routes: routes)
            }

            if let heart = deck.heart {
                Button {
                    Task { await deck.send(DeckCommand(op: "heart", on: !heart)) }
                } label: {
                    Label(heart ? "Remove from Q2 Favourites" : "Add to Q2 Favourites",
                          systemImage: heart ? "heart.fill" : "heart")
                        .labelStyle(.iconOnly)
                        .font(.title3.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(heart ? deckAccent : Color.primary)
                .accessibilityAddTraits(heart ? .isSelected : [])
                .disabled(!deck.online)
            }

            if !compact, routes.albumID != nil || routes.artistID != nil || (deck.online && track.id != nil) {
                Menu {
                    trackActionsMenu(track, routes: routes)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .background(.fill.tertiary, in: .circle)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More for \(track.title)")
            }
        }
    }

    @ViewBuilder private func trackActionsMenu(_ track: DeckTrack, routes: (albumID: String?, artistID: String?)) -> some View {
        if let albumID = routes.albumID {
            Button {
                navigateToLibrary(.album(albumID))
            } label: {
                Label("Go to Album", systemImage: "square.stack")
                if !track.album.isEmpty { Text(track.album) }
            }
        }
        if let artistID = routes.artistID {
            Button {
                navigateToLibrary(.artist(artistID))
            } label: {
                Label("Go to Artist", systemImage: "person")
                if !track.artist.isEmpty { Text(track.artist) }
            }
        }
        if deck.online, let id = track.id {
            if routes.albumID != nil || routes.artistID != nil { Divider() }
            Button("Add to Queue", systemImage: "text.badge.plus") {
                Task { await deck.send(DeckCommand(op: "insert", tracks: [id], destination: "end")) }
            }
        }
        if let heart = deck.heart {
            Button(heart ? "Remove from Q2 Favourites" : "Add to Q2 Favourites",
                   systemImage: heart ? "heart.slash" : "heart") {
                Task { await deck.send(DeckCommand(op: "heart", on: !heart)) }
            }
            .disabled(!deck.online)
        }
    }

    private func modePicker(_ title: String, operation: String, selection: Int, choices: [String]) -> some View {
        Picker(title, selection: Binding(get: { selection }, set: { mode in
            if operation == "shuffle", mode != 0 { lastShuffleMode = mode }
            Task { await deck.send(DeckCommand(op: operation, mode: mode)) }
        })) {
            ForEach(choices.indices, id: \.self) { Text(choices[$0]).tag($0) }
        }
    }

    private func previewLine(position: Int) -> String? {
        guard let lyrics = deck.lyrics else { return nil }
        if let index = activeLine(position: position) { return lyrics.lines[index].text }
        return lyrics.synced ? nil : lyrics.lines.first?.text
    }

    private func previewLyrics(_ line: String, open: @escaping () -> Void) -> some View {
        Button(action: open) {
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

    private func lyricText(_ text: String, distance: Int?, spacious: Bool, phoneLayout: Bool) -> some View {
        let depth = reduceTransparency ? 0 : min(distance ?? 0, phoneLayout ? 4 : 3)
        // as Apple Music's: every line one size and weight, the one playing marked only by being bright
        // and in focus. A line that grew and turned bold made SwiftUI redraw its text on the CPU each
        // frame, which stuttered (#19). So did a blur that animated: each line change sent every
        // blurred line through the CPU for its 0.22 s. The blur changes at once; only the brightness,
        // the line's own opacity, the GPU's, animates.
        let opacity = phoneLayout ? [1.0, 0.55, 0.45, 0.38, 0.32] : [1.0, 0.6, 0.5, 0.42]
        let blur: [CGFloat] = followsLyrics ? [0, 2.5, 4, 5, 6] : [0, 0, 0, 0, 0]
        let size = lyricSize * (spacious ? 1.15 : 1)
        return Text(text)
            .font(phoneLayout ? .system(.title, weight: .bold) : .system(size: size, weight: .bold))
            .lineSpacing(phoneLayout ? 0 : 4)
            .blur(radius: Self.experiment.contains("noblur") ? 0 : blur[depth])
            .transaction { $0.animation = nil }
            .opacity(opacity[depth])
            .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: depth)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// as Apple Music's: the cover moves first, the lyrics fade in once it's nearly there, so the two
    /// never draw at once (#19)
    static func lyricsArrival(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.3).delay(0.15)),
            removal: .opacity.animation(.easeOut(duration: 0.12)))
    }

    private func wakeControls() {
        lastTouch = Date()
        if controlsResting { withAnimation(.easeOut(duration: 0.25)) { controlsResting = false } }
    }

    private struct RestKey: Equatable {
        let lyrics: Bool, playing: Bool, scrubbing: Bool, touch: Date
    }

    /// profiling switches for #19, set with EQS_EXP at launch; empty in release builds
    #if DEBUG
    static let experiment = ProcessInfo.processInfo.environment["EQS_EXP"] ?? ""
    #else
    static let experiment = ""
    #endif

    private func toggleLyrics() {
        withAnimation(reduceMotion ? nil : .snappy) { expandsLyrics.toggle() }
    }

    @ViewBuilder private func expandedLyrics(current: Int?, spacious: Bool, phoneLayout: Bool) -> some View {
        if let lyrics = deck.lyrics, !lyrics.lines.isEmpty {
            LazyVStack(alignment: .leading, spacing: phoneLayout ? 18 : (spacious ? 29 : 23)) {
                ForEach(lyrics.lines.indices, id: \.self) { index in
                    let line = lyrics.lines[index]
                    let title = lyricText(line.text, distance: current.map { abs($0 - index) },
                                          spacious: spacious, phoneLayout: phoneLayout)
                    if lyrics.synced {
                        Button { seek(line.ms) } label: { title }
                            .buttonStyle(.plain).disabled(!deck.online)
                            .accessibilityHint("Seeks to this line")
                            .accessibilityAddTraits(current == index ? .isSelected : [])
                            .id(index)
                    } else { title }
                }
                if deck.lyricsSource == .lrclib { LRCLIBCredit() }
            }
        } else {
            lyricsPlaceholder
        }
    }

    private var lyricsPlaceholder: some View {
        Text(deck.lyricsError ?? (deck.lyrics == nil && deck.track?.id != nil ? "Loading lyrics…" : "No lyrics for this song"))
            .font(.subheadline).foregroundStyle(.secondary)
    }

    private func activeLine(position: Int) -> Int? {
        guard let lyrics = deck.lyrics, lyrics.synced else { return nil }
        return lyrics.lines.lastIndex { $0.ms <= position }
    }

    /// column: the cover's width on an iPad held upright, which the slider, times, transport and
    /// volume line up with, as Apple Music's do; nil: the narrow column of the other layouts.
    private func controls(position: Int, companion: Bool, column: CGFloat? = nil) -> some View {
        let duration = max(0, deck.playback?.lenMs ?? 0)
        let playing = deck.playback?.status == "playing"
        return VStack(spacing: 4) {
            VStack(spacing: companion ? 2 : 4) {
                if let issue = deck.playbackIssue {
                    Text(issue).font(.footnote).foregroundStyle(.secondary)
                }
                positionSlider(position: position, duration: duration)
                DeckTimeRow(elapsed: time(position), remaining: time(max(0, duration - position)),
                            format: deck.track?.format)
                transportButtons(playing: playing, compact: companion, wide: column != nil)
                    // spaced as Apple Music's: the transport has room above and below it
                    .padding(.vertical, companion ? 0 : 10)
            }
            .padding(.horizontal, 8)

            if let volume = deck.volume, volume.max > 0 {
                volumeSlider(volume, compact: companion)
                    .padding(.horizontal, 12)
                    .padding(.vertical, companion ? 0 : 8)
            }

            HStack(spacing: 8) {
                if !companion { lyricsButton }
                remoteButton(compact: companion)
                if !companion { queueButton }
            }
            .frame(maxWidth: 306)
        }
        .frame(maxWidth: column.map { $0 + 16 } ?? 476)  // the slider's own 8 a side: its track meets the cover's edges
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, companion ? 4 : 8)
        .frame(maxWidth: .infinity)
    }

    private func positionSlider(position: Int, duration: Int) -> some View {
        let canSeek = deck.online && duration > 0 && !seeking
        let progress = duration > 0 ? Double(position) / Double(duration) : 0
        return DeckSliderTrack(progress: progress, tracking: scrub != nil,
                               fill: .primary.opacity(0.86)) { fraction in
            if canSeek { scrub = fraction * Double(duration) }
        } onEnd: { fraction in
            if canSeek { seek(Int(fraction * Double(duration))) }
        }
        .frame(height: 32)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playback Position")
        .accessibilityValue("\(time(position)) of \(time(duration))")
        .accessibilityAdjustableAction { direction in
            guard canSeek else { return }
            switch direction {
            case .increment: seek(position + 10_000)
            case .decrement: seek(position - 10_000)
            @unknown default: break
            }
        }
        .disabled(!canSeek)
    }

    private func volumeSlider(_ volume: DeckVolume, compact: Bool = false) -> some View {
        let limit = min(volume.max, 100)
        let level = min(Double(limit), max(0, volumeDraft ?? Double(volume.level)))
        return HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
            DeckSliderTrack(progress: level / Double(limit), tracking: volumeDraft != nil,
                            fill: .primary.opacity(0.68), relative: true) { fraction in
                if deck.online, !settingVolume { volumeDraft = fraction * Double(limit) }
            } onEnd: { fraction in
                setVolume(fraction * Double(limit))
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
            case .increment: setVolume(level + 1)
            case .decrement: setVolume(level - 1)
            @unknown default: break
            }
        }
        .disabled(!deck.online || settingVolume)
    }

    private func setVolume(_ value: Double) {
        guard deck.online, !settingVolume, let volume = deck.volume, volume.max > 0 else {
            volumeDraft = nil
            return
        }
        let level = min(min(volume.max, 100), max(0, Int(value.rounded())))
        guard level != volume.level else {
            volumeDraft = nil
            return
        }
        volumeDraft = Double(level)
        settingVolume = true
        Task {
            await deck.send(DeckCommand(op: "volume", level: level))
            volumeDraft = nil
            settingVolume = false
        }
    }

    private func remoteButton(compact: Bool = false) -> some View {
        Button {
            showsRemote = true
        } label: {
            Label("Live Q2 Remote", systemImage: "display")
                .labelStyle(.iconOnly)
                .font(.title3)
                .foregroundStyle(deck.online ? deckAccent : Color.primary)
                .frame(maxWidth: .infinity, minHeight: compact ? 36 : 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(deck.online ? "Connected" : "Disconnected")
        .disabled(deck.link == nil)
    }

    private var outputName: String {
        guard deck.online, let output = deck.output, !output.isEmpty else { return "Unavailable" }
        switch output.lowercased() {
        case "jack", "headphones": return "Headphone jack"
        case "bt", "bluetooth": return "Bluetooth"
        case "usb", "dac": return "USB"
        case "none": return "No output"
        default: return output
        }
    }

    private var lyricsButton: some View {
        Button(action: toggleLyrics) {
            Label(expandsLyrics ? "Show Cover" : "Lyrics",
                  systemImage: expandsLyrics ? "quote.bubble.fill" : "quote.bubble")
                .labelStyle(.iconOnly)
                .font(.title3)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(expandsLyrics ? deckAccent : Color.primary)
        // swapped at once, not morphed with the cover: a symbol and colour animating here made SwiftUI
        // draw the player's text on the CPU every frame, and the cover's move stuttered (#19)
        .contentTransition(.identity)
        .transaction { $0.animation = nil }
        .accessibilityAddTraits(expandsLyrics ? .isSelected : [])
    }

    private var queueButton: some View {
        Button {
            if layout == .portrait { portraitPanel = .queue }
            else { showsQueue = true }
        } label: {
            Label("Up Next", systemImage: "list.bullet")
                .labelStyle(.iconOnly)
                .font(.title3)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(deck.link == nil)
    }

    /// wide: spread across the cover's width (an iPad held upright), shuffle and repeat at its edges
    private func transportButtons(playing: Bool, compact: Bool = false, wide: Bool = false) -> some View {
        HStack(spacing: 0) {
            if let mode = deck.modes?.shuffle {
                shuffleButton(mode: mode)
            }
            if wide { Spacer(minLength: 0) }
            HStack(spacing: wide ? 0 : 8) {
                transport("Previous", "backward.fill", "prev", compact: compact)
                if wide { Spacer(minLength: 8) }
                transport(playing ? "Pause" : "Play", playing ? "pause.fill" : "play.fill", "toggle", primary: true, compact: compact)
                if wide { Spacer(minLength: 8) }
                transport("Next", "forward.fill", "next", compact: compact)
            }
            .frame(maxWidth: wide ? 360 : nil)
            if wide { Spacer(minLength: 0) }
            if let mode = deck.modes?.repeatMode {
                repeatButton(mode: mode)
            }
        }
        .frame(maxWidth: wide ? .infinity : 360)
        .frame(maxWidth: .infinity)
        .disabled(!deck.online)
    }

    private func shuffleButton(mode: Int) -> some View {
        Button {
            if mode != 0 { lastShuffleMode = mode }
            let nextMode = mode == 0 ? lastShuffleMode : 0
            Task { await deck.send(DeckCommand(op: "shuffle", mode: nextMode)) }
        } label: {
            Label("Shuffle", systemImage: "shuffle")
                .labelStyle(.iconOnly)
                .font(.title3.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(mode != 0 ? deckAccent : Color.primary)
        .accessibilityValue(mode != 0 ? "On" : "Off")
        .accessibilityAddTraits(mode != 0 ? .isSelected : [])
        .contextMenu {
            modePicker("Shuffle", operation: "shuffle", selection: mode, choices: shuffleModes)
        }
    }

    private func repeatButton(mode: Int) -> some View {
        Button {
            let nextMode = mode == 2 ? 5 : mode == 5 ? 3 : 2
            Task { await deck.send(DeckCommand(op: "repeat", mode: nextMode)) }
        } label: {
            Label("Repeat", systemImage: mode == 3 ? "repeat.1" : "repeat")
                .labelStyle(.iconOnly)
                .font(.title3.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(mode >= 3 ? deckAccent : Color.primary)
        .accessibilityValue(repeatModes.indices.contains(mode) ? repeatModes[mode] : "Unavailable")
        .accessibilityAddTraits(mode >= 3 ? .isSelected : [])
        .contextMenu {
            modePicker("Repeat", operation: "repeat", selection: mode, choices: repeatModes)
        }
    }

    private func transport(_ title: String, _ icon: String, _ op: String, primary: Bool = false, compact: Bool = false) -> some View {
        DeckTransportButton(title: title, icon: icon, primary: primary, compact: compact) {
            Task { await deck.send(DeckCommand(op: op)) }
        }
    }

    private func time(_ milliseconds: Int) -> String {
        let seconds = max(0, milliseconds / 1000)
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }

    private func seek(_ milliseconds: Int) {
        guard deck.online, !seeking, let duration = deck.playback?.lenMs, duration > 0 else { return }
        let target = min(duration, max(0, milliseconds))
        let media = deck.mediaID
        scrub = Double(target)
        seeking = true
        Task {
            await deck.send(DeckCommand(op: "seek", ms: target))
            if deck.mediaID == media {
                scrub = nil
                seeking = false
            }
        }
    }
}

struct DeckArtworkBackdrop: View {
    let image: UIImage?
    var dimmed = false
    var hiddenImage = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let surface = Color(uiColor: .systemBackground)
        GeometryReader { space in
            ZStack {
                surface
                if let image, !hiddenImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: space.size.width, height: space.size.height)
                        .clipped()
                        .scaleEffect(1.16)
                        .blur(radius: dimmed ? 76 : 56)
                        .saturation(1.05)
                        .opacity(colorScheme == .dark ? (dimmed ? 0.47 : 0.62) : (dimmed ? 0.34 : 0.44))
                }
                LinearGradient(stops: [
                    .init(color: surface.opacity(0.32), location: 0),
                    .init(color: surface.opacity(0.13), location: 0.25),
                    .init(color: surface.opacity(0.52), location: 0.68),
                    .init(color: surface.opacity(0.76), location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
            .frame(width: space.size.width, height: space.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
    }
}

struct DeckTransportButton: View {
    let title: String
    let icon: String
    var primary = false
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(title, systemImage: icon, action: action)
            .labelStyle(.iconOnly)
            .font(.system(size: primary ? 34 : 24, weight: .semibold))
            .frame(maxWidth: .infinity)
            .frame(height: compact ? 48 : 58)
            .contentShape(Rectangle())
            .buttonStyle(.plain)
    }
}

struct DeckSliderTrack: View {
    let progress: Double
    let tracking: Bool
    let fill: Color
    /// A drag moves it from where it is, and a tap does nothing: for the volume, where a touch at the end
    /// of the track, or on the speaker beside it, went straight to the loudest (#23)
    var relative = false
    let onChange: (Double) -> Void
    let onEnd: (Double) -> Void
    @State private var drag: (from: CGPoint, progress: Double)?

    static func dragged(from progress: Double, by distance: CGFloat, width: CGFloat) -> Double {
        width > 0 ? min(1, max(0, progress + distance / width)) : progress
    }

    private func place(_ value: DragGesture.Value, width: CGFloat) -> Double {
        guard relative else { return min(1, max(0, value.location.x / width)) }
        // where it was when this drag began: a cancelled one leaves its own behind
        if drag?.from != value.startLocation { drag = (value.startLocation, progress) }
        return Self.dragged(from: drag?.progress ?? progress, by: value.translation.width, width: width)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let filled = width * min(1, max(0, progress))
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.2))
                Capsule().fill(fill).frame(width: filled)
            }
            .frame(height: 4)
            .overlay(alignment: .leading) {
                if tracking {
                    Circle()
                        .fill(.primary)
                        .frame(width: 10, height: 10)
                        .offset(x: min(max(0, filled - 5), max(0, width - 10)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: relative ? 4 : 0)
                .onChanged { value in
                    if width > 0 { onChange(place(value, width: width)) }
                }
                .onEnded { value in
                    if width > 0 { onEnd(place(value, width: width)) }
                    drag = nil
                })
        }
    }
}

private struct DeckQueueView: View {
    let deck: DeckSession
    var library: DeckLibrary? = nil
    var presented = false
    var onNavigate: ((DeckLibraryRoute) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.deckAccent) private var deckAccent
    @State private var queue: DeckQueue?
    @State private var error: String?
    @State private var changing = false
    @State private var showHistory = false
    @State private var showRest = false
    @State private var pendingOrder: [Int]?
    @State private var search = ""
    // The Q2's live state reports at most 50 upcoming indices, even for long queues.
    private let reorderLimit = 50

    private var queueKey: DeckQueueState? { deck.queueState }

    private var usesCustomOrder: Bool {
        guard let queue, let state = queueKey, state.hash == queue.hash, state.pos == queue.pos else { return false }
        return !(state.upNext ?? []).isEmpty
    }

    private func matchesSearch(_ item: DeckQueue.Item, query: String) -> Bool {
        guard !query.isEmpty else { return true }
        return item.title.localizedStandardContains(query)
            || item.artist.localizedStandardContains(query)
            || (item.album?.localizedStandardContains(query) == true)
    }

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        Group {
            if let queue {
                if queue.items.isEmpty {
                    ContentUnavailableView("Queue Is Empty", systemImage: "list.bullet")
                } else {
                    let dragEnabled = query.isEmpty && canReorder(queue)
                    List {
                        let serverUpcoming = orderedUpcoming(in: queue)
                        let allUpcoming = resolvedPendingOrder(in: queue) ?? serverUpcoming
                        let upcoming = Array(allUpcoming.prefix(reorderLimit))
                        let upcomingIDs = Set(allUpcoming.map(\.i))
                        let history = usesCustomOrder ? [] : queue.items.filter { $0.i < queue.pos }
                        let rest = usesCustomOrder
                            ? queue.items.filter { $0.i != queue.pos && !upcomingIDs.contains($0.i) }
                            : Array(allUpcoming.dropFirst(reorderLimit))
                        let visibleHistory = history.filter { matchesSearch($0, query: query) }
                        let visibleUpcoming = upcoming.filter { matchesSearch($0, query: query) }
                        let visibleRest = rest.filter { matchesSearch($0, query: query) }
                        let current = queue.items.first(where: { $0.i == queue.pos })
                        let visibleCurrent = current.flatMap { matchesSearch($0, query: query) ? $0 : nil }

                        Group {
                            if !visibleHistory.isEmpty {
                                Section {
                                    if showHistory || !query.isEmpty {
                                        ForEach(visibleHistory) { row($0, in: queue).deleteDisabled(true) }
                                    }
                                } header: {
                                    sectionFoldHeader("History", count: visibleHistory.count, open: $showHistory)
                                }
                            }

                            if let visibleCurrent {
                                Section("Now Playing") { row(visibleCurrent, in: queue).deleteDisabled(true) }
                            }
                            if query.isEmpty, let mode = deck.modes?.repeatMode, mode != 2, queue.items.count > 2 {
                                Section {
                                    Button(mode >= 3 ? "Turn Off Repeat to Reorder" : "Play All to Reorder",
                                           systemImage: "repeat") {
                                        changeToPlayAll()
                                    }
                                    .disabled(!deck.online || changing)
                                    .deleteDisabled(true)
                                }
                            }
                            if !visibleUpcoming.isEmpty {
                                Section {
                                    ForEach(visibleUpcoming) { track in
                                        row(track, in: queue)
                                            .deleteDisabled(true)
                                            .moveDisabled(!dragEnabled)
                                    }
                                    .onMove { from, to in
                                        moveUpcoming(upcoming, allUpcoming: allUpcoming, in: queue, from: from, to: to)
                                    }
                                } header: {
                                    Text("Up Next")
                                } footer: {
                                    if changing {
                                        ProgressView()
                                    }
                                }
                            }
                            if !visibleRest.isEmpty {
                                Section {
                                    if showRest || !query.isEmpty {
                                        ForEach(visibleRest) { row($0, in: queue).deleteDisabled(true) }
                                    }
                                } header: {
                                    sectionFoldHeader(usesCustomOrder ? "Also in This Queue" : "Later in Up Next",
                                                      count: visibleRest.count, open: $showRest)
                                }
                            }
                            if !query.isEmpty, visibleHistory.isEmpty, visibleCurrent == nil,
                               visibleUpcoming.isEmpty, visibleRest.isEmpty {
                                ContentUnavailableView.search(text: query)
                            }
                        }
                        .listRowBackground(Color.rowBackgroundBase)
                    }
                    .basePalette()
                    .scrollDismissesKeyboard(.interactively)
                    .environment(\.editMode, .constant(dragEnabled ? .active : .inactive))
                    .safeAreaInset(edge: .top, spacing: 0) {
                        DeckBrowseSearch(text: $search, prompt: "Search queue")
                    }
                    .refreshable { await load() }
                }
            } else if let error {
                ContentUnavailableView {
                    Label("Queue Unavailable", systemImage: "list.bullet")
                } description: { Text(error) } actions: {
                    Button("Retry") { Task { await load() } }
                }
            } else {
                ProgressView("Loading queue…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.groupedBackgroundBase)
        .modifier(QueuePresentation(presented: presented, changing: changing, close: { dismiss() }))
        .task(id: queueKey) { if !changing { await load() } }
        .alert("Queue", isPresented: Binding(get: { error != nil && queue != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func sectionFoldHeader(_ title: String, count: Int, open: Binding<Bool>) -> some View {
        Button {
            withAnimation(.snappy) { open.wrappedValue.toggle() }
        } label: {
            HStack(spacing: 6) {
                Text(title)
                Spacer()
                Text(count == 1 ? "1 song" : "\(count) songs")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .textCase(nil)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .rotationEffect(.degrees(open.wrappedValue ? 0 : -90))
                    .foregroundStyle(deckAccent)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private struct QueuePresentation: ViewModifier {
        let presented: Bool
        let changing: Bool
        let close: () -> Void

        func body(content: Content) -> some View {
            if presented {
                content
                    .navigationTitle("Up Next")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Done", action: close).disabled(changing) }
                    }
                    .settingsButton()
                    .interactiveDismissDisabled(changing)
            } else {
                content
            }
        }
    }

    private func orderedUpcoming(in queue: DeckQueue) -> [DeckQueue.Item] {
        if let state = queueKey, state.hash == queue.hash, state.pos == queue.pos,
           let order = state.upNext, !order.isEmpty {
            let items = Dictionary(queue.items.map { ($0.i, $0) }, uniquingKeysWith: { first, _ in first })
            var seen = Set([queue.pos])
            return order.compactMap { seen.insert($0).inserted ? items[$0] : nil }
        }
        if let mode = deck.modes?.repeatMode, mode == 0 || mode == 3 { return [] }
        return queue.items.filter { $0.i > queue.pos }
    }

    private func canReorder(_ queue: DeckQueue) -> Bool {
        deck.online && deck.modes?.repeatMode == 2 &&
        queue.hash != nil && queueKey?.hash == queue.hash && queueKey?.pos == queue.pos &&
        reorderWindow(in: queue).count > 1
    }

    private func reorderWindow(in queue: DeckQueue) -> [DeckQueue.Item] {
        Array(orderedUpcoming(in: queue).prefix(reorderLimit))
    }

    private func changeToPlayAll() {
        guard !changing, deck.online, let client = deck.client else { return }
        changing = true
        Task {
            defer { changing = false }
            do {
                try await client.command(DeckCommand(op: "repeat", mode: 2))
                await load()
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }

    private func resolvedPendingOrder(in queue: DeckQueue) -> [DeckQueue.Item]? {
        guard let pendingOrder else { return nil }
        let items = Dictionary(queue.items.map { ($0.i, $0) }, uniquingKeysWith: { first, _ in first })
        return pendingOrder.compactMap { items[$0] }
    }

    private func moveUpcoming(_ upcoming: [DeckQueue.Item], allUpcoming: [DeckQueue.Item],
                              in displayed: DeckQueue, from offsets: IndexSet, to destination: Int) {
        guard !changing, canReorder(displayed) else { return }
        var reordered = upcoming
        reordered.move(fromOffsets: offsets, toOffset: destination)
        guard reordered != upcoming else { return }
        pendingOrder = reordered.map(\.i) + Array(allUpcoming.dropFirst(reorderLimit)).map(\.i)
        reorder(upcoming, to: reordered, in: displayed)
    }

    private func reorder(_ original: [DeckQueue.Item], to reordered: [DeckQueue.Item], in displayed: DeckQueue) {
        guard !changing, canReorder(displayed), reorderWindow(in: displayed) == original,
              let client = deck.client else {
            pendingOrder = nil
            return
        }

        // Deck can promote existing tracks to the front without reloading playback. Keep the
        // longest suffix already in the right relative order and promote the rest in reverse.
        var prefixCount = reordered.count
        for item in original.reversed() where prefixCount > 0 && reordered[prefixCount - 1] == item {
            prefixCount -= 1
        }

        func isConfirmed() -> Bool {
            if reorderWindow(in: displayed) == reordered { return true }
            guard prefixCount > 0 else { return false }
            return orderedUpcoming(in: displayed).prefix(prefixCount).elementsEqual(reordered.prefix(prefixCount))
        }

        changing = true
        Task {
            defer {
                changing = false
                pendingOrder = nil
            }
            do {
                let fresh = try await client.queue()
                let changed = DeckError.refused("The Q2 queue changed while reordering. Check the current order before trying again.")
                guard fresh.hash == displayed.hash, fresh.pos == displayed.pos, fresh.items == displayed.items else {
                    throw changed
                }
                for track in reordered.prefix(prefixCount).reversed() {
                    guard deck.link == client.link, deck.modes?.repeatMode == 2,
                          queueKey?.hash == displayed.hash, queueKey?.pos == displayed.pos else {
                        throw changed
                    }
                    try await client.command(DeckCommand(op: "playNext", index: track.i))
                }
                for attempt in 0..<16 {
                    if isConfirmed() { return }
                    try await Task.sleep(for: .milliseconds(attempt == 0 ? 120 : 250))
                    if isConfirmed() { return }
                    if attempt.isMultiple(of: 2), let snapshot = try? await client.playbackSnapshot() {
                        deck.applyPlaybackState(snapshot, full: true)
                        if isConfirmed() { return }
                        if snapshot.queue?.hash == displayed.hash, snapshot.queue?.pos != displayed.pos {
                            await load()
                            return
                        }
                    }
                }
                throw DeckError.refused("Deck couldn't confirm the new order. Check Up Next on the Q2.")
            } catch is CancellationError {
            } catch {
                await load()
                self.error = error.localizedDescription
            }
        }
    }

    private func row(_ track: DeckQueue.Item, in queue: DeckQueue) -> some View {
        let current = track.i == queue.pos
        let routes = libraryRoutes(for: track)
        let subtitle = [track.artist, track.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " — ")
        let seconds = max(0, (track.ms ?? 0) / 1000)
        return Button {
            change("jump", track: track, in: queue)
        } label: {
            HStack(spacing: 12) {
                DeckLibraryArtwork(deck: deck, path: track.art ?? routes.artPath, fallback: routes.artPath,
                                   points: 40, pixels: DeckLibraryCache.thumbnailSize)
                    .overlay(alignment: .bottomTrailing) {
                        if current {
                            Image(systemName: "speaker.wave.2.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(3)
                                .background(deckAccent, in: .circle)
                                .offset(x: 3, y: 3)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.body.weight(current ? .semibold : .medium))
                        .foregroundStyle(current ? deckAccent : Color.primary)
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if seconds > 0 {
                    Text("\(seconds / 60):\(String(format: "%02d", seconds % 60))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .disabled(!deck.online || changing)
        .contextMenu {
            if !current {
                Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                    change("playNext", track: track, in: queue)
                }
                Button("Remove from Queue", systemImage: "trash", role: .destructive) {
                    change("remove", track: track, in: queue)
                }
            }
            if let onNavigate, (routes.albumID != nil || routes.artistID != nil) {
                Divider()
                if let albumID = routes.albumID {
                    Button("Go to Album", systemImage: "square.stack") { onNavigate(.album(albumID)) }
                }
                if let artistID = routes.artistID {
                    Button("Go to Artist", systemImage: "person") { onNavigate(.artist(artistID)) }
                }
            }
        }
    }

    private func libraryRoutes(for item: DeckQueue.Item) -> (albumID: String?, artistID: String?, artPath: String?) {
        guard let library else { return (nil, nil, nil) }
        let matchedTrack: DeckLibrary.Track? = if let id = item.trackID {
            library.tracks.first { $0.id == id }
        } else {
            library.tracks.first { $0.t == item.title && (item.artist.isEmpty || $0.a == item.artist) }
        }
        guard let track = matchedTrack else { return (nil, nil, nil) }
        let album = library.albums.indices.contains(track.al) ? library.albums[track.al] : nil
        return (album?.id, library.artistID(forAlbumIndex: track.al), album?.artworkPath)
    }

    private func load() async {
        guard let client = deck.client else { return }
        do {
            let fresh = try await client.queue()
            try Task.checkCancellation()
            if deck.link == client.link { queue = fresh }
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }

    private func change(_ operation: String, track: DeckQueue.Item, in displayed: DeckQueue) {
        guard !changing, deck.online, let client = deck.client else { return }
        changing = true
        Task {
            defer { changing = false }
            do {
                let fresh = try await client.queue()
                guard deck.link == client.link else { return }
                queue = fresh
                let sameQueue = displayed.hash.map { $0 == fresh.hash } ?? (displayed.items == fresh.items)
                guard sameQueue, fresh.items.contains(track), operation == "jump" || track.i != fresh.pos else {
                    throw DeckError.refused("The queue changed. Choose the track again.")
                }
                try await client.command(DeckCommand(op: operation, index: track.i))
                if operation == "jump" { dismiss() } else { await load() }
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }
}

/// Its content is built again only when key changes, whatever redraws the view around it.
struct BuiltOnChange<Content: View>: View, @MainActor Equatable {
    let key: [String]
    @ViewBuilder let content: () -> Content

    var body: some View { content() }

    static func == (a: Self, b: Self) -> Bool { a.key == b.key }
}
