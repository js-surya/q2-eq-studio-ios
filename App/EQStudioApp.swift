// SPDX-License-Identifier: GPL-3.0-only
// Q2 Studio for iPhone, iPhone Duo and iPad: one SwiftUI app. Its tabs are a bar: at the bottom on an iPhone,
// at the top on an iPad, as the system lays them out on an iPhone Duo.
import EQCore
import SwiftUI

@main
struct EQStudioApp: App {
    @UIApplicationDelegateAdaptor(Orientations.self) private var orientations
    @State private var studio = Studio()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(studio)
        }
    }
}

struct RootView: View {
    @Environment(Studio.self) private var studio
    @Environment(\.scenePhase) private var phase
    @State private var tab: Tab = {
        #if DEBUG
        // For screenshots on a simulator: EQS_TAB=presets (response, card, about) opens on that tab.
        switch ProcessInfo.processInfo.environment["EQS_TAB"] {
        case "presets": return .search
        case "response": return .response
        case "card": return .card
        case "search": return .search
        default: break
        }
        #endif
        return .eq
    }()
    @State private var workspace = StudioWorkspace.startup
    private let deck = DeckSession.shared
    @State private var visitedDeck = false
    @State private var showSignIn = false
    @State private var lastLarge: Bool?

    enum Tab: Hashable { case eq, response, card, search }
    @AppStorage("eq-studio-theme") private var theme = "system"
    @AppStorage("deck.follow-q2-accent") private var followQ2Accent = false
    @AppStorage(DeckLiveActivity.preferenceKey) private var showsDeckActivity = true

    private var activeDeckAccent: Color {
        followQ2Accent ? (deck.q2AccentColor ?? BandColor.accent) : BandColor.accent
    }

    private var needsEQConnection: Bool { studio.link == nil && !studio.trying }

    private struct DeckFollowKey: Equatable {
        let link: Q2Link?
        let revision: UUID
    }

    private struct DeckEQCheck: Equatable {
        let link: Q2Link?
        let online: Bool
        let active: Bool
        let workspace: StudioWorkspace
    }

    private struct LiveActivityTrigger: Equatable {
        let showsDeckActivity: Bool
        let isBluetooth: Bool
        let hasLink: Bool
        let disconnected: Bool
        let online: Bool
        let hasDeckState: Bool
        let playing: Bool
        let posMs: Int?
        let lenMs: Int?
        let trackID: String?
        let title: String?
        let artist: String?
        let heart: Bool?
        let hasArtwork: Bool
        let accentHex: String?
        let phase: ScenePhase
    }

    private var liveActivityTrigger: LiveActivityTrigger {
        LiveActivityTrigger(
            showsDeckActivity: showsDeckActivity,
            isBluetooth: showsDeckActivity && deck.syncLink.connected,
            hasLink: deck.link != nil,
            disconnected: DeckLinkStore.isDisconnected,
            online: deck.online,
            hasDeckState: deck.hasDeckState,
            playing: deck.playback?.status == "playing",
            posMs: deck.playback?.posMs,
            lenMs: deck.playback?.lenMs,
            trackID: deck.track?.id,
            title: deck.track?.title,
            artist: deck.track?.artist,
            heart: deck.heart,
            hasArtwork: deck.activityArtwork != nil,
            accentHex: followQ2Accent ? deck.q2AccentHex : nil,
            phase: phase
        )
    }

