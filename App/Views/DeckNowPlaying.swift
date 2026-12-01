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
    var openLibrary: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandsLyrics = false
    @State private var followsLyrics = true
    @State private var showsQueue = false
    @State private var scrub: Double?

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let position = scrub.map(Int.init) ?? deck.position()
                if let track = deck.track {
                    ScrollViewReader { reader in
                        ScrollView {
                            playerContent(track, position: position, follow: {
                                followsLyrics = true
                                scrollToLyric(activeLine(position: position), using: reader)
                            })
                        }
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
                    .safeAreaInset(edge: .bottom, spacing: 0) { controls(position: position) }
                } else {
                    ContentUnavailableView("Nothing Playing", systemImage: "play.circle",
                                           description: Text(deck.playbackIssue ?? "Choose a song from your Q2 library."))
                }
            }
            .background {
                ZStack {
                    Color(uiColor: .systemBackground)
                    LinearGradient(colors: [Color.accentColor.opacity(0.19), .clear],
                                   startPoint: .topTrailing, endPoint: .bottomLeading)
                }
                .ignoresSafeArea()
            }
            .navigationTitle(expandsLyrics ? "Lyrics" : "Deck")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let openLibrary {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Library", systemImage: "square.stack", action: openLibrary)
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close Player", systemImage: "chevron.down") { dismiss() }
                            .labelStyle(.iconOnly)
                    }
                }
            }
            .sheet(isPresented: $showsQueue) { DeckQueueView(deck: deck) }
            .onChange(of: deck.mediaID) { scrub = nil; followsLyrics = true }
            .onChange(of: deck.online) { if !deck.online { scrub = nil } }
            .alert("Deck", isPresented: Binding(get: { deck.commandIssue != nil }, set: { if !$0 { deck.commandIssue = nil } })) {
                Button("OK") { deck.commandIssue = nil }
            } message: { Text(deck.commandIssue ?? "") }
        }
    }

    private func playerContent(_ track: DeckTrack, position: Int, follow: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            if expandsLyrics {
                HStack(spacing: 14) {
                    DeckCover(image: deck.cover).frame(width: 68, height: 68)
                    titles(track)
                }
                expandedLyrics(position: position, follow: follow)
            } else {
                DeckCover(image: deck.cover)
                    .frame(maxWidth: 410)
                    .shadow(color: Color.black.opacity(0.18), radius: 16, y: 8)
                    .frame(maxWidth: .infinity)
                titles(track)
                previewLyrics(position: position)
            }
        }
        .frame(maxWidth: 500)
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
    }

    private func scrollToLyric(_ line: Int?, using reader: ScrollViewProxy) {
        guard let line else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
            reader.scrollTo(line, anchor: .center)
        }
    }

    private func titles(_ track: DeckTrack) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(track.title).font(.system(.title2, design: .rounded, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text(track.artist).font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func previewLyrics(position: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack {
                Text("Lyrics")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Expand Lyrics", systemImage: "arrow.up.left.and.arrow.down.right") {
                    toggleLyrics()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .disabled(deck.lyrics?.lines.isEmpty != false)
            }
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
                Text(time(duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    lyricsButton
                    Spacer(minLength: 4)
                    transportButtons(playing: playing)
                    Spacer(minLength: 4)
                    queueButton
                }
                VStack(spacing: 4) {
                    transportButtons(playing: playing)
                    HStack { lyricsButton; Spacer(); queueButton }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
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
        HStack(spacing: 12) {
            transport("Previous", "backward.fill", "prev")
            transport(playing ? "Pause" : "Play", playing ? "pause.fill" : "play.fill", "toggle", primary: true)
            transport("Next", "forward.fill", "next")
        }
        .padding(.horizontal, 6)
        .glassEffect(.regular, in: .capsule)
        .disabled(!deck.online)
    }

    private func transport(_ title: String, _ icon: String, _ op: String, primary: Bool = false) -> some View {
        Button(title, systemImage: icon) { Task { await deck.send(DeckCommand(op: op)) } }
            .labelStyle(.iconOnly)
            .font(primary ? .title : .title3)
            .frame(width: primary ? 62 : 44, height: primary ? 52 : 44)
            .buttonStyle(.plain)
            .contentShape(Rectangle())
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
