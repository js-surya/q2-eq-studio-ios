// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import VisionKit

struct DeckWorkspace: View {
    @Binding var selection: StudioWorkspace
    let deck: DeckSession
    @Environment(\.deckAccent) private var deckAccent
    @State private var pairing = false
    @State private var phoneLibrary = false
    @State private var pairingAfterLibrary = false
    @State private var navigation = DeckLibraryNavigation()
    @State private var libraryPlayer: LibraryPlayer?
    @State private var openedNowPlaying = false
    @State private var hidesLibraryBar = false
    /// Now Playing or the Library, held while Settings is open over the tab: SyncLink connecting from
    /// its page swapped the view under it and took Settings away (#4)
    @State private var heldNowPlaying: Bool?
    @Environment(Studio.self) private var studio

    private enum LibraryPlayer: Hashable, Identifiable {
        case wifi, bluetooth
        var id: Self { self }
    }

    var body: some View {
        Group {
            if heldNowPlaying ?? wantsNowPlaying {
                DeckNowPlaying(deck: deck, workspace: $selection, libraryNavigation: navigation,
                               openPairing: { pairing = true }, openPhoneLibrary: { phoneLibrary = true })
            } else {
                libraryScreen(presented: false)
            }
        }
        .onChange(of: deck.online, initial: true) {
            if deck.online { openedNowPlaying = true }
        }
        .task(id: studio.settingsOpen) {
            if studio.settingsOpen { return heldNowPlaying = wantsNowPlaying }
            // after Settings' own back animation: swapped during it, the Library came without its title
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { heldNowPlaying = nil }
        }
        .onChange(of: deck.link) { openedNowPlaying = deck.online }
        .onChange(of: deck.savedLink?.key) {
            navigation.path = []
            navigation.search = ""
            navigation.albumAnchor = nil
            navigation.pageSearch = [:]
            navigation.catalog = nil
            navigation.catalogKey = nil
            navigation.recentSongIDs = []
            navigation.showsRecentSongs = false
        }
        .sheet(isPresented: $pairing) { DeckPairing(deck: deck) }
        .sheet(isPresented: $phoneLibrary, onDismiss: {
            if pairingAfterLibrary {
                pairingAfterLibrary = false
                pairing = true
            }
        }) {
            libraryScreen(presented: true)
        }
        .tint(.primary)
    }

    private func libraryScreen(presented: Bool) -> some View {
        @Bindable var navigation = navigation
        return NavigationStack(path: $navigation.path) {
            DeckLibraryView(deck: deck, navigation: navigation,
                            phoneLayout: presented || !Orientations.usesAdaptiveDeckLayout,
                            connect: { openPairing(fromLibrarySheet: presented) })
                .navigationTitle("Library")
                .toolbar {
                    if presented {
                        ToolbarItem(placement: .cancellationAction) { Button("Done") { phoneLibrary = false } }
                    } else {
                        WorkspaceToolbar(workspace: $selection)
                    }
                    if deck.link != nil {
                        ToolbarItem(placement: .topBarTrailing) {
                            DeckConnectionMenu(deck: deck, connect: { openPairing(fromLibrarySheet: presented) },
                                               onForget: { phoneLibrary = false })
                        }
                    }
                }
                .settingsButton()
                .environment(\.deckNavigation, navigation)
        }
        .onPreferenceChange(HidesDeckLibraryBarKey.self) { hidesLibraryBar = $0 }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            if !hidesLibraryBar && (!deck.online || deck.track != nil) {
                libraryBar(fromLibrarySheet: presented)
                    .frame(minHeight: 48)
                    .glassEffect(.regular.tint(Color(uiColor: .systemBackground).opacity(0.35)), in: .capsule)
                    .frame(maxWidth: 420)
                    .padding(.horizontal, 21)
                    .padding(.top, 6)
                    .padding(.bottom, 2)
            }
        }
        .fullScreenCover(item: $libraryPlayer) { player in
            if player == .bluetooth {
                DeckBluetoothNowPlaying(deck: deck, library: navigation.catalog) { route in
                    navigation.path.append(route)
                }
            } else {
                DeckNowPlaying(deck: deck, libraryNavigation: navigation)
            }
        }
        .alert("Deck", isPresented: Binding(get: { deck.commandIssue != nil || deck.syncLink.playError != nil }, set: {
            if !$0 {
                deck.commandIssue = nil
                deck.syncLink.clearPlayError()
            }
        })) {
            Button("OK") {
                deck.commandIssue = nil
                deck.syncLink.clearPlayError()
            }
        } message: { Text(deck.commandIssue ?? deck.syncLink.playError ?? "") }
    }

    private var wantsNowPlaying: Bool {
        phoneLibrary || (!deck.syncLink.connected && (deck.online || (openedNowPlaying && deck.link != nil)))
    }

    @ViewBuilder private func libraryBar(fromLibrarySheet: Bool) -> some View {
        if deck.syncLink.connected {
            DeckBluetoothMiniPlayer(deck: deck) { libraryPlayer = .bluetooth }
        } else if !deck.online {
            Button {
                openPairing(fromLibrarySheet: fromLibrarySheet)
            } label: {
                HStack(spacing: 10) {
                    Label {
                        Text("Connect Q2")
                    } icon: {
                        Image(systemName: "link").foregroundStyle(deckAccent)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else if let track = deck.track {
            DeckMiniPlayer(deck: deck, track: track) { libraryPlayer = .wifi }
        }
    }

    private func openPairing(fromLibrarySheet: Bool) {
        if fromLibrarySheet {
            pairingAfterLibrary = true
            phoneLibrary = false
        } else {
            pairing = true
        }
    }
}

struct DeckConnectionMenu: View {
    let deck: DeckSession
    let connect: () -> Void
    var onForget: (() -> Void)? = nil
    @State private var confirmsForget = false

    var body: some View {
        Menu("Deck Connection", systemImage: "ellipsis.circle") {
            Button("Connect Again", systemImage: "link", action: connect)
            Button("Forget Deck…", systemImage: "link.badge.minus") { confirmsForget = true }
        }
        // forgetting also deletes the library saved on this device, which Bluetooth browses
        .confirmationDialog("Forget Deck?", isPresented: $confirmsForget, titleVisibility: .visible) {
            Button("Forget Deck", role: .destructive) {
                deck.forget()
                onForget?()
            }
        } message: {
            Text("This also deletes the library saved on this device, so Bluetooth can't browse it until you connect to Deck over Wi-Fi again.")
        }
    }
}

struct DeckMiniPlayer: View {
    let deck: DeckSession
    let track: DeckTrack
    let open: () -> Void
    var body: some View {
        let playing = deck.playback?.status == "playing"
        return HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 9) {
                    DeckCover(image: deck.cover, radius: 7).frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.footnote.weight(.semibold)).lineLimit(1)
                        Text(track.artist).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 10)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Open Now Playing")
            .accessibilityValue([track.title, track.artist].filter { !$0.isEmpty }.joined(separator: ", "))
            control(playing ? "Pause" : "Play", icon: playing ? "pause.fill" : "play.fill", operation: "toggle")
            control("Next Track", icon: "forward.fill", operation: "next")
                .padding(.trailing, 6)
        }
        .buttonStyle(.plain)
    }

    private func control(_ title: String, icon: String, operation: String) -> some View {
        Button {
            Task { await deck.send(DeckCommand(op: operation)) }
        } label: {
            Label(title, systemImage: icon)
                .labelStyle(.iconOnly)
                .font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(!deck.online)
    }
}

private struct DeckBluetoothMiniPlayer: View {
    let deck: DeckSession
    let open: () -> Void
    @Environment(\.deckAccent) private var deckAccent
    @State private var cover: UIImage?

    private var remote: SyncLinkRemote { deck.syncLink }

    private var subtitle: String {
        if remote.playRequest != nil { return "Finding track on Q2…" }
        if let artist = remote.trackArtist, !artist.isEmpty { return artist }
        return "SyncLink"
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 9) {
                    if remote.trackTitle != nil {
                        DeckCover(image: cover, radius: 7).frame(width: 34, height: 34)
                    } else {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(deckAccent)
                            .frame(width: 34, height: 34)
                            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 7, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(remote.trackTitle ?? "Q2 connected")
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 10)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Open Now Playing")
            .accessibilityValue(remote.trackTitle ?? "Q2 connected over SyncLink")
            HStack(spacing: 2) {
                Button("Previous Track", systemImage: "backward.fill") { remote.skip(forward: false) }
                    .labelStyle(.iconOnly)
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
                Button(remote.isPlaying ? "Pause" : "Play",
                       systemImage: remote.isPlaying ? "pause.fill" : "play.fill") {
                    remote.togglePlayback()
                }
                .labelStyle(.iconOnly)
                .font(.subheadline.weight(.semibold))
                .frame(width: 42, height: 44)
                .contentShape(Rectangle())
                Button("Next Track", systemImage: "forward.fill") { remote.skip(forward: true) }
                    .labelStyle(.iconOnly)
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .padding(.trailing, 6)
        }
        .buttonStyle(.plain)
        .task(id: "\(deck.savedLink?.key ?? "")|\(remote.trackPath ?? "")") {
            cover = nil
            guard let path = remote.trackPath else { return }
            let image = await deck.bluetoothCover(path: path, pixels: 120)
            if !Task.isCancelled, remote.trackPath == path { cover = image }
        }
    }
}

private struct DeckPairing: View {
    let deck: DeckSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.deckAccent) private var deckAccent
    private let savedLink: Q2Link?
    @State private var address: String
    @State private var pin = ""
    @State private var error: String?
    @State private var scanning = false
    @State private var scannedCode: String?
    @State private var scanError: String?
    @State private var connection: Task<Void, Never>?

    init(deck: DeckSession) {
        self.deck = deck
        savedLink = deck.link == nil ? deck.savedLink : nil
        _address = State(initialValue: (deck.link ?? savedLink)?.base.absoluteString ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if let savedLink {
                        Section {
                            Button("Reconnect to Saved Q2", systemImage: "link") { connect(using: savedLink) }
                                .disabled(connection != nil)
                        }
                    }
                    Section {
                        TextField("Address or QR link", text: $address)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("PIN", text: $pin).keyboardType(.numberPad)
                        if DataScannerViewController.isSupported {
                            Button("Scan Deck's Code", systemImage: "qrcode.viewfinder") {
                                scanError = nil
                                scanning = true
                            }
                            .disabled(connection != nil)
                        }
                        if let error { Text(error).foregroundStyle(.secondary) }
                        if connection != nil { ProgressView() }
                    } footer: {
                        Text("Open Deck on your Q2 (Library → Apps → Deck) with this device on the same Wi-Fi, then use the address and PIN it shows.")
                    }
                    Section {
                        SyncLinkConnectionRows(syncLink: deck.syncLink)
                    } header: {
                        Text("Bluetooth SyncLink")
                    } footer: {
                        Text("Away from Wi-Fi, SyncLink plays offline-saved tracks and controls the Q2 over Bluetooth.")
                    }
                }
                .listRowBackground(Color.rowBackgroundBase)
            }
            .onChange(of: deck.syncLink.connected) {
                if deck.syncLink.connected { dismiss() }
            }
            .basePalette()
            .navigationTitle("Connect to Deck")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Connect") { connect() }
                        .buttonStyle(.glassProminent)
                        .tint(deckAccent)
                        .disabled(connection != nil || (Q2Link(scanned: address) == nil && (pin.count != 6 || DeckClient.address(address) == nil)))
                }
            }
            .fullScreenCover(isPresented: $scanning, onDismiss: {
                if let scannedCode {
                    address = scannedCode
                    self.scannedCode = nil
                    connect()
                }
            }) {
                NavigationStack {
                    ZStack(alignment: .bottom) {
                        QRScanner(unavailable: { scanError = $0 }) { code in
                            guard scanning, scannedCode == nil, Q2Link(scanned: code) != nil else { return }
                            scannedCode = code
                            scanning = false
                        }
                        .ignoresSafeArea()

                        VStack(spacing: 12) {
                            Text(scanError ?? "Point your camera at the QR code shown in Deck on your Q2.")
                                .font(.subheadline)
                            Button("Enter Address and PIN", systemImage: "keyboard") { scanning = false }
                                .buttonStyle(.glass)
                        }
                        .multilineTextAlignment(.center)
                        .padding(16)
                        .glassEffect(.regular, in: .rect(cornerRadius: 22))
                        .padding()
                        .accessibilityAddTraits(scanError == nil ? [] : .updatesFrequently)
                    }
                    .navigationTitle("Scan Deck's Code")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { scanning = false } }
                    }
                }
            }
        }
        .onDisappear { connection?.cancel() }
    }

    private func connect(using savedLink: Q2Link? = nil) {
        guard connection == nil else { return }
        connection = Task {
            defer { connection = nil }
            do {
                let link: Q2Link
                if let savedLink { link = savedLink }
                else if let scanned = Q2Link(scanned: address) { link = scanned }
                else if let base = DeckClient.address(address) { link = try await DeckClient.signIn(base: base, pin: pin) }
                else { throw DeckError.invalid }
                try await deck.connect(link)
                dismiss()
            } catch is CancellationError {} catch {
                self.error = error.localizedDescription
            }
        }
    }
}

