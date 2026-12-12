// SPDX-License-Identifier: GPL-3.0-only
// Settings, and About: what this is, who made it, and everyone whose work it stands on.
import SwiftUI

/// Settings: the Q2 connection, appearance, general preferences, and About.
struct SettingsView: View {
    @Environment(Studio.self) private var studio
    @Environment(DeckSession.self) private var deck
    @Environment(\.dismiss) private var dismiss
    /// Settings uses Done when presented as a sheet.
    var sheet = false
    @AppStorage(StudioWorkspace.startupKey) private var savedWorkspace = StudioWorkspace.eq.rawValue
    @AppStorage(DeckLiveActivity.preferenceKey) private var showsDeckActivity = true
    @AppStorage("deck.follow-q2-accent") private var followQ2Accent = false
    @AppStorage(OnlineLyrics.preferenceKey) private var onlineLyrics = true
    @State private var showAbout = false

    private var connectionSummary: String {
        if studio.usesDeckForEQ { return "Deck" }
        if studio.link != nil { return "Standalone" }
        return "Not Paired"
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    var body: some View {
        @Bindable var studio = studio
        Form {
            Section {
                NavigationLink {
                    Q2ConnectionSettingsView()
                } label: {
                    LabeledContent {
                        Text(connectionSummary)
                    } label: {
                        settingLabel("EQ & Address", systemImage: "ipod")
                    }
                }
                NavigationLink {
                    SyncLinkSettingsView()
                } label: {
                    LabeledContent {
                        HStack(spacing: 6) {
                            if deck.syncLink.connected {
                                Circle().fill(.green).frame(width: 7, height: 7)
                            }
                            Text(deck.syncLink.connected ? "Connected" : "Off")
                        }
                    } label: {
                        settingLabel("Bluetooth SyncLink", systemImage: "antenna.radiowaves.left.and.right")
                    }
                }
                if deck.scanningLibrary {
                    if let scanned = deck.scanStatus?.scanned, let total = deck.scanStatus?.total, total > 0 {
                        ProgressView("Rescanning Card", value: Double(min(max(scanned, 0), total)), total: Double(total))
                    } else {
                        ProgressView("Rescanning Card…")
                    }
                } else if deck.client != nil {
                    Button { deck.rescanLibrary() } label: {
                        settingLabel("Rescan Card", systemImage: "arrow.trianglehead.clockwise")
                    }
                    .tint(.primary)
                }
            } header: {
                Text("Q2")
            } footer: {
                if let message = deck.scanMessage, !deck.scanningLibrary {
                    Text(message)
                }
            }
            .listRowBackground(Color.rowBackgroundBase)

            Section("Appearance") {
                ThemePicker()
                Toggle(isOn: $followQ2Accent) {
                    HStack(spacing: 8) {
                        settingLabel("Follow Q2 Accent", systemImage: "paintpalette")
                        if followQ2Accent, let color = deck.q2AccentColor {
                            Circle().fill(color).frame(width: 10, height: 10)
                        }
                    }
                }
            }
            .listRowBackground(Color.rowBackgroundBase)

            Section("General") {
                Picker(selection: Binding(
                    get: { StudioWorkspace.startup(from: savedWorkspace) },
                    set: { savedWorkspace = $0.rawValue }
                )) {
                    ForEach(StudioWorkspace.allCases) { workspace in
                        Label(workspace.title, systemImage: workspace.icon).tag(workspace)
                    }
                } label: {
                    settingLabel("Startup Workspace", systemImage: "rectangle.3.group")
                }
                Toggle(isOn: $showsDeckActivity) {
                    settingLabel("Live Activity", systemImage: "livephoto")
                }
                Toggle(isOn: $studio.showEachBand) {
                    settingLabel("Each Band's Curve", systemImage: "waveform.path")
                }
            }
            .listRowBackground(Color.rowBackgroundBase)

            Section {
                Toggle(isOn: $onlineLyrics) {
                    settingLabel("Online Lyrics", systemImage: "quote.bubble")
                }
            } header: {
                Text("Lyrics")
            } footer: {
                Text("For a song with no lyrics on the card, Q2 Studio looks them up on LRCLIB (lrclib.net), which sees the song's title, artist, album and length. Lyrics found are kept on this device.")
            }
            .listRowBackground(Color.rowBackgroundBase)

            Section {
                // Pushed from Settings itself, not by value: Settings is open through its gear's binding,
                // and a value pushed onto the tab's path would close it again.
                Button { showAbout = true } label: {
                    HStack {
                        settingLabel("About Q2 Studio", systemImage: "info.circle")
                        Spacer()
                        Text(appVersion).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .tint(.primary)
            }
            .listRowBackground(Color.rowBackgroundBase)
        }
        .formStyle(.grouped)
        .basePalette()
        .clearOfLiveStatus()
        .preference(key: HidesDeckLibraryBarKey.self, value: true)
        .navigationTitle("Settings")
        .toolbar {
            if sheet { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } } }
        }
        .navigationDestination(isPresented: $showAbout) { AboutView() }
        #if DEBUG
        .onAppear { if ProcessInfo.processInfo.environment["EQS_TAB"] == "about" { showAbout = true } }
        #endif
        .tint(studio.accent)
    }

    private func settingLabel(_ title: String, systemImage: String) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(studio.accent)
        }
    }
}