    private func syncDeckLiveActivity() {
        let isBluetooth = showsDeckActivity && deck.syncLink.connected
        if isBluetooth {
            DeckLiveActivity.shared.bluetoothChanged()
            return
        }
        let userDisconnected = !showsDeckActivity || DeckLinkStore.isDisconnected || deck.link == nil
        let snapshot: DeckLiveActivity.Snapshot
        if userDisconnected {
            snapshot = .disconnected
        } else if deck.online {
            let playing = deck.playback?.status == "playing"
            let elapsed = max(0, deck.position() / 1000)
            let duration = max(0, (deck.playback?.lenMs ?? 0) / 1000)
            let (startDate, endDate) = DeckLiveActivity.shared.timerRange(
                isPlaying: playing, elapsedSeconds: elapsed, durationSeconds: duration
            )
            snapshot = .connected(.init(
                isPlaying: playing, title: deck.track?.title, artist: deck.track?.artist,
                artwork: deck.activityArtwork, trackID: deck.track?.id, isFavourite: deck.heart,
                startDate: startDate, endDate: endDate, elapsedSeconds: elapsed, durationSeconds: duration,
                accentHex: followQ2Accent ? deck.q2AccentHex : nil
            ))
        } else if phase != .active && deck.link != nil && !DeckLinkStore.isDisconnected {
            // Keep the Live Activity alive if iOS drops background SSE updates while paired.
            snapshot = .waiting
        } else {
            snapshot = deck.link != nil && !deck.hasDeckState ? .waiting : .disconnected
        }
        DeckLiveActivity.shared.enqueueSync(
            snapshot,
            foreground: phase == .active,
            immediate: userDisconnected || DeckLinkStore.isDisconnected
        )
    }

