// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// The times under the progress bar, with the song's format between them, as Apple Music's quality
/// badge (#20). Tapping the badge adds the kbps.
struct DeckTimeRow: View {
    let elapsed: String
    let remaining: String
    let format: DeckAudioFormat?
    @State private var detailed = false

    var body: some View {
        HStack {
            Text(elapsed)
            Spacer(minLength: 8)
            Text("−" + remaining)
                .accessibilityLabel("\(remaining) remaining")
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .overlay {
            if let format, !format.short.isEmpty {
                Button { detailed.toggle() } label: {
                    Text(detailed ? format.description : format.short)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.fill.tertiary, in: .rect(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 52)  // clear of the times
                .accessibilityLabel(format.description)
                .accessibilityHint("Shows the bitrate")
            }
        }
    }
}

/// "Lyrics from LRCLIB" under lyrics that came from it.
struct LRCLIBCredit: View {
    var body: some View {
        Text("Lyrics from LRCLIB")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
    }
}

/// Lyrics over SyncLink, in place of the cover: the line playing marked and kept in view, a tap on a
/// timed line seeks there.
struct SyncLinkLyricsList: View {
    let lyrics: DeckLyrics
    let source: SongLyrics.Source
    let positionMs: Int
    let seek: (Int) -> Void
    @Environment(\.deckAccent) private var deckAccent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var current: Int? {
        guard lyrics.synced else { return nil }
        return lyrics.lines.lastIndex { $0.ms <= positionMs }
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(lyrics.lines.indices, id: \.self) { index in
                        let line = lyrics.lines[index]
                        let active = current == index
                        Button { if lyrics.synced { seek(line.ms) } } label: {
                            Text(line.text)
                                // as Wi-Fi's and Apple Music's: one weight, the line playing bright (#19)
                                .font(.system(.title2, weight: .bold))
                                .foregroundStyle(Color.primary.opacity(!lyrics.synced || active ? 1 : 0.5))
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 14)
                                .overlay(alignment: .leading) {
                                    if active { Capsule().fill(deckAccent).frame(width: 3).accessibilityHidden(true) }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!lyrics.synced)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .id(index)
                    }
                    if source == .lrclib { LRCLIBCredit() }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: current) { _, line in
                guard let line else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                    reader.scrollTo(line, anchor: UnitPoint(x: 0.5, y: 0.35))
                }
            }
            .onAppear { if let current { reader.scrollTo(current, anchor: UnitPoint(x: 0.5, y: 0.35)) } }
        }
    }
}
