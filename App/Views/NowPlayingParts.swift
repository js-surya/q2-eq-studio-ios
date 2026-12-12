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
    /// a tap on the lyrics, which brings back controls that stepped aside
    var onTouch: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// as Wi-Fi's and Apple Music's: scrolled by hand, every line comes into focus; the lyrics follow
    /// the song again at the next line once left alone for 3 s
    @State private var follows = true
    @State private var lastScroll = Date.distantPast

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
                            lineText(line.text, distance: lyrics.synced ? current.map { abs($0 - index) } : 0)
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
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 17)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 28)
                }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in
                if lyrics.synced { follows = false }
                lastScroll = Date()
            })
            .simultaneousGesture(TapGesture().onEnded { onTouch() })
            .onChange(of: current) { _, line in
                if !follows, Date().timeIntervalSince(lastScroll) > 3 {
                    withAnimation(.easeOut(duration: 0.3)) { follows = true }
                }
                guard follows, let line else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                    reader.scrollTo(line, anchor: UnitPoint(x: 0.5, y: 0.35))
                }
            }
            .onAppear { if let current { reader.scrollTo(current, anchor: UnitPoint(x: 0.5, y: 0.35)) } }
        }
    }

    /// Wi-Fi's lyric line: one size and weight, dimmer and blurrier the further from the one playing.
    /// The blur changes at once and only the opacity animates: an animating blur is redrawn on the CPU
    /// each frame, the stutter of #19.
    private func lineText(_ text: String, distance: Int?) -> some View {
        let depth = reduceTransparency ? 0 : min(distance ?? 0, 4)
        let opacity = [1.0, 0.55, 0.45, 0.38, 0.32]
        let blur: [CGFloat] = follows ? [0, 2.5, 4, 5, 6] : [0, 0, 0, 0, 0]
        return Text(text)
            .font(.system(.title, weight: .bold))
            .multilineTextAlignment(.leading)
            .blur(radius: blur[depth])
            .transaction { $0.animation = nil }
            .opacity(opacity[depth])
            .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: depth)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
    }
}