    var body: some View {
        Group {
            if workspace == .eq && needsEQConnection {
                NavigationStack {
                    Group {
                        if studio.checkingDeckEQ {
                            ProgressView("Checking Deck for EQ Studio…")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            ConnectView(connectThroughDeck: { workspace = .deck })
                        }
                    }
                    .toolbar { WorkspaceToolbar(workspace: $workspace) }
                    .settingsButton()
                }
            } else {
                // An iPad's tabs are a bar at the top, every way up, with no sidebar; an iPhone's (and an
                // iPhone Duo's) are the system's own layout. Fixed per device, so they're never rebuilt.
                ZStack {
                    eqWorkspace
                        .opacity(workspace == .eq ? 1 : 0)
                        .allowsHitTesting(workspace == .eq)
                        .accessibilityHidden(workspace != .eq)
                    if workspace == .deck || visitedDeck {
                        DeckWorkspace(selection: $workspace, deck: deck)
                            .opacity(workspace == .deck ? 1 : 0)
                            .allowsHitTesting(workspace == .deck)
                            .accessibilityHidden(workspace != .deck)
                    }
                }
                .onChange(of: workspace, initial: true) { _, selected in
                    if selected == .deck { visitedDeck = true }
                }
                .task(id: studio.client) { await studio.readState(first: true) }
                .task { if let note = await studio.response.restore() { studio.say(note) } }
                .onChange(of: studio.searchAsked) { if studio.searchAsked != nil && tab != .response { tab = .search } }
                .onChange(of: studio.cardAsked) { if studio.cardAsked != nil { tab = .card } }
                // Presets opens with the cursor in its search box.
                .onChange(of: tab) {
                    studio.tabSwitched += 1
                    if tab == .search { studio.searchAsked = UUID() }
                    // Response opens ready to type, as Presets does.
                    if tab == .response { studio.responseSearchAsked = UUID() }
                }
                .onAppear {
                    if tab == .search { studio.searchAsked = UUID() }
                    if tab == .response { studio.responseSearchAsked = UUID() }
                }
                #if DEBUG
                .onAppear { if ProcessInfo.processInfo.environment["EQS_SETTINGS"] != nil { studio.showSettings = true } }
                .task { if ProcessInfo.processInfo.environment["EQS_TOAST"] != nil { try? await Task.sleep(for: .seconds(2)); studio.say("“Meze Alba” is playing.", undo: true) } }
                #endif
                .sheet(isPresented: Binding(get: { studio.pasteAsked }, set: { studio.pasteAsked = $0 })) { PasteSheet() }

                .onChange(of: phase) {
                    if phase == .active {
                        Task { await studio.readState() }
                        deck.wakeConnectionIfNeeded()
                    } else {
                        studio.storeNow()
                    }
                }
                .sheet(isPresented: $showSignIn) { SignInForm() }
                .dropDestination(for: URL.self) { urls, _ in
                    // A preset's file dropped on the window opens, as on the page.
                    guard let url = urls.first else { return false }
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    guard let data = try? Data(contentsOf: url) else { return false }
                    guard data.count <= Poweramp.fileMax else {
                        studio.tell("This preset couldn't be opened", "It's too big to be a preset.")
                        return true
                    }
                    let name = url.lastPathComponent.replacingOccurrences(of: #"\.json$"#, with: "", options: [.regularExpression, .caseInsensitive])
                    studio.open(text: String(decoding: data, as: UTF8.self), name: nameOfFile(name), from: "from the file")
                    return true
                }
            }
        }
        .environment(deck)
        .environment(\.deckAccent, activeDeckAccent)
        .task(id: deck.mediaID) { await deck.loadMedia() }
        .task(id: DeckFollowKey(link: deck.wifiLink, revision: deck.reconnectRevision)) {
            guard let link = deck.wifiLink else { return }
            await deck.follow(link)
        }
        .onChange(of: liveActivityTrigger, initial: true) { _, _ in
            syncDeckLiveActivity()
        }
        .onOpenURL { url in
            if url.scheme == "q2studio", url.host() == "deck" { workspace = .deck }
        }
        #if DEBUG
        .task {
            // For the simulator, which has no camera: EQS_DECK=<Deck's QR code link> signs Deck in at
            // launch and opens it, as EQS_LINK does EQ Studio.
            guard let text = ProcessInfo.processInfo.environment["EQS_DECK"], let link = Q2Link(scanned: text) else { return }
            try? await deck.connect(link)
            workspace = .deck
        }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("deck.openWorkspace"))) { _ in
            workspace = .deck
        }
        .task(id: DeckEQCheck(link: deck.wifiLink, online: deck.online, active: phase == .active, workspace: workspace)) {
            guard phase == .active else { return }
            await studio.checkDeckEQ(deck.wifiLink)
        }
        .onAppear {
            if UserDefaults.standard.string(forKey: StudioWorkspace.startupKey) == nil,
               studio.link == nil,
               deck.link != nil || deck.syncLink.canReconnectLast {
                workspace = .deck
            }
        }
        // The window's size, read from its scene: a view's shrinks as the keyboard comes up (an upright 11-inch
        // iPad's went from 820 x 1123 to 820 x 811 for a search). A view's change is only the cue to look again.
        .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in windowChanged() }
        .onAppear { windowChanged() }
        .overlay(alignment: .top) { ToastView() }
        .alert(studio.notice?.title ?? "", isPresented: Binding(get: { studio.notice != nil }, set: { if !$0 { studio.notice = nil } })) {
            Button("OK") {}
        } message: {
            Text(studio.notice?.text ?? "")
        }
        .preferredColorScheme(theme == "light" ? .light : theme == "dark" ? .dark : nil)
        .tint(workspace == .deck ? activeDeckAccent : studio.accent)
        .sensoryFeedback(trigger: studio.haptic) { _, event in event?.kind.feedback }
    }

    /// An iPhone Duo's orientations, from the window scene's own size (Orientations).
    private func windowChanged() {
        guard let size = Orientations.windowSize() else { return }
        // An iPhone Duo folding or unfolding changes the screen: ask its orientations again.
        let large = Orientations.large(size)
        if large != lastLarge {
            lastLarge = large
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
        }
    }

    @ViewBuilder private var eqWorkspace: some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            tabs.tabViewStyle(.tabBarOnly)
                // Keep the live connection status at the foot of the iPad window.
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    eqAccessory
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.bar)
                }
        } else {
            tabs.tabViewStyle(.sidebarAdaptable)
                .tabViewBottomAccessory { eqAccessory.padding(.leading, 4) }
        }
    }

    private var eqAccessory: some View {
        LiveStatus(signIn: { showSignIn = true })
    }

    private var workspaceToolbar: some ToolbarContent {
        WorkspaceToolbar(workspace: $workspace)
    }

    /// The four tabs; how they're shown is the body's to say.
    private var tabs: some View {
        TabView(selection: $tab) {
            SwiftUI.Tab("EQ", systemImage: "slider.vertical.3", value: Tab.eq) {
                NavigationStack { EQView().toolbar { workspaceToolbar } }
            }
            SwiftUI.Tab("Response", systemImage: "waveform.path.ecg", value: Tab.response) {
                NavigationStack { ResponseView(goToEQ: { tab = .eq }).toolbar { workspaceToolbar } }
            }
            SwiftUI.Tab("Card", systemImage: "sdcard", value: Tab.card) {
                NavigationStack { CardView().toolbar { workspaceToolbar } }
            }
            // Presets in the bar's own slot at the right, which stays there as the bar collapses.
            SwiftUI.Tab("Presets", systemImage: "headphones", value: Tab.search, role: .search) {
                NavigationStack { SearchView(goToEQ: { tab = .eq }).toolbar { workspaceToolbar } }
            }

        }
    }
}