private struct Q2ConnectionSettingsView: View {
    @Environment(Studio.self) private var studio
    @Environment(DeckSession.self) private var deck
    @State private var confirmDisconnect = false
    @State private var addAddress = false

    var body: some View {
        Form {
            if let link = studio.link {
                Section("Active Connection") {
                    LabeledContent("Mode", value: studio.usesDeckForEQ ? "Deck" : "Standalone EQ")
                    LabeledContent("Address", value: link.address)
                    if studio.addresses.count > 1 {
                        LabeledContent("Other Addresses", value: studio.addresses.filter { $0 != link.base }
                            .map { Q2Link(base: $0, key: "").address }.joined(separator: ", "))
                    }
                    LabeledContent("Live EQ", value: studio.live.local ? "Not on this Q2 Pod" : studio.live.on ? "On" : "Off")
                }
                .listRowBackground(Color.rowBackgroundBase)
            }

            Section {
                if studio.deckEQLink != nil && !studio.usesDeckForEQ {
                    Button("Use Deck for EQ", systemImage: "ipod") { studio.useDeckForEQ() }
                }
                if studio.usesDeckForEQ || studio.link == nil {
                    if studio.standaloneLink != nil {
                        Button("Use Standalone EQ", systemImage: "slider.horizontal.3") { studio.useStandaloneEQ() }
                    } else {
                        Button("Pair Standalone EQ…", systemImage: "qrcode.viewfinder") { addAddress = true }
                    }
                } else {
                    Button("Add Another Address…", systemImage: "plus") { addAddress = true }
                    Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { confirmDisconnect = true }
                }
            } footer: {
                if studio.usesDeckForEQ {
                    Text("EQ Studio shares Deck's sign-in. Manage it in Deck → Library → Deck Connection.")
                } else if studio.link == nil {
                    Text("Pair with Deck or EQ Studio to apply live EQ on your Q2.")
                } else {
                    Text("Away from the Q2's Wi-Fi, add its Tailscale address from Settings → Apps Shared Now on the Q2.")
                }
            }
            .listRowBackground(Color.rowBackgroundBase)

            if deck.scanningLibrary || deck.client != nil || deck.scanMessage != nil {
                Section("Deck Library") {
                    if deck.scanningLibrary {
                        if let scanned = deck.scanStatus?.scanned, let total = deck.scanStatus?.total, total > 0 {
                            ProgressView("Rescanning Card", value: Double(min(max(scanned, 0), total)), total: Double(total))
                        } else {
                            ProgressView("Rescanning Card…")
                        }
                    } else {
                        Button("Rescan Card", systemImage: "arrow.trianglehead.clockwise") { deck.rescanLibrary() }
                            .disabled(deck.client == nil)
                        if let message = deck.scanMessage {
                            Text(message).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .listRowBackground(Color.rowBackgroundBase)
            }
        }
        .formStyle(.grouped)
        .basePalette()
        .clearOfLiveStatus()
        .preference(key: HidesDeckLibraryBarKey.self, value: true)
        .navigationTitle("EQ & Address")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $addAddress) { SignInForm() }
        .confirmationDialog("Sign out of Standalone EQ?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { studio.disconnect() }
        } message: {
            Text("To pair with Standalone EQ again, scan EQ Studio's code on the Q2.")
        }
        .tint(studio.accent)
    }
}

struct SyncLinkSettingsView: View {
    @Environment(Studio.self) private var studio
    @Environment(DeckSession.self) private var deck

    var body: some View {
        Form {
            Section {
                SyncLinkConnectionRows(syncLink: deck.syncLink)
                // what Bluetooth browses: the library as Deck last gave it on Wi-Fi; songs added since show
                // after the next visit there
                if let link = deck.savedLink, let saved = DeckLibraryCache.savedAt(for: link) {
                    LabeledContent("Saved Library", value: saved.formatted(.relative(presentation: .named)))
                }
            } footer: {
                Text("On your Q2, set Settings → System → Wireless → SyncLink to Bluetooth. Over Bluetooth, Library shows the songs and playlists saved the last time it was open on Wi-Fi: songs added since appear after the next time.")
            }
            .listRowBackground(Color.rowBackgroundBase)
        }
        .formStyle(.grouped)
        .basePalette()
        .clearOfLiveStatus()
        .preference(key: HidesDeckLibraryBarKey.self, value: true)
        .navigationTitle("Bluetooth SyncLink")
        .navigationBarTitleDisplayMode(.inline)
        .tint(studio.accent)
    }
}

/// About: what this is, who made it, and everyone whose work it stands on.
struct AboutView: View {
    @Environment(Studio.self) private var studio

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "Version \(v) (\(b))"
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    Image("StudioIcon")
                        .resizable()
                        .frame(width: 80, height: 80)
                        .shadow(color: .black.opacity(0.16), radius: 8, y: 4)
                        .accessibilityHidden(true)
                    Text("Q2 Studio").font(.title2.bold())
                    Text(version).font(.subheadline).foregroundStyle(.secondary)
                    Text("EQ, music library, and playback for your Shanling Q2.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .listRowBackground(Color.clear)

            Section("Credits") {
                Person(login: "js-surya", name: "Surya JS", role: "iPhone and iPad app")
                Person(login: "DiamondBond", role: "Q2 Pod, EQ Studio, Deck & Mixtape")
            }
            .listRowBackground(Color.rowBackgroundBase)

            Section("Q2 Ecosystem") {
                ForEach(Acknowledgement.q2Projects) { project in
                    compactProjectRow(project)
                }
            }
            .listRowBackground(Color.rowBackgroundBase)

            Section {
                NavigationLink {
                    AcknowledgementsView()
                } label: {
                    LabeledContent {
                        Text("\(Acknowledgement.upstream.count)")
                    } label: {
                        Label {
                            Text("Acknowledgements")
                        } icon: {
                            Image(systemName: "doc.text").foregroundStyle(studio.accent)
                        }
                    }
                }
                Link(destination: URL(string: "https://github.com/js-surya/q2-eq-studio-ios")!) {
                    HStack {
                        Label {
                            Text("Source Code")
                        } icon: {
                            Image(systemName: "chevron.left.forwardslash.chevron.right").foregroundStyle(studio.accent)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.footnote).foregroundStyle(.tertiary)
                    }
                }
                .tint(.primary)
                Link(destination: URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")!) {
                    HStack {
                        Label {
                            Text("GNU GPL v3.0 Licence")
                        } icon: {
                            Image(systemName: "doc.plaintext").foregroundStyle(studio.accent)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.footnote).foregroundStyle(.tertiary)
                    }
                }
                .tint(.primary)
            } footer: {
                Text("Q2 Studio is an independent app for the Shanling Q2, released under GPL-3.0-only.")
            }
            .listRowBackground(Color.rowBackgroundBase)
        }
        .formStyle(.grouped)
        .basePalette()
        .clearOfLiveStatus()
        .preference(key: HidesDeckLibraryBarKey.self, value: true)
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
        .tint(studio.accent)
    }

    private func compactProjectRow(_ project: Acknowledgement) -> some View {
        Link(destination: project.url) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.title).font(.body.weight(.medium))
                    Text(project.summary).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let licence = project.licence {
                    Text(licence).font(.caption2).foregroundStyle(.tertiary)
                }
                Image(systemName: "arrow.up.right")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .tint(.primary)
        .accessibilityElement(children: .combine)
    }
}

