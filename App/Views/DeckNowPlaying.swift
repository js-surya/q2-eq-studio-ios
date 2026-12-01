// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

struct DeckCover: View {
    let image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16).fill(.quaternary)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").imageScale(.large).foregroundStyle(.secondary)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityHidden(true)
    }
}

struct DeckNowPlaying: View {
    let deck: DeckSession
    var workspace: Binding<StudioWorkspace>?
    var openLibrary: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandsLyrics = false
    @State private var followsLyrics = true
    @State private var showsQueue = false
    @State private var showsOutput = false
    @State private var scrub: Double?

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let position = scrub.map(Int.init) ?? deck.position()
                if let track = deck.track {
                    VStack(spacing: 0) {
                        if expandsLyrics {
                            HStack(spacing: 12) {
                                DeckCover(image: deck.cover).frame(width: 50, height: 50)
                                titles(track, compact: true)
                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: 500, alignment: .leading)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 10)
                        }
                        GeometryReader { space in
                            ScrollViewReader { reader in
                                ScrollView {
                                    playerContent(track, position: position,
                                                  artworkSize: min(390, max(140, space.size.height * 0.61)),
                                                  follow: {
                                        followsLyrics = true
                                        scrollToLyric(activeLine(position: position), using: reader)
                                    })
                                }
                                .scrollBounceBehavior(.basedOnSize)
                                .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in
                                    if expandsLyrics { followsLyrics = false }
                                })
                                .onChange(of: activeLine(position: position)) { _, line in
                                    if expandsLyrics && followsLyrics { scrollToLyric(line, using: reader) }
                                }
                                .onChange(of: expandsLyrics) { _, open in
                                    if open {
                                        followsLyrics = true
                                        scrollToLyric(activeLine(position: position), using: reader)
                                    }
                                }
                            }
                        }
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) { controls(position: position) }
                } else {
                    ContentUnavailableView("Nothing Playing", systemImage: "play.circle",
                                           description: Text(deck.playbackIssue ?? "Choose a song from your Q2 library."))
                }
            }
            .background { artworkBackdrop }
            .navigationTitle(expandsLyrics ? "Lyrics" : "Now Playing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if let workspace {
                    ToolbarItem(placement: .principal) { WorkspaceSwitcher(workspace: workspace) }
                }
                if let openLibrary {
                    ToolbarItem(placement: .primaryAction) {
                        Menu("Deck Options", systemImage: "ellipsis") {
                            Button("Library", systemImage: "square.stack", action: openLibrary)
                        }
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close Player", systemImage: "chevron.down") { dismiss() }
                            .labelStyle(.iconOnly)
                    }
                }
            }
            .sheet(isPresented: $showsQueue) { DeckQueueView(deck: deck) }
            .sheet(isPresented: $showsOutput) { outputDetails }
            .onChange(of: deck.mediaID) { scrub = nil; followsLyrics = true }
            .onChange(of: deck.online) { if !deck.online { scrub = nil } }
            .alert("Deck", isPresented: Binding(get: { deck.commandIssue != nil }, set: { if !$0 { deck.commandIssue = nil } })) {
                Button("OK") { deck.commandIssue = nil }
            } message: { Text(deck.commandIssue ?? "") }
        }
    }

    private var artworkBackdrop: some View {
        let surface = Color(uiColor: .systemBackground)
        return GeometryReader { space in
            ZStack {
                surface
                if let cover = deck.cover {
                    Image(uiImage: cover)
                        .resizable()
                        .scaledToFill()
                        .frame(width: space.size.width, height: space.size.height)
                        .clipped()
                        .scaleEffect(1.16)
                        .blur(radius: 56)
                        .saturation(0.82)
                        .opacity(colorScheme == .dark ? 0.52 : 0.31)
                } else {
                    RadialGradient(colors: [Color.accentColor.opacity(0.24), .clear],
                                   center: .top, startRadius: 0, endRadius: 440)
                }
                LinearGradient(stops: [
                    .init(color: surface.opacity(0.32), location: 0),
                    .init(color: surface.opacity(0.13), location: 0.25),
                    .init(color: surface.opacity(0.68), location: 0.68),
                    .init(color: surface, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
            .frame(width: space.size.width, height: space.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func playerContent(_ track: DeckTrack, position: Int, artworkSize: CGFloat,
                               follow: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if expandsLyrics {
                expandedLyrics(position: position, follow: follow)
            } else {
                DeckCover(image: deck.cover)
                    .frame(maxWidth: artworkSize)
                    .shadow(color: Color.black.opacity(0.24), radius: 22, y: 12)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 6)
                titles(track)
                previewLyrics(position: position)
            }
        }
        .frame(maxWidth: 500)
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
    }

    private func scrollToLyric(_ line: Int?, using reader: ScrollViewProxy) {
        guard let line else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
            reader.scrollTo(line, anchor: .center)
        }
    }

    private func titles(_ track: DeckTrack, compact: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(track.title).font(.system(compact ? .headline : .title2, design: .rounded, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text(track.artist).font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func previewLyrics(position: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let lyrics = deck.lyrics, !lyrics.lines.isEmpty {
                let current = activeLine(position: position)
                let first = current ?? 0
                ForEach(first..<min(first + 3, lyrics.lines.count), id: \.self) { index in
                    let line = lyricText(lyrics.lines[index].text, active: index == current, synced: lyrics.synced)
                    if lyrics.synced {
                        Button { seek(lyrics.lines[index].ms) } label: { line }
                            .buttonStyle(.plain)
                            .disabled(!deck.online)
                            .accessibilityHint("Seeks to this line")
                            .accessibilityAddTraits(index == current ? .isSelected : [])
                    } else { line }
                }
            } else { lyricsPlaceholder }
        }
    }

    private func lyricText(_ text: String, active: Bool, synced: Bool) -> some View {
        Text(text)
            .font(.system(expandsLyrics ? .title : .title3, design: .rounded, weight: active ? .bold : .medium))
            .foregroundStyle(active || !synced ? .primary : .secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 14)
            .overlay(alignment: .leading) {
                if active {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: 3)
                        .accessibilityHidden(true)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
    }

    private func toggleLyrics() {
        withAnimation(reduceMotion ? nil : .snappy) { expandsLyrics.toggle() }
    }

    private func expandedLyrics(position: Int, follow: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Button("Show Cover", systemImage: "chevron.down") { toggleLyrics() }
                if !followsLyrics, deck.lyrics?.synced == true {
                    Spacer()
                    Button("Follow Lyrics", systemImage: "location") { follow() }
                }
            }
            .buttonStyle(.borderless)
            if let lyrics = deck.lyrics, !lyrics.lines.isEmpty {
                let current = activeLine(position: position)
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(lyrics.lines.indices, id: \.self) { index in
                        let line = lyrics.lines[index]
                        let title = lyricText(line.text, active: current == index, synced: lyrics.synced)
                        if lyrics.synced {
                            Button { seek(line.ms) } label: { title }
                                .buttonStyle(.plain).disabled(!deck.online)
                                .accessibilityHint("Seeks to this line")
                                .accessibilityAddTraits(current == index ? .isSelected : [])
                                .id(index)
                        } else { title }
                    }
                }
            } else { lyricsPlaceholder }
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

    private func controls(position: Int) -> some View {
        let duration = max(0, deck.playback?.lenMs ?? 0)
        let playing = deck.playback?.status == "playing"
        return VStack(spacing: 10) {
            if let issue = deck.playbackIssue {
                Text(issue).font(.footnote).foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { min(Double(position), Double(max(1, duration))) }, set: { scrub = $0 }),
                   in: 0...Double(max(1, duration)), onEditingChanged: { editing in
                if !editing, let scrub { seek(Int(scrub)); self.scrub = nil }
            })
            .disabled(!deck.online || duration == 0)
            .accessibilityLabel("Playback position")
            HStack {
                Text(time(position))
                Spacer()
                Text("−" + time(max(0, duration - position)))
                    .accessibilityLabel("\(time(max(0, duration - position))) remaining")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            transportButtons(playing: playing)
            HStack(spacing: 8) {
                lyricsButton.frame(maxWidth: .infinity)
                outputButton.frame(maxWidth: .infinity)
                queueButton.frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 2)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .background {
            let surface = Color(uiColor: .systemBackground)
            LinearGradient(colors: [surface.opacity(0.90), surface], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private var outputButton: some View {
        Button {
            showsOutput = true
        } label: {
            ViewThatFits(in: .horizontal) {
                Label("Q2", systemImage: "hifispeaker")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "hifispeaker")
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
        .accessibilityLabel("Q2 Output")
    }

    private var outputDetails: some View {
        NavigationStack {
            List {
                LabeledContent("Player", value: "Shanling Q2")
                LabeledContent("Output", value: outputName)
                Text("Change the audio output on your Q2.")
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("Q2 Output")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { showsOutput = false } }
            }
        }
        .presentationDetents([.medium, .large])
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
        Button(expandsLyrics ? "Show Cover" : "Expand Lyrics",
               systemImage: expandsLyrics ? "quote.bubble.fill" : "quote.bubble") { toggleLyrics() }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .font(.title3)
            .foregroundStyle(Color.accentColor)
            .frame(width: 44, height: 44)
            .disabled(!expandsLyrics && deck.lyrics?.lines.isEmpty != false)
    }

    private var queueButton: some View {
        Button("Up Next", systemImage: "list.bullet") { showsQueue = true }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .font(.title3)
            .frame(width: 44, height: 44)
            .disabled(deck.link == nil)
    }

    private func transportButtons(playing: Bool) -> some View {
        HStack(spacing: 16) {
            transport("Previous", "backward.fill", "prev")
            transport(playing ? "Pause" : "Play", playing ? "pause.fill" : "play.fill", "toggle", primary: true)
            transport("Next", "forward.fill", "next")
        }
        .frame(maxWidth: 320)
        .frame(maxWidth: .infinity)
        .disabled(!deck.online)
    }

    private func transport(_ title: String, _ icon: String, _ op: String, primary: Bool = false) -> some View {
        Button(title, systemImage: icon) { Task { await deck.send(DeckCommand(op: op)) } }
            .labelStyle(.iconOnly)
            .font(.system(size: primary ? 29 : 23, weight: .semibold))
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .contentShape(Rectangle())
            .buttonStyle(.plain)
    }

    private func time(_ milliseconds: Int) -> String {
        let seconds = max(0, milliseconds / 1000)
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }

    private func seek(_ milliseconds: Int) {
        Task { await deck.send(DeckCommand(op: "seek", ms: milliseconds)) }
    }
}

private struct DeckQueueView: View {
    let deck: DeckSession
    @Environment(\.dismiss) private var dismiss
    @State private var queue: DeckQueue?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if let queue {
                    if queue.items.isEmpty {
                        ContentUnavailableView("Queue Is Empty", systemImage: "list.bullet")
                    } else {
                        List(queue.items) { track in
                            Button {
                                awaitJump(track.i)
                            } label: {
                                DeckRow(title: track.title, subtitle: track.artist,
                                        icon: track.i == queue.pos ? "play.fill" : "music.note")
                            }
                            .disabled(!deck.online)
                        }
                    }
                } else if let error {
                    ContentUnavailableView("Queue Unavailable", systemImage: "list.bullet", description: Text(error))
                } else {
                    ProgressView("Loading queue…")
                }
            }
            .navigationTitle("Up Next")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .task {
                guard let client = deck.client else { return }
                do { queue = try await client.queue() }
                catch is CancellationError {} catch { self.error = error.localizedDescription }
            }
        }
    }

    private func awaitJump(_ index: Int) {
        Task {
            await deck.send(DeckCommand(op: "jump", index: index))
            dismiss()
        }
    }
}