enum DeckMixSeedKind: String, CaseIterable, Identifiable, Hashable {
    case song, album, artist
    var id: Self { self }
    var title: String {
        switch self {
        case .song: "From a Song"
        case .album: "From an Album"
        case .artist: "From an Artist"
        }
    }
    var icon: String {
        switch self {
        case .song: "music.note"
        case .album: "record.circle"
        case .artist: "person"
        }
    }
}

enum DeckLibraryRoute: Hashable {
    case artists, songs, genres, playlists, mixes
    case album(String), artist(String), artistSongs(String), genre(String)
    case folder(title: String, path: String)
    case playlist(id: String, name: String)
    case mixSeed(DeckMixSeedKind)
    case mixDetail(name: String, key: String, track: String?)
}

@Observable final class DeckLibraryNavigation: Equatable {
    static func == (lhs: DeckLibraryNavigation, rhs: DeckLibraryNavigation) -> Bool { lhs === rhs }
    var path: [DeckLibraryRoute] = []
    var search = ""
    var albumAnchor: String?
    var pageSearch: [DeckLibraryRoute: String] = [:]
    var catalog: DeckLibrary?
    var catalogKey: String?
    var recentSongIDs: [String] = []
    var showsRecentSongs = false
    @ObservationIgnored var downloadID = UUID()
}

extension EnvironmentValues {
    @Entry var embeddedDeckLibrary: DeckLibraryNavigation?
    @Entry var deckNavigation: DeckLibraryNavigation?
}

struct DeckLibraryLink<Label: View>: View {
    @Environment(\.embeddedDeckLibrary) private var navigation
    let route: DeckLibraryRoute
    var showsDisclosure = false
    @ViewBuilder let label: () -> Label

    var body: some View {
        if let navigation {
            Button { navigation.path.append(route) } label: {
                if showsDisclosure {
                    HStack(spacing: 12) {
                        label()
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                } else {
                    label()
                }
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink(value: route, label: label)
        }
    }
}

struct DeckLibrarySettingsButton: ViewModifier {
    @Environment(\.embeddedDeckLibrary) private var navigation

    func body(content: Content) -> some View {
        if navigation == nil { content.settingsButton() }
        else { content }
    }
}

struct DeckLibraryView: View {
    let deck: DeckSession
    @Bindable var navigation: DeckLibraryNavigation
    var embedded = false
    var phoneLayout = false
    /// opens Connect to Deck, for a library to save while Bluetooth is on
    var connect: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.deckAccent) private var deckAccent
    @State private var hasMixtape = false
    @State private var hasSavedPlaylists = false
    @State private var error: String?
    @State private var retry = 0
    @State private var savingOverWifi = false
    @AppStorage("deck.albums.sort") private var albumSort = DeckLibrary.AlbumSort.artist
    @AppStorage("deck.songs.sort") private var songSort = DeckLibrary.SongSort.title

    private var library: DeckLibrary? {
        navigation.catalogKey == deck.savedLink?.key ? navigation.catalog : nil
    }

    var body: some View {
        Group {
            if embedded {
                let route = navigation.path.last
                ZStack {
                    libraryContent
                        .opacity(route == nil ? 1 : 0)
                        .allowsHitTesting(route == nil)
                        .accessibilityHidden(route != nil)
                    if let route, let library {
                        VStack(spacing: 0) {
                            Button("Back", systemImage: "chevron.left") {
                                navigation.path.removeLast()
                            }
                            .buttonStyle(.glass)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 4)
                            destination(route, library: library)
                                .id(navigation.path)
                        }
                    }
                }
                .environment(\.embeddedDeckLibrary, navigation)
                .environment(\.deckNavigation, navigation)
            } else {
                libraryContent
                    .navigationDestination(for: DeckLibraryRoute.self) { route in
                        Group {
                            if let library { destination(route, library: library) }
                            else { ProgressView("Reading the Q2 library…") }
                        }
                        // the bar at the bottom is outside the NavigationStack, so a page opened from the
                        // Library isn't moved clear of it: its last rows stayed under the bar (#11)
                        .contentMargins(.bottom, 76, for: .scrollContent)
                    }
            }
        }
        .background(Color.groupedBackgroundBase)
        .task(id: LoadKey(savedLink: deck.savedLink, link: deck.link, online: deck.online,
                          retry: retry, revision: deck.libraryRevision)) {
            await load()
        }
        .task(id: deck.link) {
            hasMixtape = false
            await checkMixtape()
        }
    }

    private var libraryContent: some View {
        Group {
            if let library {
                if phoneLayout { phoneContent(for: library) }
                else { content(for: library) }
            } else if !deck.online, deck.syncLink.connected {
                // Bluetooth browses the copy saved from Deck over Wi-Fi: with none, the link isn't the problem
                DeckNoSavedLibrary(deck: deck, loading: savingOverWifi, error: error,
                                   connect: connect, retry: { retry += 1 })
            } else if !deck.online {
                ContentUnavailableView {
                    Label("Q2 Disconnected", systemImage: "ipod")
                } description: {
                    Text(deck.playbackIssue ?? "Open Deck under Library → Apps on your Q2 to browse its music.")
                }
            } else if let error {
                ContentUnavailableView {
                    Label("Library Unavailable", systemImage: "opticaldisc")
                } description: {
                    Text(error)
                } actions: {
                    Button("Retry") { retry += 1 }.buttonStyle(.glassProminent).tint(deckAccent)
                }
            } else {
                ProgressView("Reading the Q2 library…")
            }
        }
    }