private struct AcknowledgementsView: View {
    var body: some View {
        Form {
            Section {
                ForEach(Acknowledgement.upstream) { project in
                    Link(destination: project.url) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(project.title).font(.body.weight(.medium))
                                    if let licence = project.licence {
                                        Text(licence).font(.caption2).foregroundStyle(.tertiary)
                                    }
                                }
                                Text(project.detail).font(.footnote).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .multilineTextAlignment(.leading)
                            Image(systemName: "arrow.up.right")
                                .font(.footnote)
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
                    .tint(.primary)
                    .accessibilityElement(children: .combine)
                }
            } footer: {
                Text("Thanks to the Q2 Pod contributors and everyone who tests builds, reports bugs, and shares feedback.")
            }
            .listRowBackground(Color.rowBackgroundBase)
        }
        .formStyle(.grouped)
        .basePalette()
        .clearOfLiveStatus()
        .preference(key: HidesDeckLibraryBarKey.self, value: true)
        .navigationTitle("Acknowledgements")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A person, by their GitHub picture and name, and what they did; a tap opens their profile.
private struct Person: View {
    let login: String
    var name: String?
    let role: String

    var body: some View {
        Link(destination: URL(string: "https://github.com/\(login)")!) {
            HStack(spacing: 12) {
                Avatar(login: login, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(name ?? login).font(.body.weight(.semibold)).foregroundStyle(.primary)
                        if name != nil { Text(login).font(.footnote).foregroundStyle(.secondary) }
                    }
                    Text(role).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(.footnote).foregroundStyle(.tertiary)
            }
        }
        .tint(.primary)
        .accessibilityElement(children: .combine)
    }
}

private struct Avatar: View {
    let login: String
    let size: CGFloat
    var body: some View {
        AsyncImage(url: URL(string: "https://github.com/\(login).png?size=\(Int(size * 3))")) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Image(systemName: "person.fill").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.quaternary)
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
    }
}

