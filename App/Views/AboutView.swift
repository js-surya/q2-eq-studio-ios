// SPDX-License-Identifier: GPL-3.0-only
// Settings, and About: what this is, who made it, and everyone whose work it stands on.
import SwiftUI

/// Settings: the Q2 this device is signed in to, the look, the graph's extras, the keys, and About.
struct SettingsView: View {
    @Environment(Studio.self) private var studio
    @Environment(DeckSession.self) private var deck
    @Environment(\.dismiss) private var dismiss
    /// Settings uses Done when presented as a sheet.
    var sheet = false
    @AppStorage(StudioWorkspace.startupKey) private var savedWorkspace = StudioWorkspace.eq.rawValue
    @AppStorage(DeckLiveActivity.preferenceKey) private var showsDeckActivity = true
    @AppStorage("deck.follow-q2-accent") private var followQ2Accent = false
    @State private var confirmDisconnect = false
    @State private var addAddress = false
    @State private var showAbout = false

    var body: some View {
        @Bindable var studio = studio
        Form {
            Section("Workspace") {
                Picker("Startup Workspace", selection: Binding(
                    get: { StudioWorkspace.startup(from: savedWorkspace) },
                    set: { savedWorkspace = $0.rawValue }
                )) {
                    ForEach(StudioWorkspace.allCases) { workspace in
                        Label(workspace.title, systemImage: workspace.icon).tag(workspace)
                    }
                }
            }
            .listRowBackground(Color.rowBackgroundBase)
            Section {
                if let link = studio.link {
                    LabeledContent("EQ Connection", value: studio.usesDeckForEQ ? "Deck" : "Standalone EQ")
                    LabeledContent("Address", value: link.address)
                    if studio.addresses.count > 1 {
                        LabeledContent("Also Reached At", value: studio.addresses.filter { $0 != link.base }
                            .map { Q2Link(base: $0, key: "").address }.joined(separator: ", "))
                    }
                    LabeledContent("Live EQ", value: studio.live.local ? "Not on this Q2 Pod" : studio.live.on ? "On" : "—")
                }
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
            } header: {
                Text("Q2")
            } footer: {
                if studio.usesDeckForEQ {
                    Text("EQ Studio shares Deck's sign-in. Manage it in Deck → Library → Deck Connection.")
                } else if studio.link == nil {
                    Text("Pair with Deck or EQ Studio to hear the EQ on your Q2 and access its card.")
                } else {
                    Text("Away from the Q2's Wi-Fi, add its Tailscale address: Tailscale on the Q2 shows it under Settings → Apps Shared Now.")
                }
            }
            .listRowBackground(Color.rowBackgroundBase)
            Section("Deck Library") {
                if deck.scanningLibrary {
                    if let scanned = deck.scanStatus?.scanned, let total = deck.scanStatus?.total, total > 0 {
                        ProgressView("Rescanning the Card", value: Double(min(max(scanned, 0), total)), total: Double(total))
                    } else {
                        ProgressView("Rescanning the Card…")
                    }
                } else {
                    Button("Rescan Card", systemImage: "arrow.trianglehead.clockwise") { deck.rescanLibrary() }
                        .disabled(deck.client == nil)
                    if let message = deck.scanMessage {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    } else if deck.link == nil {
                        Text("Connect Deck to rescan your Q2's library.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .listRowBackground(Color.rowBackgroundBase)
            Section {
                if deck.syncLink.connected {
                    LabeledContent("Status", value: deck.syncLink.status)
                    Button("Disconnect Bluetooth", systemImage: "link.badge.minus") { deck.syncLink.disconnect() }
                } else {
                    if deck.syncLink.canReconnectLast {
                        Button("Reconnect to \(deck.syncLink.lastDeviceName ?? "Saved Q2")",
                               systemImage: "arrow.clockwise") {
                            deck.syncLink.reconnectLastDevice()
                        }
                    }
                    Button("Find Nearby Q2", systemImage: "antenna.radiowaves.left.and.right") { deck.syncLink.scan() }
                        .disabled(deck.syncLink.scanning)
                    ForEach(deck.syncLink.devices) { device in
                        Button(device.name, systemImage: "ipod") { deck.syncLink.connect(to: device) }
                    }
                    Text(deck.syncLink.status).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Bluetooth Playback")
            } footer: {
                Text("On your Q2, set Settings → System → Wireless → SyncLink to Bluetooth. Open Library over Wi-Fi first to save your music list.")
            }
            .listRowBackground(Color.rowBackgroundBase)
            Section("Live Activity") {
                Toggle("Show Q2 Live Activity", systemImage: "livephoto", isOn: $showsDeckActivity)
            }
            .listRowBackground(Color.rowBackgroundBase)
            Section {
                ThemePicker()
                Toggle("Follow Q2 Accent", isOn: $followQ2Accent)
                if followQ2Accent {
                    HStack {
                        Text("Q2 Accent")
                        Spacer()
                        if let color = deck.q2AccentColor, let hex = deck.q2AccentHex {
                            HStack(spacing: 6) {
                                Circle().fill(color).frame(width: 12, height: 12)
                                Text(hex.uppercased()).font(.footnote.monospaced()).foregroundStyle(.secondary)
                            }
                        } else {
                            Text(deck.online ? "Neutral or not shared" : "Connect Deck")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Appearance")
            } footer: {
                Text("Follow Q2 Accent tints Deck with the accent colour picked on your Q2.")
            }
            .listRowBackground(Color.rowBackgroundBase)
            Section {
                Toggle("Each Band's Curve", isOn: $studio.showEachBand)
            } header: {
                Text("Graph")
            }
            .listRowBackground(Color.rowBackgroundBase)
            Section {
                // Pushed from Settings itself, not by value: Settings is open through its gear's binding,
                // and a value pushed onto the tab's path would close it again.
                Button { showAbout = true } label: {
                    HStack {
                        Label {
                            Text("About Q2 Studio")
                        } icon: {
                            Image(systemName: "info.circle").foregroundStyle(studio.accent)
                        }
                        Spacer()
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
        .navigationTitle("Settings")
        .toolbar {
            if sheet { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } } }
        }
        .navigationDestination(isPresented: $showAbout) { AboutView() }
        #if DEBUG
        .onAppear { if ProcessInfo.processInfo.environment["EQS_TAB"] == "about" { showAbout = true } }
        #endif
        .sheet(isPresented: $addAddress) { SignInForm() }
        .confirmationDialog("Sign out of Standalone EQ?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { studio.disconnect() }
        } message: {
            Text("To pair with Standalone EQ again, scan EQ Studio's code on the Q2.")
        }
        .tint(studio.accent)
    }
}

/// About: what this is, who made it, and whose work it stands on.
struct AboutView: View {
    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "Version \(v) (\(b))"
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    Image("StudioIcon")
                        .resizable()
                        .frame(width: 84, height: 84)
                        .accessibilityHidden(true)
                    Text("Q2 Studio").font(.title2.bold())
                    Text(version).font(.subheadline).foregroundStyle(.secondary)
                    Text("Tune your Q2, browse its music, and control playback from your iPhone or iPad.")
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .listRowBackground(Color.rowBackgroundBase)

            Section("Developer") {
                Person(login: "js-surya", name: "Surya JS", role: "Q2 Studio for iPhone and iPad")
            }
            .listRowBackground(Color.rowBackgroundBase)

            Section {
                Person(login: "DiamondBond", role: "Q2 Pod, EQ Studio, Deck and Mixtape")
                ForEach(Acknowledgement.q2Projects) { project in
                    acknowledgementRow(project)
                }
            } header: {
                Text("Q2 Projects")
            } footer: {
                Text("Thanks to the Q2 Pod contributors and everyone who tests builds, reports bugs, and shares feedback.")
            }
            .listRowBackground(Color.rowBackgroundBase)

            Section("Acknowledgements") {
                ForEach(Acknowledgement.upstream) { project in
                    acknowledgementRow(project)
                }
            }
            .listRowBackground(Color.rowBackgroundBase)

            Section {
                Link("GNU General Public License v3.0", destination: URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")!)
                Link("Source Code", destination: URL(string: "https://github.com/js-surya/q2-eq-studio-ios")!)
            } header: {
                Text("Licence")
            } footer: {
                Text("Q2 Studio is an independent app for the Shanling Q2, released under GPL-3.0-only.")
            }
            .listRowBackground(Color.rowBackgroundBase)
        }
        .formStyle(.grouped)
        .basePalette()
        .clearOfLiveStatus()
        .navigationTitle("About")
    }

    private func acknowledgementRow(_ project: Acknowledgement) -> some View {
        Link(destination: project.url) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.title).font(.body.weight(.medium))
                    Text(project.detail).font(.footnote).foregroundStyle(.secondary)
                    if let licence = project.licence {
                        Text(licence).font(.caption2).foregroundStyle(.secondary)
                    }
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
}

/// A person, by their GitHub picture and name, and what they did; a tap opens their profile.
private struct Person: View {
    let login: String
    var name: String?
    let role: String

    var body: some View {
        Link(destination: URL(string: "https://github.com/\(login)")!) {
            HStack(spacing: 12) {
                Avatar(login: login, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(name ?? login).font(.body.weight(.semibold)).foregroundStyle(.primary)
                        if name != nil { Text(login).font(.footnote).foregroundStyle(.secondary) }
                    }
                    Text(role).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)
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
    let title, detail: String
    var licence: String? = nil
    let url: URL
    var id: String { title }

    static let q2Projects: [Acknowledgement] = [
        .init(title: "Q2 Pod", detail: "Community firmware for the Shanling Q2. It applies the live EQ and handles playback and remote input.",
              licence: "GPL-3.0", url: URL(string: "https://github.com/DiamondBond/q2-pod")!),
        .init(title: "EQ Studio", detail: "The Q2's EQ editor and API. The iPhone and iPad app adapts its EQ tools and uses its app icon.",
              licence: "GPL-3.0-only", url: URL(string: "https://github.com/DiamondBond/q2-eq-studio")!),
        .init(title: "Deck", detail: "The Q2 app behind Now Playing, Library, lyrics, the queue, and Live Q2. Its pairing can also connect EQ Studio.",
              licence: "GPL-3.0-only", url: URL(string: "https://github.com/DiamondBond/q2-deck")!),
        .init(title: "Mixtape", detail: "Generates mixes from the Q2's library. Deck brings those mixes and playlist saving into the app.",
              licence: "GPL-3.0", url: URL(string: "https://github.com/DiamondBond/q2-mixtape")!)
    ]

    static let upstream: [Acknowledgement] = [
        .init(title: "Q2 Theme Studio", detail: "Tyler (tyleree) built the EQ tools that EQ Studio adapted. Their logic is ported to Swift in EQCore.",
              licence: "GPL-3.0", url: URL(string: "https://tyleree.github.io/q2-themes/")!),
        .init(title: "AutoEq", detail: "Jaakko Pasanen's headphone and IEM presets use measurements from Crinacle, oratory1990, and other reviewers.",
              licence: "MIT", url: URL(string: "https://github.com/jaakkopasanen/AutoEq")!),
        .init(title: "squig.link", detail: "The reviewers and target authors whose measurements and curves appear in Response.",
              url: URL(string: "https://squig.link")!),
        .init(title: "File Browser", detail: "By group-a-study. EQ Studio and Deck build on its Q2 integration and sign-in code.",
              licence: "MIT", url: URL(string: "https://github.com/group-a-study/q2-filebrowser")!),
        .init(title: "PEQdB Studio", detail: "Inspired the layout and keyboard controls of EQ Studio's web editor.",
              url: URL(string: "https://peqdb.com/studio")!),
        .init(title: "ListenBrainz", detail: "Provides the recommendations and similar artists used by Mixtape's online mixes.",
              url: URL(string: "https://listenbrainz.org")!),
        .init(title: "MusicBrainz", detail: "Provides artist names for Mixtape's Similar Artists mixes.",
              url: URL(string: "https://musicbrainz.org")!)
    ]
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
            .onAppear { if studio.showSettings { open = true; studio.showSettings = false } }
    }
}