    private func content(for library: DeckLibrary) -> some View {
        let search = navigation.search.trimmingCharacters(in: .whitespacesAndNewlines)
        let albums = matchingAlbums(in: library, query: search)
        return GeometryReader { space in
            let showsGrid = space.size.width >= 460 && !dynamicTypeSize.isAccessibilitySize
            let columns = showsGrid
                ? [GridItem(.adaptive(minimum: 146, maximum: 224), spacing: 16, alignment: .top)]
                : [GridItem(.flexible())]
            let letterEntries = albumLetterEntries(for: albums, in: library)
            ScrollViewReader { proxy in
                ScrollView {
                    browseHeader(search: search)
                    HStack {
                        Text("Albums").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        Spacer()
                        DeckSortMenu(title: "Sort Albums", selection: $albumSort)
                    }
                    .padding(.horizontal, 20)

                    LazyVGrid(columns: columns, alignment: .leading, spacing: showsGrid ? 20 : 6) {
                        ForEach(albums, id: \.self) { index in
                            DeckAlbumLink(deck: deck, library: library, index: index,
                                          showsYear: albumSort == .year, tile: showsGrid, showsDisclosure: !showsGrid)
                                .id(library.albums[index].id)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 20)

                    if !search.isEmpty {
                        if albums.isEmpty {
                            Text("No matching albums")
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 20)
                        }
                        searchSongs(in: library, matching: search)
                    }
                }
                .scrollPosition(id: $navigation.albumAnchor, anchor: .top)
                .safeAreaInset(edge: .top, spacing: 0) {
                    DeckBrowseSearch(text: $navigation.search, prompt: "Albums, artists and songs")
                }
                .scrollDismissesKeyboard(.interactively)
                .contentMargins(.bottom, embedded ? 16 : 76, for: .scrollContent)
                .refreshable {
                    await load()
                    await checkMixtape()
                }
                .deckLetterIndex(letterEntries, shown: search.isEmpty, top: 8, bottom: embedded ? 8 : 76) { id in
                    proxy.scrollTo(id, anchor: .top)
                }
            }
        }
    }

    private func phoneContent(for library: DeckLibrary) -> some View {
        let query = navigation.search.trimmingCharacters(in: .whitespacesAndNewlines)
        let albums = matchingAlbums(in: library, query: query)
        let letterEntries = albumLetterEntries(for: albums, in: library)
        return ScrollViewReader { proxy in
            List {
                // the search field is the list's first row, under the large title: pinned above the list
                // (a safe-area inset), the title wasn't drawn unless a status row came first
                DeckBrowseSearch(text: $navigation.search, prompt: "Albums, artists and songs")
                    .listRowInsets(EdgeInsets(top: 0, leading: -4, bottom: 0, trailing: -4))  // the rows' 16-point margins
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                Group {
                    if deck.online, let coverSync = deck.coverSync {
                        Section {
                            ProgressView("Saving album covers…", value: Double(coverSync.saved), total: Double(coverSync.total))
                                .font(.footnote)
                        }
                    }
                    if deck.syncLink.connected {
                        // the bar at the bottom says SyncLink: a row here pushed the list down as it came (#4)
                    } else if !deck.online {
                        Section {
                            Label("Saved library. Connect to your Q2 to play.", systemImage: "externaldrive")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } else if let issue = deck.playbackIssue {
                        Section { Text(issue).font(.footnote).foregroundStyle(.secondary) }
                    }
                    if query.isEmpty {
                        Section("Browse") { categories(chips: false) }
                    }
                    Section {
                        ForEach(albums, id: \.self) { index in
                            DeckAlbumLink(deck: deck, library: library, index: index, showsYear: albumSort == .year)
                                .id(library.albums[index].id)
                        }
                    } header: {
                        HStack {
                            Text("Albums")
                            Spacer()
                            DeckSortMenu(title: "Sort Albums", selection: $albumSort)
                        }
                    }
                    if !query.isEmpty {
                        Section {
                            ForEach(matchingSongs(in: library, query: query)) { track in
                                searchSong(track, in: library)
                            }
                        } header: {
                            HStack {
                                Text("Songs")
                                Spacer()
                                DeckSortMenu(title: "Sort Songs", selection: $songSort)
                            }
                        }
                    }
                }
                .listRowBackground(Color.rowBackgroundBase)
            }
            .basePalette()
            .scrollDismissesKeyboard(.interactively)
            .contentMargins(.bottom, 76, for: .scrollContent)
            .refreshable {
                await load()
                await checkMixtape()
            }
            .deckLetterIndex(letterEntries, shown: query.isEmpty, top: 8, bottom: 76) { id in
                proxy.scrollTo(id, anchor: .top)
            }
        }
    }

    private func albumLetterEntries(for albums: [Int], in library: DeckLibrary) -> [(letter: String, id: String)] {
        guard albumSort != .year, albums.count >= 20 else { return [] }
        return DeckLetterIndex.entries(for: albums) { index in
            let album = library.albums[index]
            let source = albumSort == .title ? album.title : album.artist
            return (DeckLibrary.letterGroup(for: source), album.id)
        }
    }

    private func matchingAlbums(in library: DeckLibrary, query: String) -> [Int] {
        library.albumOrder[albumSort, default: []].filter {
            query.isEmpty || library.albums[$0].title.localizedCaseInsensitiveContains(query)
                || library.albums[$0].artist.localizedCaseInsensitiveContains(query)
        }
    }

    private func browseHeader(search: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if deck.online, let coverSync = deck.coverSync {
                ProgressView("Saving album covers…", value: Double(coverSync.saved), total: Double(coverSync.total))
                    .font(.footnote)
            }
            if deck.syncLink.connected {
                // the bar at the bottom says SyncLink: a row here pushed the list down as it came (#4)
            } else if !deck.online {
                Label("Saved library. Connect to your Q2 to play.", systemImage: "externaldrive")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if let issue = deck.playbackIssue {
                Text(issue).font(.footnote).foregroundStyle(.secondary)
            }
            if search.isEmpty {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) { categories() }
                } else {
                    // as many rows as the chips need, each whole: on a narrow screen (an iPhone Duo's)
                    // a row of four was squeezed to "A…", "Son…"
                    DeckChipFlow(spacing: 8) { categories() }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    @ViewBuilder private func categories(chips: Bool = true) -> some View {
        offlineCategories(chips: chips)
        if deck.online {
            onlineCategories(chips: chips)
        } else if hasSavedPlaylists {  // saved on Wi-Fi, for SyncLink (#14)
            category("Playlists", icon: "music.note.list", route: .playlists, chip: chips)
        }
    }

    @ViewBuilder private func offlineCategories(chips: Bool = true) -> some View {
        category("Artists", icon: "person.2", route: .artists, chip: chips)
        category("Songs", icon: "music.note", route: .songs, chip: chips)
        category("Genres", icon: "guitars", route: .genres, chip: chips)
        category("Folders", icon: "folder", route: .folder(title: "Folders", path: ""), chip: chips)
    }

    @ViewBuilder private func onlineCategories(chips: Bool = true) -> some View {
        category("Playlists", icon: "music.note.list", route: .playlists, chip: chips)
        if hasMixtape { category("Mixes", icon: "recordingtape", route: .mixes, chip: chips) }
    }

    @ViewBuilder private func category(_ title: LocalizedStringKey, icon: String, route: DeckLibraryRoute,
                                      chip: Bool) -> some View {
        if chip {
            DeckLibraryLink(route: route) {
                browseLabel(title, icon: icon)
                    .font(.subheadline)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(.fill.quaternary, in: .capsule)
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink(value: route) { browseLabel(title, icon: icon) }
        }
    }

    private func searchSongs(in library: DeckLibrary, matching search: String) -> some View {
        let tracks = matchingSongs(in: library, query: search)
        return LazyVStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Songs").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                DeckSortMenu(title: "Sort Songs", selection: $songSort)
            }
            if tracks.isEmpty {
                Text("No matching songs").foregroundStyle(.secondary)
            }
            ForEach(tracks) { track in
                searchSong(track, in: library).buttonStyle(.plain)
            }
        }
        .padding(20)
    }

    private func matchingSongs(in library: DeckLibrary, query: String) -> [DeckLibrary.Track] {
        library.sortedSongs(by: songSort, recentIDs: navigation.recentSongIDs).filter {
            $0.t.localizedCaseInsensitiveContains(query) || $0.a.localizedCaseInsensitiveContains(query)
        }
    }

    private func searchSong(_ track: DeckLibrary.Track, in library: DeckLibrary) -> some View {
        let albumID = library.albums.indices.contains(track.al) ? library.albums[track.al].id : nil
        return Button {
            Task { await deck.play(track, wifiCommand: DeckCommand(op: "play", tracks: [track.id])) }
        } label: {
            DeckSongRow(deck: deck, track: track, library: library)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .disabled(!deck.canPlay(track))
        .deckQueueActions(deck: deck, tracks: [track.id], albumID: albumID, artistID: library.artistID(forAlbumIndex: track.al))
    }

    private func search(for route: DeckLibraryRoute) -> Binding<String> {
        Binding(get: { navigation.pageSearch[route, default: ""] },
                set: { navigation.pageSearch[route] = $0 })
    }

    @ViewBuilder private func destination(_ route: DeckLibraryRoute, library: DeckLibrary) -> some View {
        switch route {
        case .artists:
            DeckArtistsView(deck: deck, library: library, search: search(for: route))
        case .songs:
            DeckSongsView(deck: deck, library: library, recentIDs: navigation.recentSongIDs,
                          search: search(for: route), showsRecent: $navigation.showsRecentSongs,
                          refresh: { await load() })
        case .genres:
            DeckGenresView(deck: deck, library: library, search: search(for: route))
        case .playlists:
            DeckPlaylistsView(deck: deck, library: library, search: search(for: route))
        case .mixes:
            MixesView(deck: deck)
        case .mixSeed(let kind):
            MixSeedPicker(deck: deck, kind: kind)
        case .mixDetail(let name, let key, let track):
            MixDetail(deck: deck, name: name, key: key, track: track)
        case .album(let id):
            if let index = library.albums.firstIndex(where: { $0.id == id }) {
                DeckAlbumPage(deck: deck, library: library, index: index, navigation: navigation)
            } else { missingItem }
        case .artist(let id):
            if let artist = library.artist(matching: id) {
                DeckArtistAlbumsView(deck: deck, library: library, artist: artist)
            } else { missingItem }
        case .artistSongs(let id):
            if let artist = library.artist(matching: id) {
                DeckArtistSongsView(deck: deck, library: library, artist: artist, search: search(for: route))
            } else { missingItem }
        case .genre(let id):
            if let genre = library.genres.first(where: { $0.id == id }) {
                DeckGenreAlbumsView(deck: deck, library: library, genre: genre, search: search(for: route))
            } else { missingItem }
        case .folder(let title, let path):
            DeckFoldersView(deck: deck, library: library, title: title, path: path, search: search(for: route))
        case .playlist(let id, let name):
            DeckPlaylistTracks(deck: deck, library: library, id: id, name: name, search: search(for: route))
        }
    }

    private var missingItem: some View {
        ContentUnavailableView("Library Item Unavailable", systemImage: "music.note")
    }

    private func browseLabel(_ title: LocalizedStringKey, icon: String) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: icon).foregroundStyle(deckAccent)
        }
    }