private struct Acknowledgement: Identifiable {
    let title, summary, detail: String
    var licence: String? = nil
    let url: URL
    var id: String { title }

    static let q2Projects: [Acknowledgement] = [
        .init(title: "Q2 Pod",
              summary: "Community Q2 firmware & live EQ",
              detail: "Community firmware for the Shanling Q2. It applies the live EQ and handles playback and remote input.",
              licence: "GPL-3.0", url: URL(string: "https://github.com/DiamondBond/q2-pod")!),
        .init(title: "EQ Studio",
              summary: "Web EQ editor, API & app icon",
              detail: "The Q2's EQ editor and API. The iPhone and iPad app adapts its EQ tools and uses its app icon.",
              licence: "GPL-3.0-only", url: URL(string: "https://github.com/DiamondBond/q2-eq-studio")!),
        .init(title: "Deck",
              summary: "Now Playing, library & queue",
              detail: "The Q2 app behind Now Playing, Library, lyrics, the queue, and Live Q2. Its pairing can also connect EQ Studio.",
              licence: "GPL-3.0-only", url: URL(string: "https://github.com/DiamondBond/q2-deck")!),
        .init(title: "Mixtape",
              summary: "Mix generator & playlist saving",
              detail: "Generates mixes from the Q2's library. Deck brings those mixes and playlist saving into the app.",
              licence: "GPL-3.0", url: URL(string: "https://github.com/DiamondBond/q2-mixtape")!)
    ]