/// What the Q2 is doing with this EQ, under the tabs: live, sending, an editor only, or what went wrong.
struct LiveStatus: View {
    @Environment(Studio.self) private var studio
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    let signIn: () -> Void

    /// Beside the tab bar once it has collapsed: one short line.
    private var inline: Bool {
        placement == .inline
    }

    var body: some View {
        let live = studio.live
        if inline { compact(live) } else { full(live) }
    }

    private func compact(_ live: Studio.LiveState) -> some View {
        HStack(spacing: 8) {
            if live.error != nil {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("Can't reach the Q2").font(.footnote.weight(.medium)).lineLimit(1)
            } else if studio.link == nil {
                Image(systemName: "hifispeaker.slash").foregroundStyle(.secondary)
                Text("No Q2 connected").font(.footnote.weight(.medium)).lineLimit(1)
            } else if !live.known {
                ProgressView().controlSize(.small)
                Text("Reaching the Q2…").font(.footnote).lineLimit(1)
            } else if live.local {
                Image(systemName: "pencil.and.list.clipboard").foregroundStyle(.secondary)
                Text("Editor only").font(.footnote.weight(.medium)).lineLimit(1)
            } else {
                Circle()
                    .fill(live.mode == "peq" ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)
                Text(live.sending ? "Sending…" : live.mode == "peq" ? "Playing on the Q2" : "EQ off").font(.footnote.weight(.medium)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .accessibilityElement(children: .combine)
    }

    private func full(_ live: Studio.LiveState) -> some View {
        HStack(spacing: 10) {
            if let error = live.error {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(error).font(.footnote).lineLimit(2)
                Spacer(minLength: 4)
                if error == Q2Error.signIn.localizedDescription {
                    Button("Sign In", action: signIn).buttonStyle(.glass)
                } else if let retry = live.retry {
                    Button("Retry") { retry() }.buttonStyle(.glass)
                }
            } else if studio.link == nil {
                Image(systemName: "hifispeaker.slash").foregroundStyle(.secondary)
                Text("No Q2 connected: the EQ stays on this device").font(.footnote).lineLimit(2)
                Spacer(minLength: 4)
                Button("Connect") { studio.trying = false }.buttonStyle(.glass)
            } else if !live.known {
                ProgressView().controlSize(.small)
                Text("Reaching the Q2…").font(.footnote)
                Spacer()
            } else if live.local {
                Image(systemName: "pencil.and.list.clipboard").foregroundStyle(.secondary)
                Text("Editor only: save to the card, then import on the Q2").font(.footnote).lineLimit(2)
                Spacer()
            } else {
                Circle()
                    .fill(live.mode == "peq" ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)
                    .symbolEffect(.pulse, isActive: live.sending)
                Text(live.sending ? "Sending to the Q2…" : live.mode == "peq" ? "Playing on the Q2" : "EQ off on the Q2")
                    .font(.footnote.weight(.medium))
                Spacer()
                if let link = studio.link {
                    Text(link.address)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(.horizontal, 16)
        .animation(.default, value: live.sending)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Under the tabs: the bar's own accessory.
    @ViewBuilder func liveStatus(@ViewBuilder _ status: () -> some View) -> some View {
        // On an iPhone the tab bar collapses as the page scrolls down, the status beside it, and comes back up.
        tabViewBottomAccessory { status() }
            .tabBarMinimizeBehavior(.onScrollDown)
    }

    /// Room under a page's last row, so it scrolls clear of the live status floating over the tab bar.
    func clearOfLiveStatus() -> some View { contentMargins(.bottom, 100, for: .scrollContent) }

    /// Settings' look: inset grouped.
    @ViewBuilder func groupedList() -> some View {
        listStyle(.insetGrouped)
    }
}

/// The toast: a line saying what happened, with Undo after a preset loads.
struct ToastView: View {
    @Environment(Studio.self) private var studio

    var body: some View {
        if let t = studio.toast {
            HStack(spacing: 12) {
                Text(t.text).font(.subheadline).lineLimit(3)
                if t.undo {
                    Button("Undo") {
                        studio.undo()
                        studio.toast = nil
                    }
                    .fontWeight(.semibold)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .glassEffect(.regular, in: .capsule)
            .padding(.horizontal, 20)
            .padding(.top, 60) // under the bar's buttons, over the title for its few seconds
            .transition(.move(edge: .top).combined(with: .opacity))
            .id(t.id)
            .onTapGesture { studio.toast = nil }
        }
    }
}

/// Light, dark or the system's, as the page's theme button picks.
struct ThemePicker: View {
    @AppStorage("eq-studio-theme") private var theme = "system"
    var body: some View {
        Picker(selection: $theme) {
            Label("System", systemImage: "circle.lefthalf.filled").tag("system")
            Label("Light", systemImage: "sun.max").tag("light")
            Label("Dark", systemImage: "moon").tag("dark")
        } label: {
            Label("Theme", systemImage: "circle.lefthalf.filled")
        }
    }
}

/// An iPhone stays upright; an iPad, and an iPhone Duo's inner display, turn every way. The Info.plist
/// allows every way on both (an iPhone Duo is an iPhone to it, folded or not), and this narrows a phone-sized
/// screen to portrait, asked again as the Duo folds or unfolds (RootView, on a size change).
final class Orientations: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        guard UIDevice.current.userInterfaceIdiom == .phone, let screen = window?.windowScene?.screen.bounds else { return .all }
        return Self.large(screen.size) ? .allButUpsideDown : .portrait
    }

    /// A screen too big to be a phone's in the hand: an unfolded iPhone Duo (669 x 951 points); the largest
    /// iPhone is 440 wide.
    static func large(_ size: CGSize) -> Bool { min(size.width, size.height) >= 600 }

    @MainActor static var usesAdaptiveDeckLayout: Bool {
        if UIDevice.current.userInterfaceIdiom == .pad { return true }
        guard let scene = windowScene else { return false }
        if large(scene.screen.bounds.size) { return true }
        if #available(iOS 27.1, *) { return scene.traitCollection.verticalBarEdge != .unspecified }
        return false
    }

    /// Where a fold crosses this view, when it does (iPhone Duo's inner display, iOS 27.1): a division well
    /// inside it, never one at an edge.
    static func interiorFold(_ g: GeometryProxy) -> CGRect? {
        if #available(iOS 27.1, *) {
            let size = g.size
            return g.reservedRegions(kind: .division, options: .includeInactive).map(\.frame).first { f in
                f.height > f.width ? f.minX > 140 && f.maxX < size.width - 140 : f.minY > 200 && f.maxY < size.height - 200
            }
        }
        return nil
    }

    /// An active fold crossing this view (e.g. a half-open iPhone Duo), or nil when flat.
    static func activeInteriorFold(_ g: GeometryProxy) -> CGRect? {
        if #available(iOS 27.1, *), let fold = interiorFold(g) {
            let active = g.reservedRegions(kind: .division).contains { $0.frame == fold }
            if active { return fold }
        }
        return nil
    }

    /// The foreground window scene's size, which the keyboard never changes.
    @MainActor static func windowSize() -> CGSize? {
        windowScene?.effectiveGeometry.coordinateSpace.bounds.size
    }

    @MainActor private static var windowScene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }
}