    private struct LoadKey: Equatable {
        let savedLink: Q2Link?
        let link: Q2Link?
        let online: Bool
        let retry: Int
        let revision: UUID
    }

    private func checkMixtape() async {
        guard let client = deck.client else { return }
        guard let available = try? await client.hasMixtape(),
              !Task.isCancelled, deck.link == client.link else { return }
        hasMixtape = available
    }

    private func load() async {
        guard let savedLink = deck.savedLink else { return }
        hasSavedPlaylists = !DeckLibraryCache.playlists(for: savedLink).isEmpty
        if library == nil, let cached = await DeckLibraryCache.load(for: savedLink),
           !Task.isCancelled, savedLink.key == deck.savedLink?.key, library == nil {
            navigation.catalogKey = savedLink.key
            navigation.catalog = cached
            navigation.recentSongIDs = DeckLibraryCache.recentlyAdded(for: savedLink)
        }
        // covers a library saved with Bluetooth on is still missing come over Wi-Fi; Bluetooth stays the link.
        // Only once Deck answers there (3.5 s at most, silently): away from Wi-Fi nothing shows or waits.
        if deck.syncLink.connected, let link = deck.link, link.key == savedLink.key, let library,
           library.albums.contains(where: { $0.artworkPath.map { !DeckLibraryCache.hasThumbnail($0, for: link) } ?? false }) {
            let client = DeckClient(link: link)
            if (try? await client.probe()) != nil, !Task.isCancelled {
                deck.syncAlbumCovers(library, for: client)
            }
        }
        guard let client = deck.firstLibraryClient(hasLibrary: library != nil), client.link.key == savedLink.key,
              !Task.isCancelled else { return }
        savingOverWifi = deck.syncLink.connected
        defer { savingOverWifi = false }
        let downloadID = UUID()
        navigation.downloadID = downloadID
        do {
            // the saved library's ETag, when it's the one showing: unchanged, Deck sends nothing (304)
            let known = library.flatMap { _ in DeckLibraryCache.etag(for: client.link) }
            guard let result = try await deck.downloadLibrary(using: client, ifNoneMatch: known) else {
                try Task.checkCancellation()
                guard deck.link == client.link, navigation.downloadID == downloadID, let library else { return }
                DeckLibraryCache.confirm(for: client.link)
                deck.rememberLibrary(library, for: client.link)
                error = nil
                deck.syncAlbumCovers(library, for: client)
                deck.syncPlaylists(using: client)
                return
            }
            try Task.checkCancellation()
            guard deck.link == client.link, navigation.downloadID == downloadID else { return }
            if !result.library.tracks.isEmpty {
                navigation.recentSongIDs = DeckLibraryCache.recordSongs(in: result.library, previous: library,
                                                                       for: client.link)
            }
            try? DeckLibraryCache.save(result.data, etag: result.etag, for: client.link)
            navigation.catalogKey = client.link.key
            navigation.catalog = result.library
            deck.rememberLibrary(result.library, for: client.link)
            error = nil
            deck.syncAlbumCovers(result.library, for: client)
            deck.syncPlaylists(using: client)
        }
        catch {
            guard !Task.isCancelled, deck.link == client.link, navigation.downloadID == downloadID else { return }
            self.error = error.localizedDescription
        }
    }
}

private struct DeckSortMenu<Order: Hashable & CaseIterable & RawRepresentable>: View where Order.RawValue == String {
    let title: LocalizedStringKey
    @Binding var selection: Order
    @Environment(\.deckAccent) private var deckAccent

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(Array(Order.allCases), id: \.self) { order in
                    Text(order.rawValue.capitalized).tag(order)
                }
            }
        } label: {
            Label("Sort", systemImage: "arrow.up.arrow.down")
                .font(.subheadline)
                .textCase(nil)
                .foregroundStyle(deckAccent)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(selection.rawValue.capitalized)
    }
}

private struct DeckSongsView: View {
    let deck: DeckSession
    let library: DeckLibrary
    let recentIDs: [String]
    @Environment(\.deckAccent) private var deckAccent
    @AppStorage("deck.songs.sort") private var sort = DeckLibrary.SongSort.title
    @AppStorage("deck.recent-songs.sort") private var recentSort = DeckLibrary.SongSort.recentlyAdded
    @Binding var search: String
    @Binding var showsRecent: Bool
    let refresh: () async -> Void

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let tracks = library.sortedSongs(by: showsRecent ? recentSort : sort,
                                         recentIDs: recentIDs, onlyRecent: showsRecent).filter {
            query.isEmpty || $0.t.localizedStandardContains(query) || $0.a.localizedStandardContains(query)
        }
        let letterEntries = songLetterEntries(for: tracks)
        ScrollViewReader { proxy in
            List {
                Group {
                    if tracks.isEmpty {
                        if !query.isEmpty {
                            ContentUnavailableView.search(text: query)
                        } else if showsRecent {
                            ContentUnavailableView("No Recently Added Songs", systemImage: "clock",
                                                   description: Text("Songs first seen after Deck’s initial library sync appear here."))
                        } else {
                            ContentUnavailableView("No Songs", systemImage: "music.note")
                        }
                    } else {
                        DeckTrackRows(deck: deck, tracks: tracks, library: library)
                    }
                }
                .listRowBackground(Color.rowBackgroundBase)
            }
            .basePalette()
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await refresh() }
            .deckLetterIndex(letterEntries, shown: query.isEmpty) { id in
                proxy.scrollTo(id, anchor: .top)
            }
        }
        .deckBrowseHeader("Songs") {
            VStack(alignment: .leading, spacing: 4) {
                songActions(tracks)
                if deck.syncLink.connected {
                    Text("Play All is available over Wi-Fi.")
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 20)
                } else if tracks.count > DeckSession.queueLimit {
                    Text("Play All queues the first \(DeckSession.queueLimit) songs.")
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 20)
                }
                DeckBrowseSearch(text: $search, prompt: "Search songs")
            }
        }
        .modifier(DeckLibrarySettingsButton())
    }

    private func songLetterEntries(for tracks: [DeckLibrary.Track]) -> [(letter: String, id: String)] {
        guard !showsRecent, tracks.count >= 30 else { return [] }
        return DeckLetterIndex.entries(for: tracks) { track in
            let source: String
            switch sort {
            case .title, .recentlyAdded: source = track.t
            case .artist: source = track.a
            case .album: source = library.albums.indices.contains(track.al) ? library.albums[track.al].title : track.t
            }
            return (DeckLibrary.letterGroup(for: source), track.id)
        }
    }

    @ViewBuilder private func songActions(_ tracks: [DeckLibrary.Track]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { actionButtons(tracks) }
            VStack(alignment: .leading, spacing: 4) { actionButtons(tracks) }
        }
        .padding(.horizontal, 20)
    }

    @ViewBuilder private func actionButtons(_ tracks: [DeckLibrary.Track]) -> some View {
        Button("Play All", systemImage: "play.fill") {
            guard deck.online else { return }
            Task { await deck.playSongs(tracks) }
        }
        .buttonStyle(.glass)
        .disabled(!deck.online || tracks.isEmpty)
        Toggle("Recently Added", systemImage: "clock", isOn: $showsRecent)
            .toggleStyle(.button)
            .tint(showsRecent ? deckAccent : .primary)
        DeckSortMenu(title: "Sort Songs", selection: showsRecent ? $recentSort : $sort)
    }
}

