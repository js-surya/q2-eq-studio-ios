// SPDX-License-Identifier: GPL-3.0-only
import ActivityKit
import SwiftUI
import WidgetKit

@main
struct DeckWidgets: WidgetBundle {
    var body: some Widget {
        DeckActivityWidget()
        DeckPlayPauseControl()
        DeckNextTrackControl()
        DeckPrevTrackControl()
        DeckFavouriteControl()
        DeckOpenAppControl()
    }
}

struct DeckActivityWidget: Widget {
    private let deckURL = URL(string: "q2studio://deck")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DeckActivityAttributes.self) { context in
            panel(context, artworkSize: 48)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background {
                    LinearGradient(
                        colors: [accentColor(context).opacity(0.18), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
                .activityBackgroundTint(.black.opacity(0.7))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(deckURL)
        } dynamicIsland: { context in
            let accent = accentColor(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    panel(context, artworkSize: 46, spacing: 10)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 6)
                }
            } compactLeading: {
                if context.state.title != nil {
                    artwork(context, size: 22)
                        .accessibilityLabel("Q2 Studio")
                } else {
                    Image(systemName: "ipod")
                        .foregroundStyle(accent)
                        .accessibilityLabel("Q2 Studio")
                }
            } compactTrailing: {
                statusIcon(context, accent: accent)
            } minimal: {
                statusIcon(context, accent: accent)
            }
            .keylineTint(accent)
            .widgetURL(deckURL)
        }
    }

    private func panel(_ context: ActivityViewContext<DeckActivityAttributes>,
                       artworkSize: CGFloat, spacing: CGFloat = 12) -> some View {
        let accent = accentColor(context)
        return VStack(spacing: spacing) {
            HStack(spacing: 12) {
                heroArtwork(context, size: artworkSize)
                    .accessibilityHidden(true)
                details(context)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 10) {
                    favouriteButton(context, accent: accent)
                    statusIcon(context, accent: accent)
                }
            }
            progressBar(context, accent: accent)
            transportBar(context)
        }
    }

    @ViewBuilder
    private func heroArtwork(_ context: ActivityViewContext<DeckActivityAttributes>, size: CGFloat) -> some View {
        if context.state.title != nil {
            artwork(context, size: size)
        } else {
            Image(systemName: "ipod")
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(accentColor(context))
                .frame(width: size, height: size)
                .background(.white.opacity(0.12), in: .rect(cornerRadius: size * 0.24, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .strokeBorder(.white.opacity(0.16), lineWidth: 0.5)
                }
        }
    }

    private func artwork(_ context: ActivityViewContext<DeckActivityAttributes>, size: CGFloat) -> some View {
        let radius = max(5, size * 0.24)
        return Group {
            if let data = context.state.artwork, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill().privacySensitive()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: size, height: size)
                    .background(.white.opacity(0.12))
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
        }
    }

    private func details(_ context: ActivityViewContext<DeckActivityAttributes>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let title = context.state.title {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .privacySensitive()
                if let artist = context.state.artist, !artist.isEmpty {
                    Text(artist)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                        .privacySensitive()
                } else {
                    Text(context.state.isBluetooth == true ? "SyncLink Bluetooth" : "Q2 Studio")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            } else {
                Text("Q2 Connected")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(context.state.isBluetooth == true ? "SyncLink Bluetooth" : "Q2 Studio")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.68))
            }
        }
    }

    @ViewBuilder
    private func favouriteButton(_ context: ActivityViewContext<DeckActivityAttributes>, accent: Color) -> some View {
        if let favourite = context.state.isFavourite, let id = context.state.trackID {
            Button(intent: DeckPlaybackIntent(.favourite, trackID: id, isBluetooth: context.state.isBluetooth)) {
                Image(systemName: favourite ? "heart.fill" : "heart")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(favourite ? accent : .white.opacity(0.72))
                    .frame(width: 34, height: 34)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(favourite ? "Remove from Favourites" : "Add to Favourites")
        }
    }

    @ViewBuilder
    private func progressBar(_ context: ActivityViewContext<DeckActivityAttributes>, accent: Color) -> some View {
        if context.state.title != nil {
            if context.state.isPlaying, let start = context.state.startDate, let end = context.state.endDate, end > start {
                HStack(spacing: 8) {
                    Text(timerInterval: start...end, countsDown: false)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(width: 40, alignment: .leading)
                    ProgressView(timerInterval: start...end, countsDown: false) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .progressViewStyle(.linear)
                    .frame(maxWidth: .infinity)
                    .tint(accent)
                    HStack(spacing: 0) {
                        Text("-")
                        Text(timerInterval: start...end, countsDown: true)
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(width: 46, alignment: .trailing)
                }
            } else if let elapsed = context.state.elapsedSeconds, let duration = context.state.durationSeconds,
                      duration > 0 {
                let clamped = min(max(0, elapsed), duration)
                let remaining = max(0, duration - clamped)
                HStack(spacing: 8) {
                    Text(formatTime(clamped))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                        .layoutPriority(1)
                    ProgressView(value: Double(clamped), total: Double(duration))
                        .progressViewStyle(.linear)
                        .frame(maxWidth: .infinity)
                        .tint(accent.opacity(0.75))
                    Text("-\(formatTime(remaining))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                        .layoutPriority(1)
                }
            }
        }
    }

    private func formatTime(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    @ViewBuilder
    private func transportBar(_ context: ActivityViewContext<DeckActivityAttributes>) -> some View {
        if context.state.title != nil {
            HStack(spacing: 0) {
                control("Previous Track", symbol: "backward.fill", action: .prev,
                        isBluetooth: context.state.isBluetooth)
                control(
                    context.state.isPlaying ? "Pause" : "Play",
                    symbol: context.state.isPlaying ? "pause.fill" : "play.fill",
                    action: .toggle,
                    primary: true,
                    isBluetooth: context.state.isBluetooth
                )
                control("Next Track", symbol: "forward.fill", action: .next,
                        isBluetooth: context.state.isBluetooth)
            }
            .frame(maxWidth: .infinity)
        } else {
            Button(intent: DeckPlaybackIntent(.disconnect, isBluetooth: context.state.isBluetooth)) {
                Label("Disconnect", systemImage: "link.badge.minus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background(.white.opacity(0.14), in: .capsule)
                    .overlay { Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5) }
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
        }
    }

    private func control(_ title: String, symbol: String, action: DeckActivityAction, primary: Bool = false,
                         isBluetooth: Bool? = nil) -> some View {
        Button(intent: DeckPlaybackIntent(action, isBluetooth: isBluetooth)) {
            Image(systemName: symbol)
                .font(.system(size: primary ? 26 : 19, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func statusIcon(_ context: ActivityViewContext<DeckActivityAttributes>, accent: Color) -> some View {
        let symbol: String
        let label: String
        if context.state.title == nil {
            symbol = context.state.isBluetooth == true ? "antenna.radiowaves.left.and.right" : "link"
            label = "Q2 connected"
        } else if context.state.isPlaying {
            symbol = "music.note"
            label = "Playing on Q2"
        } else {
            symbol = "pause.fill"
            label = "Paused on Q2"
        }
        return Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(accent)
            .accessibilityLabel(label)
    }

    private func accentColor(_ context: ActivityViewContext<DeckActivityAttributes>) -> Color {
        guard let hex = context.state.accentHex?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return Color(red: 0.431, green: 0.643, blue: 1.0)
        }
        let cleaned = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard cleaned.count == 6, let value = Int(cleaned, radix: 16) else {
            return Color(red: 0.431, green: 0.643, blue: 1.0)
        }
        let r = Double((value >> 16) & 0xff) / 255.0
        let g = Double((value >> 8) & 0xff) / 255.0
        let b = Double(value & 0xff) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}

struct DeckPlayPauseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "me.suryajs.eqstudio.control.toggle") {
            ControlWidgetButton(action: DeckPlaybackIntent(.toggle)) {
                Label("Play / Pause Q2", systemImage: "playpause.fill")
            }
        }
        .displayName("Q2 Play / Pause")
        .description("Toggle playback on your connected Q2.")
    }
}

struct DeckNextTrackControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "me.suryajs.eqstudio.control.next") {
            ControlWidgetButton(action: DeckPlaybackIntent(.next)) {
                Label("Next Track", systemImage: "forward.fill")
            }
        }
        .displayName("Q2 Next Track")
        .description("Skip to the next song on your Q2.")
    }
}

struct DeckPrevTrackControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "me.suryajs.eqstudio.control.prev") {
            ControlWidgetButton(action: DeckPlaybackIntent(.prev)) {
                Label("Previous Track", systemImage: "backward.fill")
            }
        }
        .displayName("Q2 Previous Track")
        .description("Restart or go back a song on your Q2.")
    }
}

struct DeckFavouriteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "me.suryajs.eqstudio.control.favourite") {
            ControlWidgetButton(action: DeckPlaybackIntent(.favourite)) {
                Label("Favourite Song", systemImage: "heart.fill")
            }
        }
        .displayName("Q2 Favourite")
        .description("Toggle the playing song in My Favourites on your Q2.")
    }
}

struct DeckOpenAppControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "me.suryajs.eqstudio.control.open") {
            ControlWidgetButton(action: OpenDeckIntent()) {
                Label("Open Q2 Deck", systemImage: "ipod")
            }
        }
        .displayName("Open Q2 Deck")
        .description("Jump straight into Deck playback and library.")
    }
}