    static let upstream: [Acknowledgement] = [
        .init(title: "Q2 Theme Studio", summary: "", detail: "Tyler (tyleree) built the EQ tools that EQ Studio adapted. Their logic is ported to Swift in EQCore.",
              licence: "GPL-3.0", url: URL(string: "https://tyleree.github.io/q2-themes/")!),
        .init(title: "AutoEq", summary: "", detail: "Jaakko Pasanen's headphone and IEM presets use measurements from Crinacle, oratory1990, and other reviewers.",
              licence: "MIT", url: URL(string: "https://github.com/jaakkopasanen/AutoEq")!),
        .init(title: "squig.link", summary: "", detail: "The reviewers and target authors whose measurements and curves appear in Response.",
              url: URL(string: "https://squig.link")!),
        .init(title: "File Browser", summary: "", detail: "By group-a-study. EQ Studio and Deck build on its Q2 integration and sign-in code.",
              licence: "MIT", url: URL(string: "https://github.com/group-a-study/q2-filebrowser")!),
        .init(title: "PEQdB Studio", summary: "", detail: "Inspired the layout and keyboard controls of EQ Studio's web editor.",
              url: URL(string: "https://peqdb.com/studio")!),
        .init(title: "ListenBrainz", summary: "", detail: "Provides the recommendations and similar artists used by Mixtape's online mixes.",
              url: URL(string: "https://listenbrainz.org")!),
        .init(title: "MusicBrainz", summary: "", detail: "Provides artist names for Mixtape's Similar Artists mixes.",
              url: URL(string: "https://musicbrainz.org")!)
    ]
}


struct HidesDeckLibraryBarKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

struct SyncLinkConnectionRows: View {
    let syncLink: SyncLinkRemote

    var body: some View {
        if syncLink.connected {
            LabeledContent("Status", value: syncLink.status)
            Button("Disconnect Bluetooth", systemImage: "link.badge.minus") { syncLink.disconnect(byUser: true) }
        } else {
            if syncLink.canReconnectLast {
                Button("Reconnect to \(syncLink.lastDeviceName ?? "Saved Q2")",
                       systemImage: "arrow.clockwise") {
                    syncLink.reconnectLastDevice()
                }
            }
            Button("Find Nearby Q2", systemImage: "antenna.radiowaves.left.and.right") { syncLink.scan() }
                .disabled(syncLink.scanning)
            ForEach(syncLink.devices) { device in
                Button(device.name, systemImage: "ipod") { syncLink.connect(to: device) }
            }
            LabeledContent("Status", value: syncLink.status)
        }
    }
}

extension View {
    /// The gear at the top of a tab, on an iPhone and an iPad: Settings as a page of that tab, Back to it.
    /// The debug EQS_SETTINGS opens it.
    func settingsButton() -> some View { modifier(SettingsButton()) }
}

private struct SettingsButton: ViewModifier {
    @Environment(Studio.self) private var studio
    @Environment(\.horizontalSizeClass) private var width
    @State private var open = false

    /// On an iPad, Settings is a sheet over the tab: pushed, iOS 26 left the tab's large title (Response's,
    /// over its pinned graph) fading on top of Settings. On an iPhone it's pushed, as before.
    private var pushed: Binding<Bool> { Binding(get: { open && width != .regular }, set: { open = $0 }) }
    private var sheet: Binding<Bool> { Binding(get: { open && width == .regular }, set: { open = $0 }) }

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Settings", systemImage: "gearshape") { open = true }
                }
            }
            .navigationDestination(isPresented: pushed) { SettingsView() }
            .sheet(isPresented: sheet) {
                NavigationStack { SettingsView(sheet: true) }
                .environment(studio)
                .presentationSizing(.form)
            }
            .onChange(of: studio.showSettings) { if studio.showSettings { open = true; studio.showSettings = false } }
            // Leaving the tab closes it: back on the tab, its own page shows, not Settings (#3).
            .onChange(of: studio.tabSwitched) { if open { open = false } }
            .onChange(of: open) { studio.settingsOpen = open }
            .onAppear { if studio.showSettings { open = true; studio.showSettings = false } }
    }
}