private struct DeckGenresView: View {
    let deck: DeckSession
    let library: DeckLibrary
    @Binding var search: String

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let genres = library.genres.filter { query.isEmpty || $0.name.localizedStandardContains(query) }
        List {
            Group {
                if genres.isEmpty {
                    if query.isEmpty {
                        ContentUnavailableView("No Genres", systemImage: "guitars",
                                               description: Text("Add genre tags to your music to browse it here."))
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                } else {
                    ForEach(genres) { genre in
                        DeckLibraryLink(route: DeckLibraryRoute.genre(genre.id), showsDisclosure: true) {
                            let albums = genre.albums.count == 1 ? "1 album" : "\(genre.albums.count) albums"
                            let songs = genre.songCount == 1 ? "1 song" : "\(genre.songCount) songs"
                            HStack(spacing: 12) {
                                if let index = genre.albums.first(where: { library.albums[$0].art == true }) ?? genre.albums.first {
                                    DeckAlbumArtwork(deck: deck, album: library.albums[index], points: 44,
                                                     pixels: DeckLibraryCache.thumbnailSize)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(genre.name).font(.body.weight(.medium))
                                    Text("\(albums) · \(songs)")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .listRowBackground(Color.rowBackgroundBase)
        }
        .basePalette()
        .scrollDismissesKeyboard(.interactively)
        .deckBrowseHeader("Genres") {
            DeckBrowseSearch(text: $search, prompt: "Search genres")
        }
        .modifier(DeckLibrarySettingsButton())
    }
}

struct DeckBrowseSearch: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .focused($focused)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit { focused = false }
            if !text.isEmpty {
                Button("Clear Search", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(.fill.tertiary, in: .rect(cornerRadius: 12))
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
        .background(Color.groupedBackgroundBase)
    }
}

extension View {
    func deckBrowseHeader<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        deckBrowseHeader(title, trailing: { EmptyView() }, content: content)
    }

    func deckBrowseHeader<Trailing: View, Content: View>(
        _ title: String,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let headerContent = content()
        let trailingContent = trailing()
        return safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text(title)
                        .font(.largeTitle.bold())
                        .lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    trailingContent
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                headerContent
            }
            .background(Color.groupedBackgroundBase)
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }

    func deckBrowsePlayHeader(_ title: String, summary: String, deck: DeckSession, tracks: [DeckLibrary.Track]) -> some View {
        deckBrowsePlayHeader(title, summary: summary, deck: deck, tracks: tracks) { EmptyView() }
    }

    func deckBrowsePlayHeader<Extra: View>(_ title: String, summary: String, deck: DeckSession,
                                            tracks: [DeckLibrary.Track],
                                            onPlay: (() async -> Void)? = nil,
                                            @ViewBuilder extra: () -> Extra) -> some View {
        let extraContent = extra()
        return deckBrowseHeader(title) {
            VStack(spacing: 0) {
                if !tracks.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(summary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        // the search field's width: capped and left-aligned, Play alone stopped short of it
                        DeckPlayButtons(deck: deck, tracks: tracks, showsQueueMenu: true, onPlay: onPlay)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                }
                extraContent
            }
        }
    }
}

private struct DeckAlbumLink: View {
    let deck: DeckSession
    let library: DeckLibrary
    let index: Int
    var showsArtist = true
    var showsYear = false
    var tile = false
    var showsDisclosure = false
    @Environment(\.embeddedDeckLibrary) private var embeddedDeckLibrary

    var body: some View {
        let album = library.albums[index]
        let subtitle = [
            showsYear || !showsArtist ? album.year.flatMap { $0 > 0 ? String($0) : nil } : nil,
            showsArtist ? DeckLibrary.artistDisplayName(album.artist) : nil
        ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        DeckLibraryLink(route: DeckLibraryRoute.album(album.id)) {
            if tile {
                VStack(alignment: .leading, spacing: 8) {
                    DeckLibraryArtwork(deck: deck, path: album.artworkPath, points: nil,
                                       pixels: DeckLibraryCache.thumbnailSize)
                    titles(album.title, subtitle: subtitle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            } else {
                HStack(spacing: 12) {
                    DeckAlbumArtwork(deck: deck, album: album, points: 44, pixels: DeckLibraryCache.thumbnailSize)
                    titles(album.title, subtitle: subtitle)
                    Spacer(minLength: 0)
                    if showsDisclosure || embeddedDeckLibrary != nil {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.vertical, showsDisclosure || embeddedDeckLibrary != nil ? 4 : 0)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
        }
        .buttonStyle(.plain)
    }

    private func titles(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.body.weight(.medium)).lineLimit(2)
            if !subtitle.isEmpty {
                Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

private struct DeckAlbumPage: View {
    let deck: DeckSession
    let library: DeckLibrary
    let index: Int
    let navigation: DeckLibraryNavigation
    @Environment(\.deckAccent) private var deckAccent
    @Environment(\.embeddedDeckLibrary) private var embeddedDeckLibrary

    var body: some View {
        let album = library.albums[index]
        let artistName = DeckLibrary.artistDisplayName(album.artist)
        let tracks = library.tracks.filter { $0.al == index }
        let discs = Dictionary(grouping: tracks.indices) { max(1, tracks[$0].d) }
        let metadata = [album.genre, album.year.flatMap { $0 > 0 ? String($0) : nil }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        List {
            VStack(spacing: 12) {
                DeckAlbumArtwork(deck: deck, album: album, points: 228, pixels: 384)
                    .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
                    .padding(.bottom, 4)
                VStack(spacing: 4) {
                    Text(album.title)
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    if !artistName.isEmpty {
                        Button {
                            if let artistID = library.artistID(forAlbumIndex: index) {
                                navigation.path.append(.artist(artistID))
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(artistName)
                                    .foregroundStyle(deckAccent)
                                    .multilineTextAlignment(.center)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                            }
                            .font(.subheadline)
                        }
                        .buttonStyle(.plain)
                    }
                    if !metadata.isEmpty {
                        Text(metadata).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.center)
                if let first = tracks.first {
                    DeckPlayButtons(deck: deck, tracks: tracks, playDisabled: !deck.canPlay(first),
                                    showsQueueMenu: true) {
                        await deck.playAlbum(album, tracks: tracks, startingAt: 0)
                    }
                    .frame(maxWidth: 306)
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            if discs.count > 1 {
                ForEach(discs.keys.sorted(), id: \.self) { disc in
                    Section("Disc \(disc)") {
                        DeckTrackRows(deck: deck, tracks: tracks, library: library, album: album,
                                      indices: discs[disc])
                    }
                    .listRowBackground(Color.rowBackgroundBase)
                }
            } else if !tracks.isEmpty {
                Section("Tracks") {
                    DeckTrackRows(deck: deck, tracks: tracks, library: library, album: album)
                }
                .listRowBackground(Color.rowBackgroundBase)
            }
            if !tracks.isEmpty {
                Text(DeckLibrary.durationSummary(for: tracks))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .basePalette()
        .contentMargins(.top, 8, for: .scrollContent)
        .listSectionSpacing(.compact)
        .navigationTitle(embeddedDeckLibrary == nil ? "Album" : "")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(DeckLibrarySettingsButton())
    }
}

private struct DeckArtistAlbumsView: View {
    let deck: DeckSession
    let library: DeckLibrary
    let artist: DeckLibrary.Artist
    @Environment(\.deckAccent) private var deckAccent

    var body: some View {
        let songs = library.tracks(forArtist: artist)
        let preview = Array(songs.prefix(10))
        let also = library.alsoAppearsOn(artist)
        List {
            VStack(spacing: 10) {
                if let index = artist.albumIndices.first(where: { library.albums[$0].art == true })
                    ?? artist.albumIndices.first(where: { library.albums[$0].art != false })
                    ?? artist.albumIndices.first {
                    DeckAlbumArtwork(deck: deck, album: library.albums[index], points: 112, pixels: 192)
                        .clipShape(.circle)
                        .shadow(color: .black.opacity(0.16), radius: 12, y: 6)
                }
                Text(artist.name)
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(songs.isEmpty ? artist.albumCount : "\(artist.albumCount) · \(DeckLibrary.durationSummary(for: songs))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if !songs.isEmpty {
                    DeckPlayButtons(deck: deck, tracks: songs, showsQueueMenu: true,
                                    onPlay: { await deck.playArtist(artist, tracks: songs, library: library) })
                        .frame(maxWidth: 306)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            Section(artist.albumCount) {
                ForEach(artist.albumIndices, id: \.self) { index in
                    DeckAlbumLink(deck: deck, library: library, index: index, showsArtist: false)
                }
            }
            .listRowBackground(Color.rowBackgroundBase)
            if !preview.isEmpty {
                Section {
                    DeckTrackRows(deck: deck, tracks: songs, library: library, indices: Array(preview.indices), artist: true)
                } header: {
                    HStack {
                        Text("Songs")
                        Spacer()
                        if songs.count > preview.count {
                            DeckLibraryLink(route: .artistSongs(artist.id)) {
                                Text("See All")
                                    .font(.subheadline)
                                    .textCase(nil)
                                    .foregroundStyle(deckAccent)
                            }
                        }
                    }
                }
                .listRowBackground(Color.rowBackgroundBase)
            }
            if !also.isEmpty {
                Section("Also Appears On") {
                    ForEach(also, id: \.self) { index in
                        DeckAlbumLink(deck: deck, library: library, index: index)
                    }
                }
                .listRowBackground(Color.rowBackgroundBase)
            }
        }
        .basePalette()
        .contentMargins(.top, 8, for: .scrollContent)
        .listSectionSpacing(.compact)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(DeckLibrarySettingsButton())
    }
}

private struct DeckArtistSongsView: View {
    let deck: DeckSession
    let library: DeckLibrary
    let artist: DeckLibrary.Artist
    @Binding var search: String

    var body: some View {
        let songs = library.tracks(forArtist: artist)
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = songs.filter {
            query.isEmpty || $0.t.localizedStandardContains(query) || $0.a.localizedStandardContains(query)
        }
        List {
            Group {
                if matches.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    DeckTrackRows(deck: deck, tracks: matches, library: library, artist: true)
                }
            }
            .listRowBackground(Color.rowBackgroundBase)
        }
        .basePalette()
        .scrollDismissesKeyboard(.interactively)
        .deckBrowsePlayHeader(artist.name, summary: DeckLibrary.durationSummary(for: songs), deck: deck, tracks: songs,
                              onPlay: { await deck.playArtist(artist, tracks: songs, library: library) }) {
            if !songs.isEmpty {
                DeckBrowseSearch(text: $search, prompt: "Search songs")
            }
        }
        .modifier(DeckLibrarySettingsButton())
    }
}

private struct DeckGenreAlbumsView: View {
    let deck: DeckSession
    let library: DeckLibrary
    let genre: DeckLibrary.Genre
    @Binding var search: String

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matchingAlbums = genre.albums.filter { index in
            query.isEmpty
                || library.albums[index].title.localizedStandardContains(query)
                || library.albums[index].artist.localizedStandardContains(query)
        }
        let songs = genre.albums.flatMap { albumIndex in
            library.tracks.filter { $0.al == albumIndex }
        }
        let albumWord = genre.albums.count == 1 ? "1 album" : "\(genre.albums.count) albums"
        List {
            Group {
                if matchingAlbums.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    ForEach(matchingAlbums, id: \.self) { index in
                        DeckAlbumLink(deck: deck, library: library, index: index)
                    }
                }
            }
            .listRowBackground(Color.rowBackgroundBase)
        }
        .basePalette()
        .scrollDismissesKeyboard(.interactively)
        .deckBrowsePlayHeader(genre.name, summary: "\(albumWord) · \(DeckLibrary.durationSummary(for: songs))",
                              deck: deck, tracks: songs) {
            if genre.albums.count > 1 {
                DeckBrowseSearch(text: $search, prompt: "Search albums")
            }
        }
        .modifier(DeckLibrarySettingsButton())
    }
}

private struct DeckAlbumArtwork: View {
    let deck: DeckSession
    let album: DeckLibrary.Album
    let points: CGFloat
    let pixels: Int
    var body: some View {
        DeckLibraryArtwork(deck: deck, path: album.artworkPath, points: points, pixels: pixels)
    }
}

struct DeckLibraryArtwork: View {
    private static let memoryCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 180
        return cache
    }()

    let deck: DeckSession
    let path: String?
    var fallback: String? = nil
    let points: CGFloat?
    let pixels: Int
    @State private var image: UIImage?

    private struct LoadKey: Equatable {
        let link: Q2Link?
        let online: Bool
        let path: String?
        let fallback: String?
        let pixels: Int
    }

    var body: some View {
        let key = LoadKey(link: deck.savedLink, online: deck.online, path: path, fallback: fallback, pixels: pixels)
        DeckCover(image: image ?? memoryImage(), radius: (points ?? 60) < 60 ? 8 : 16)
            .frame(width: points, height: points)
            .task(id: key) {
                await load()
            }
    }

    private func memoryKey(_ route: String, size: Int, link: Q2Link) -> NSString {
        "\(link.key)|\(size)|\(route)" as NSString
    }

    private func candidateSizes() -> [Int] {
        var sizes: [Int] = []
        for size in [pixels, DeckLibraryCache.thumbnailSize, 96] where !sizes.contains(size) {
            sizes.append(size)
        }
        return sizes
    }

    private func memoryImage() -> UIImage? {
        guard let link = deck.savedLink, let path else { return nil }
        for route in [path, fallback].compactMap({ $0 }) {
            for size in candidateSizes() {
                if let hit = Self.memoryCache.object(forKey: memoryKey(route, size: size, link: link)) {
                    return hit
                }
            }
        }
        return nil
    }

    private func load() async {
        image = memoryImage()
        guard let link = deck.savedLink, let path else { return }
        let client = deck.online ? deck.client : nil
        func cached(_ route: String, size: Int) -> UIImage? {
            if let hit = Self.memoryCache.object(forKey: memoryKey(route, size: size, link: link)) {
                return hit
            }
            guard let data = DeckLibraryCache.cover(route, size: size, for: link, offline: client == nil),
                  let cover = UIImage(data: data) else { return nil }
            Self.memoryCache.setObject(cover, forKey: memoryKey(route, size: size, link: link))
            return cover
        }
        for route in [path, fallback].compactMap({ $0 }) {
            if let cover = cached(route, size: pixels) {
                image = cover
                return
            }
        }
        for route in [path, fallback].compactMap({ $0 }) {
            for size in candidateSizes() where size != pixels {
                if let legacy = cached(route, size: size) {
                    image = legacy
                    if size >= pixels { return }
                    break
                }
            }
            if image != nil { break }
        }
        guard let client else { return }
        for route in [path, image == nil ? fallback : nil].compactMap({ $0 }) {
            guard !Task.isCancelled else { return }
            if let data = try? await client.artwork(route, size: pixels), let cover = UIImage(data: data),
               !Task.isCancelled, deck.savedLink == link {
                Self.memoryCache.setObject(cover, forKey: memoryKey(route, size: pixels, link: link))
                DeckLibraryCache.saveCover(data, path: route, size: pixels, for: link)
                image = cover
                return
            }
        }
    }
}

private struct DeckSongRow: View {
    let deck: DeckSession
    let track: DeckLibrary.Track
    let library: DeckLibrary

    var body: some View {
        let album = library.albums.indices.contains(track.al) ? library.albums[track.al] : nil
        let fallback = album?.artworkPath
        HStack(spacing: 12) {
            DeckLibraryArtwork(deck: deck, path: "/api/art/track/\(track.id)", fallback: fallback, points: 44,
                               pixels: DeckLibraryCache.thumbnailSize)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.t).font(.body.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                if !track.a.isEmpty {
                    Text(track.a).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct DeckArtistsView: View {
    let deck: DeckSession
    let library: DeckLibrary
    @Binding var search: String

    var body: some View {
        let query = DeckLibrary.artistKey(search)
        let artists = library.artists.filter { query.isEmpty || DeckLibrary.artistKey($0.name).contains(query) }
        let letterEntries = artists.count >= 20 ? DeckLetterIndex.entries(for: artists) {
            (DeckLibrary.letterGroup(for: $0.name, ignoreLeadingThe: false), $0.id)
        } : []
        Group {
            if artists.isEmpty {
                if query.isEmpty {
                    ContentUnavailableView("No Artists", systemImage: "person.2")
                } else {
                    ContentUnavailableView.search(text: search)
                }
            } else {
                ScrollViewReader { proxy in
                    List(artists) { artist in
                        DeckLibraryLink(route: DeckLibraryRoute.artist(artist.id), showsDisclosure: true) {
                            HStack(spacing: 12) {
                                if let index = artist.albumIndices.first(where: { library.albums[$0].art == true })
                                    ?? artist.albumIndices.first(where: { library.albums[$0].art != false })
                                    ?? artist.albumIndices.first {
                                    DeckAlbumArtwork(deck: deck, album: library.albums[index], points: 44,
                                                     pixels: DeckLibraryCache.thumbnailSize)
                                        .clipShape(.circle)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(artist.name).font(.body.weight(.medium)).lineLimit(2)
                                    Text(artist.albumCount).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                        .id(artist.id)
                        .listRowBackground(Color.rowBackgroundBase)
                    }
                    .basePalette()
                    .scrollDismissesKeyboard(.interactively)
                    .deckLetterIndex(letterEntries, shown: query.isEmpty) { id in
                        proxy.scrollTo(id, anchor: .top)
                    }
                }
            }
        }
        .deckBrowseHeader("Artists") {
            DeckBrowseSearch(text: $search, prompt: "Search artists")
        }
        .modifier(DeckLibrarySettingsButton())
    }
}

private struct DeckFoldersView: View {
    let deck: DeckSession
    let library: DeckLibrary
    let title: String
    let path: String
    @Binding var search: String
    @Environment(\.deckAccent) private var deckAccent
    @State private var folder: DeckFolder?
    @State private var error: String?

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let tracks = resolvedTracks(folder?.tracks ?? [], in: library)
        let dirs = (folder?.dirs ?? []).filter { query.isEmpty || $0.name.localizedStandardContains(query) }
        let matchingTracks = tracks.filter {
            query.isEmpty || $0.t.localizedStandardContains(query) || $0.a.localizedStandardContains(query)
        }
        List {
            Group {
                if folder != nil {
                    if !dirs.isEmpty {
                        Section(matchingTracks.isEmpty ? "" : "Folders") {
                            ForEach(dirs) { directory in
                                DeckLibraryLink(route: DeckLibraryRoute.folder(title: directory.name, path: directory.path),
                                                showsDisclosure: true) {
                                    HStack(spacing: 12) {
                                        if let art = directory.art {
                                            DeckLibraryArtwork(deck: deck, path: art, points: 44,
                                                               pixels: DeckLibraryCache.thumbnailSize)
                                        } else {
                                            Image(systemName: "folder.fill")
                                                .font(.title3)
                                                .foregroundStyle(deckAccent)
                                                .frame(width: 44, height: 44)
                                                .background(.fill.tertiary, in: .rect(cornerRadius: 8))
                                        }
                                        Text(directory.name)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                    }
                                    .accessibilityElement(children: .combine)
                                }
                            }
                        }
                    }
                    if !matchingTracks.isEmpty {
                        Section("Songs") {
                            DeckTrackRows(deck: deck, tracks: matchingTracks, library: library, folder: true)
                        }
                    }
                    if dirs.isEmpty, matchingTracks.isEmpty, !query.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                } else if let error { Text(error) }
                else { ProgressView() }
            }
            .listRowBackground(Color.rowBackgroundBase)
        }
        .basePalette()
        .scrollDismissesKeyboard(.interactively)
        .deckBrowsePlayHeader(title, summary: DeckLibrary.durationSummary(for: tracks), deck: deck, tracks: tracks,
                              onPlay: { await deck.playFolder(tracks, startingAt: 0) }) {
            if let folder, (folder.dirs?.isEmpty == false || !tracks.isEmpty) {
                DeckBrowseSearch(text: $search, prompt: "Search folder")
            }
        }
        .modifier(DeckLibrarySettingsButton())
        .task(id: "\(deck.online)|\(path)") {
            guard deck.online, let client = deck.client else {
                folder = library.offlineFolder(at: path)
                error = nil
                return
            }
            do {
                folder = try await client.folder(path)
                error = nil
            } catch is CancellationError {
            } catch {
                folder = library.offlineFolder(at: path)
                self.error = nil
            }
        }
    }
}

private struct DeckPlaylistsView: View {
    let deck: DeckSession
    let library: DeckLibrary
    @State private var playlists: [DeckPlaylists.Playlist]?
    @State private var error: String?
    @Binding var search: String

    var body: some View {
        List {
            Group {
                if let playlists {
                    let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
                    let matches = playlists.filter { query.isEmpty || $0.name.localizedStandardContains(query) }
                    ForEach(matches) { playlist in
                        DeckLibraryLink(route: DeckLibraryRoute.playlist(id: playlist.id, name: playlist.name),
                                        showsDisclosure: true) {
                            DeckRow(title: playlist.name, subtitle: "\(playlist.count) tracks", icon: "music.note.list")
                        }
                    }
                    if playlists.isEmpty { Text("No playlists on the Q2") }
                    else if matches.isEmpty { ContentUnavailableView.search(text: query) }
                    if deck.syncLink.connected {
                        Text("Saved on Wi-Fi. New mixes need Wi-Fi; saved mixes are here as playlists.")
                            .font(.footnote).foregroundStyle(.secondary)
                            .listRowBackground(Color.clear)
                    }
                } else if let error { Text(error) }
                else { ProgressView() }
            }
            .listRowBackground(Color.rowBackgroundBase)
        }
        .basePalette()
        .scrollDismissesKeyboard(.interactively)
        .deckBrowseHeader("Playlists") {
            DeckBrowseSearch(text: $search, prompt: "Search playlists")
        }
        .modifier(DeckLibrarySettingsButton())
        .task {
            guard let client = deck.client else {
                // over SyncLink: the ones saved on Wi-Fi (#14)
                guard let link = deck.savedLink else { return }
                playlists = DeckLibraryCache.playlists(for: link).map { .init(id: $0.id, name: $0.name, count: $0.count) }
                return
            }
            do { playlists = try await client.playlists().playlists ?? [] }
            catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}

private struct DeckPlaylistTracks: View {
    let deck: DeckSession
    let library: DeckLibrary
    let id: String
    let name: String
    @Binding var search: String
    @State private var tracks: [DeckLibrary.Track]?
    @State private var error: String?

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = (tracks ?? []).filter {
            query.isEmpty || $0.t.localizedStandardContains(query) || $0.a.localizedStandardContains(query)
        }
        List {
            Group {
                if let tracks {
                    if tracks.isEmpty {
                        ContentUnavailableView("Nothing to Play", systemImage: "music.note.list",
                                               description: Text("None of this playlist's songs are in the library."))
                    } else if matches.isEmpty {
                        ContentUnavailableView.search(text: query)
                    } else {
                        Section("Songs") {
                            DeckTrackRows(deck: deck, tracks: matches, library: library, playlist: query.isEmpty)
                        }
                    }
                } else if let error { Text(error) }
                else { ProgressView() }
            }
            .listRowBackground(Color.rowBackgroundBase)
        }
        .basePalette()
        .scrollDismissesKeyboard(.interactively)
        .deckBrowsePlayHeader(name, summary: DeckLibrary.durationSummary(for: tracks ?? []), deck: deck, tracks: tracks ?? [],
                              onPlay: { await deck.playPlaylistSong(tracks ?? [], startingAt: 0, library: library) }) {
            if let tracks, !tracks.isEmpty {
                DeckBrowseSearch(text: $search, prompt: "Search songs")
            }
        }
        .modifier(DeckLibrarySettingsButton())
        .task {
            guard let client = deck.client else {
                // over SyncLink: the songs saved on Wi-Fi (#14)
                guard let link = deck.savedLink else { return }
                if let ids = DeckLibraryCache.playlists(for: link).first(where: { $0.id == id })?.tracks {
                    tracks = resolvedTracks(ids, in: library)
                } else {
                    error = "This playlist's songs are saved the next time Deck is open on Wi-Fi."
                }
                return
            }
            do { tracks = resolvedTracks(try await client.playlist(id), in: library) }
            catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}

private func resolvedTracks(_ ids: [String], in library: DeckLibrary) -> [DeckLibrary.Track] {
    let tracks = Dictionary(library.tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    return ids.compactMap { tracks[$0] }
}

private struct DeckTrackRows: View {
    let deck: DeckSession
    let tracks: [DeckLibrary.Track]
    let library: DeckLibrary
    var album: DeckLibrary.Album? = nil
    var indices: [Int]? = nil
    /// tracks are one folder's songs (Library → Folders): a press plays the folder
    var folder = false
    /// tracks are one artist's songs (their page): a press plays the artist's, over SyncLink its album
    var artist = false
    /// tracks are a whole playlist, in order: a press plays the playlist, over SyncLink the Q2's
    var playlist = false
    @Environment(\.deckAccent) private var deckAccent

    var body: some View {
        ForEach(indices ?? Array(tracks.indices), id: \.self) { index in
            let track = tracks[index]
            let albumID = library.albums.indices.contains(track.al) ? library.albums[track.al].id : nil
            let artistID = library.artistID(forAlbumIndex: track.al)
            if let album {
                HStack(spacing: 8) {
                    playRow(track, at: index, albumID: albumID, artistID: artistID) {
                        albumRow(track, number: track.n > 0 ? track.n : index + 1, albumArtist: album.artist)
                    }
                    .buttonStyle(.plain)
                    DeckQueueInsertMenu(deck: deck, tracks: [track.id],
                                        title: "More for \(track.t)", playTrack: true,
                                        albumID: nil, artistID: artistID)
                        .buttonStyle(.borderless)
                        .font(.footnote.weight(.semibold))
                        .tint(.secondary)
                }
            } else {
                playRow(track, at: index, albumID: albumID, artistID: artistID) {
                    DeckSongRow(deck: deck, track: track, library: library)
                }
            }
        }
    }

    private func playRow<Label: View>(_ track: DeckLibrary.Track, at index: Int,
                                      albumID: String?, artistID: String?,
                                      @ViewBuilder label: () -> Label) -> some View {
        Button {
            Task {
                if let album {
                    await deck.playAlbum(album, tracks: tracks, startingAt: index)
                } else if folder {
                    await deck.playFolder(tracks, startingAt: index)
                } else if artist {
                    await deck.playArtistSong(tracks, startingAt: index, library: library)
                } else if playlist {
                    await deck.playPlaylistSong(tracks, startingAt: index, library: library)
                } else {
                    await deck.playSongs(tracks, startingAt: index)
                }
            }
        } label: {
            label().contentShape(Rectangle())
        }
        .disabled(!deck.canPlay(track))
        .deckQueueActions(deck: deck, tracks: [track.id], albumID: album == nil ? albumID : nil, artistID: artistID)
    }

    private func albumRow(_ track: DeckLibrary.Track, number: Int, albumArtist: String) -> some View {
        let current = deck.track?.id == track.id
        let seconds = (track.ms ?? 0) / 1000
        return HStack(spacing: 12) {
            Group {
                if current { Image(systemName: "speaker.wave.2.fill") }
                else { Text("\(number)") }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(current ? deckAccent : Color.secondary)
            .frame(minWidth: 24, alignment: .leading)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.t)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                if !track.a.isEmpty, track.a != albumArtist {
                    Text(track.a).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if seconds > 0 {
                Text("\(seconds / 60):\(String(format: "%02d", seconds % 60))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

private extension View {
    func deckQueueActions(deck: DeckSession, tracks: [String], albumID: String? = nil, artistID: String? = nil) -> some View {
        modifier(DeckQueueActions(deck: deck, tracks: tracks, albumID: albumID, artistID: artistID))
    }
}

private struct DeckQueueActions: ViewModifier {
    let deck: DeckSession
    let tracks: [String]
    var albumID: String? = nil
    var artistID: String? = nil
    @Environment(\.deckNavigation) private var deckNavigation
    @State private var sending = false
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .contextMenu {
                if !tracks.isEmpty {
                    Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { insert("next") }
                        .disabled(!deck.online || sending)
                    Button("Add to Queue", systemImage: "text.badge.plus") { insert("end") }
                        .disabled(!deck.online || sending)
                }
                if let deckNavigation, (albumID != nil || artistID != nil) {
                    Divider()
                    if let albumID {
                        Button("Go to Album", systemImage: "square.stack") { deckNavigation.path.append(.album(albumID)) }
                    }
                    if let artistID {
                        Button("Go to Artist", systemImage: "person") { deckNavigation.path.append(.artist(artistID)) }
                    }
                }
            }
            .alert("Queue", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
    }

    private func insert(_ destination: String) {
        sendDeckQueueInsertion(deck: deck, tracks: tracks, destination: destination, sending: $sending, error: $error)
    }
}

private struct DeckQueueInsertMenu: View {
    let deck: DeckSession
    let tracks: [String]
    var title = "Queue Options"
    var playTrack = false
    var albumID: String? = nil
    var artistID: String? = nil
    @Environment(\.deckNavigation) private var deckNavigation
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        // Over SyncLink (or with Deck away) the queue is Deck's alone, but going to the album or artist
        // reads the saved library: the menu still opens, and says what needs Wi-Fi (#13).
        let online = deck.online
        Menu {
            if online {
                if playTrack {
                    Button("Play", systemImage: "play.fill") {
                        Task { await deck.send(DeckCommand(op: "play", tracks: tracks)) }
                    }
                }
                Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { insert("next") }
                Button("Add to Queue", systemImage: "text.badge.plus") { insert("end") }
            }
            if let deckNavigation, (albumID != nil || artistID != nil) {
                if online { Divider() }
                if let albumID {
                    Button("Go to Album", systemImage: "square.stack") { deckNavigation.path.append(.album(albumID)) }
                }
                if let artistID {
                    Button("Go to Artist", systemImage: "person") { deckNavigation.path.append(.artist(artistID)) }
                }
            }
            if !online {
                Section {
                    Button("Play Next and Add to Queue need Deck on Wi-Fi", systemImage: "wifi") {}
                        .disabled(true)
                }
            }
        } label: {
            Label(title, systemImage: "ellipsis")
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(sending)
        .alert("Queue", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func insert(_ destination: String) {
        sendDeckQueueInsertion(deck: deck, tracks: tracks, destination: destination, sending: $sending, error: $error)
    }
}

private struct DeckPlayButtons: View {
    let deck: DeckSession
    let tracks: [DeckLibrary.Track]
    var playDisabled: Bool? = nil
    var showsQueueMenu = false
    var onPlay: (() async -> Void)? = nil
    @Environment(\.deckAccent) private var deckAccent

    var body: some View {
        HStack(spacing: 8) {
            action("Play", icon: "play.fill", tint: deckAccent.opacity(0.35)) {
                if let onPlay {
                    await onPlay()
                } else {
                    await deck.playSongs(tracks)
                }
            }
            .disabled(playDisabled ?? !(tracks.first.map(deck.canPlay) ?? false))
            if !deck.syncLink.connected {
                action("Shuffle", icon: "shuffle") {
                    let ids = tracks.map(\.id).shuffled()
                    await deck.send(DeckCommand(op: "play", tracks: Array(ids.prefix(DeckSession.queueLimit)), start: 0))
                }
                .disabled(!deck.online || tracks.isEmpty)
                if showsQueueMenu {
                    DeckQueueInsertMenu(deck: deck, tracks: tracks.map(\.id))
                        .buttonStyle(.plain)
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular, in: .circle)
                        .disabled(!deck.online || tracks.isEmpty)
                }
            }
        }
        .foregroundStyle(.primary)
    }

    private func action(_ title: String, icon: String, tint: Color? = nil, operation: @escaping () async -> Void) -> some View {
        Button {
            Task { await operation() }
        } label: {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.glassCapsule(tint: tint))
    }
}

extension View {
    /// The alphabetical index on a list's trailing edge, there while the list scrolls or a finger is on
    /// it and gone 1.5 s after, as iOS's own lists do (#9): hidden, it takes no width and no touch, so
    /// the rows keep the whole width.
    func deckLetterIndex<ID: Hashable>(_ entries: [(letter: String, id: ID)], shown: Bool, top: CGFloat = 0,
                                       bottom: CGFloat = 0, select: @escaping (ID) -> Void) -> some View {
        modifier(DeckLetterIndexOverlay(entries: entries, shown: shown, top: top, bottom: bottom, select: select))
    }
}

private struct DeckLetterIndexOverlay<ID: Hashable>: ViewModifier {
    let entries: [(letter: String, id: ID)]
    let shown: Bool
    let top: CGFloat
    let bottom: CGFloat
    let select: (ID) -> Void
    @State private var scrolling = false
    @State private var scrubbing = false
    @State private var hide: Task<Void, Never>?

    func body(content: Content) -> some View {
        let visible = scrolling || scrubbing
        content
            .onScrollPhaseChange { _, phase in
                if phase.isScrolling {
                    hide?.cancel()
                    scrolling = true
                } else {
                    hideSoon()
                }
            }
            .overlay(alignment: .trailing) {
                if shown {
                    DeckLetterIndex(entries: entries, select: select) { down in
                        scrubbing = down
                        if !down { hideSoon() }
                    }
                    .padding(.top, top)
                    .padding(.bottom, bottom)
                    .opacity(visible ? 1 : 0)
                    .allowsHitTesting(visible)
                    .animation(.easeOut(duration: visible ? 0.15 : 0.35), value: visible)
                }
            }
    }

    private func hideSoon() {
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { scrolling = false }
        }
    }
}

private struct DeckLetterIndex<ID: Hashable>: View {
    let entries: [(letter: String, id: ID)]
    let select: (ID) -> Void
    /// a finger on the bar (true) and off it (false)
    var scrubbing: (Bool) -> Void = { _ in }
    @Environment(\.deckAccent) private var deckAccent
    @State private var activeLetter: String?

    static func entries<Element>(for items: [Element], keyAndID: (Element) -> (String, ID)) -> [(letter: String, id: ID)] {
        var seen = Set<String>()
        var result: [(String, ID)] = []
        for item in items {
            let (letter, id) = keyAndID(item)
            if seen.insert(letter).inserted {
                result.append((letter, id))
            }
        }
        return result
    }

    var body: some View {
        if entries.count >= 4 {
            GeometryReader { proxy in
                if proxy.size.height >= 220 {
                    let rowHeight = max(12, min(17, (proxy.size.height - 12) / CGFloat(entries.count)))
                    VStack(spacing: 0) {
                        ForEach(entries, id: \.letter) { entry in
                            Text(entry.letter)
                                .font(.caption2.weight(activeLetter == entry.letter ? .bold : .semibold))
                                .foregroundStyle(activeLetter == entry.letter ? deckAccent : .secondary)
                                .frame(width: 22, height: rowHeight)
                        }
                    }
                    .padding(.vertical, 6)
                    .background(activeLetter != nil ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(.clear), in: .capsule)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let step = max(1, rowHeight * CGFloat(entries.count))
                            let y = max(0, min(step - 1, value.location.y - 6))
                            let index = min(entries.count - 1, max(0, Int(y / rowHeight)))
                            let entry = entries[index]
                            if activeLetter != entry.letter {
                                if activeLetter == nil { scrubbing(true) }
                                activeLetter = entry.letter
                                select(entry.id)
                            }
                        }
                        .onEnded { _ in
                            activeLetter = nil
                            scrubbing(false)
                        })
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                }
            }
            .frame(width: 26)
            .frame(maxHeight: 460)
            .padding(.trailing, 2)
            .sensoryFeedback(.selection, trigger: activeLetter)
            .accessibilityHidden(true)
        }
    }
}

@MainActor private func sendDeckQueueInsertion(deck: DeckSession, tracks: [String], destination: String,
                                               sending: Binding<Bool>, error message: Binding<String?>) {
    guard !sending.wrappedValue, deck.online, let client = deck.client else { return }
    sending.wrappedValue = true
    Task {
        defer { sending.wrappedValue = false }
        do {
            try await client.command(DeckCommand(op: "insert", tracks: Array(tracks.prefix(5_000)), destination: destination))
        } catch is CancellationError {
        } catch { message.wrappedValue = error.localizedDescription }
    }
}

struct DeckRow: View {
    let title: String
    let subtitle: String
    let icon: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                if !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
            }
        } icon: { Image(systemName: icon).foregroundStyle(.secondary) }
    }
}

/// Chips left to right, onto the next row when the next one doesn't fit, never squeezed.
private struct DeckChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: rows.map(\.width).max() ?? 0,
                      height: rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let gap = rows[rows.count - 1].indices.isEmpty ? 0 : spacing
            rows[rows.count - 1].indices.append(index)
            rows[rows.count - 1].width += gap + size.width
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}

/// Bluetooth is on but no library is saved yet: it comes from Deck over Wi-Fi, once, while Bluetooth stays on.
struct DeckNoSavedLibrary: View {
    let deck: DeckSession
    let loading: Bool
    let error: String?
    let connect: (() -> Void)?
    let retry: () -> Void
    @Environment(\.deckAccent) private var deckAccent

    private var wifiStatus: (text: String, color: Color) {
        if loading { return ("Loading…", .secondary) }
        if error != nil { return ("Can't reach", .orange) }
        return deck.link == nil ? ("Not set up", .orange) : ("Ready", .green)
    }

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 10) {
                Image(systemName: "opticaldisc")
                    .font(.system(size: 44))
                    .foregroundStyle(deckAccent)
                    .accessibilityHidden(true)
                Text("Library Not Saved Yet").font(.title2.bold())
                Text("Bluetooth plays and controls the Q2, but its library comes from Deck over Wi-Fi, once.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            VStack(spacing: 0) {
                row("Bluetooth", icon: "antenna.radiowaves.left.and.right", value: "Connected", color: .green)
                Divider().padding(.leading, 48)
                row("Deck over Wi-Fi", icon: "wifi", value: wifiStatus.text, color: wifiStatus.color)
            }
            .background(Color.rowBackgroundBase, in: .rect(cornerRadius: 14))
            if loading {
                ProgressView("Saving the library…")
            } else if error != nil, deck.link != nil {
                wideButton("Try Again", action: retry)
                if let connect { Button("Connect to Deck", action: connect) }
            } else if let connect {
                wideButton("Load Library over Wi-Fi", action: connect)
            }
            Text(error ?? "Open Deck on the Q2 first. Bluetooth stays on.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: 440)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func wideButton(_ title: String, action: @escaping () -> Void) -> some View {
        // the library screen's tint is .primary (white in dark mode), which would fill it white on white text
        Button(action: action) { Text(title).frame(maxWidth: .infinity) }
            .buttonStyle(.glassProminent)
            .tint(deckAccent)
            .controlSize(.large)
    }

    private func row(_ title: String, icon: String, value: String, color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(deckAccent)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(title)
            Spacer(minLength: 8)
            Text(value).foregroundStyle(color)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }
}

