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
                RadialGradient(colors: [Color.accentColor.opacity(0.13), Color(uiColor: .systemBackground)],
                               center: .top, startRadius: 15, endRadius: 490).ignoresSafeArea()
            }
            .navigationTitle(expandsLyrics ? "Lyrics" : "Now Playing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Up Next", systemImage: "list.bullet") { showsQueue = true }
                        .labelStyle(.iconOnly)
                        .disabled(deck.link == nil)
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
                    .frame(maxWidth: 320)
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
            Text(track.artist).font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func previewLyrics(position: Int) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy) { expandsLyrics = true }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Lyrics", systemImage: "quote.bubble")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.caption)
                }
                .foregroundStyle(Color.accentColor)
                if let lines = deck.lyrics?.lines, !lines.isEmpty {
                    let current = activeLine(position: position) ?? 0
                    ForEach(current..<min(current + 3, lines.count), id: \.self) { index in
                        Text(lines[index].text)
                            .font(.body.weight(deck.lyrics?.synced == true && index == current ? .semibold : .regular))
                            .foregroundStyle(index == current ? .primary : .secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else { lyricsPlaceholder }
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .disabled(deck.lyrics?.lines.isEmpty != false)
        .accessibilityHint("Opens all lyrics")
    }

    private func expandedLyrics(position: Int, follow: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Button("Show Cover", systemImage: "chevron.down") {
                    withAnimation(reduceMotion ? nil : .snappy) { expandsLyrics = false }
                }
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
                        let title = Text(line.text)
                            .font(.system(.title3, design: .rounded, weight: current == index ? .bold : .medium))
                            .foregroundStyle(current == index || !lyrics.synced ? .primary : .secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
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
            HStack(spacing: 36) {
                transport("Previous", "backward.fill", "prev")
                transport(playing ? "Pause" : "Play", playing ? "pause.fill" : "play.fill", "toggle", primary: true)
                transport("Next", "forward.fill", "next")
            }
            .disabled(!deck.online)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
    }

    private func transport(_ title: String, _ icon: String, _ op: String, primary: Bool = false) -> some View {
        Button(title, systemImage: icon) { Task { await deck.send(DeckCommand(op: op)) } }
            .labelStyle(.iconOnly)
            .font(primary ? .title : .title3)
            .frame(width: primary ? 62 : 44, height: primary ? 52 : 44)
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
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
