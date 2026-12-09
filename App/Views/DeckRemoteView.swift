// SPDX-License-Identifier: GPL-3.0-only
import Compression
import SwiftUI

struct DeckRemoteView: View {
    let client: DeckClient
    let output: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @State private var image: CGImage?
    @State private var screenOff = false
    @State private var isLive = false
    @State private var error: String?
    @State private var retry = 0
    @State private var input = DeckRemoteInput()
    @State private var touchPoint: CGPoint?
    @State private var heldKey: String?
    @State private var wheelAngle: Double?
    @State private var wheelRemainder = 0.0
    @State private var wheelFeedback = 0

    private enum Layout {
        case single
        case sideBySide(leftWidth: CGFloat, gap: CGFloat)
        case stacked(topHeight: CGFloat, gap: CGFloat)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { space in
                layoutContent(for: layout(in: space), size: space.size)
            }
            .navigationTitle("Q2 Remote")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .settingsButton()
            .task(id: scenePhase == .active ? retry : nil) {
                if scenePhase == .active { await monitor() }
            }
            .onChange(of: scenePhase) {
                if scenePhase != .active {
                    endTouch()
                    endHeldKey()
                }
            }
            .onDisappear {
                endTouch()
                endHeldKey()
            }
            .sensoryFeedback(.selection, trigger: wheelFeedback)
            .alert("Q2 Remote", isPresented: Binding(get: { input.error != nil }, set: { if !$0 { input.error = nil } })) {
                Button("OK") { input.error = nil }
            } message: { Text(input.error ?? "") }
        }
    }

    private func layout(in space: GeometryProxy) -> Layout {
        guard Orientations.usesAdaptiveDeckLayout else { return .single }
        if let fold = Orientations.activeInteriorFold(space) {
            if fold.height > fold.width {
                return .sideBySide(leftWidth: fold.minX, gap: fold.width)
            }
            return .stacked(topHeight: fold.minY, gap: fold.height)
        }
        let window = Orientations.windowSize() ?? space.size
        if space.size.width >= 700, window.width > window.height * 1.15 {
            return .sideBySide(leftWidth: (space.size.width * 0.52).rounded(), gap: 24)
        }
        return .single
    }

    @ViewBuilder private func layoutContent(for layout: Layout, size: CGSize) -> some View {
        switch layout {
        case .single:
            ScrollView {
                VStack(spacing: 20) {
                    device
                    outputRow
                }
                .frame(maxWidth: 390)
                .padding(20)
                .frame(maxWidth: .infinity, minHeight: size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)

        case let .sideBySide(leftWidth, gap):
            let rightWidth = max(0, size.width - leftWidth - gap)
            let screenWidth = max(160, min(440, leftWidth - 40, (size.height - 96) * 375 / 320))
            let wheelSize = max(160, min(300, rightWidth - 72, size.height - 72))
            HStack(spacing: 0) {
                VStack(spacing: 16) {
                    bezelScreen(cornerRadius: screenWidth * 0.109, inset: screenWidth * 0.031)
                        .frame(width: screenWidth)
                    outputRow
                        .frame(maxWidth: screenWidth)
                }
                .frame(width: leftWidth, height: size.height)
                Color.clear.frame(width: gap).accessibilityHidden(true)
                wheelPad(size: wheelSize)
                    .frame(width: rightWidth, height: size.height)
            }

        case let .stacked(topHeight, gap):
            let bottomHeight = max(0, size.height - topHeight - gap)
            let screenWidth = max(160, min(420, size.width - 48, (topHeight - 28) * 375 / 320))
            let wheelSize = max(140, min(280, size.width - 72, bottomHeight - 84))
            VStack(spacing: 0) {
                bezelScreen(cornerRadius: screenWidth * 0.109, inset: screenWidth * 0.031)
                    .frame(width: screenWidth)
                    .frame(maxWidth: .infinity)
                    .frame(height: topHeight)
                Color.clear.frame(height: gap).accessibilityHidden(true)
                VStack(spacing: 14) {
                    wheelPad(size: wheelSize)
                    outputRow
                        .frame(maxWidth: 390)
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity)
                .frame(height: bottomHeight)
            }
        }
    }

    private var outputRow: some View {
        LabeledContent("Q2 Output", value: output)
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }

    // The control layout follows Diamond Bond's q2-deck (GPL-3.0-only).
    private var device: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            VStack(spacing: 0) {
                bezelScreen(cornerRadius: width * 0.109, inset: width * 0.031)
                wheel(size: width * 0.67)
                    .padding(.top, width * 0.036)
                    .padding(.bottom, width * 0.051)
                    .opacity(isLive ? 1 : 0.45)
                    .disabled(!isLive)
            }
            .padding(.horizontal, width * 0.024)
            .padding(.top, width * 0.021)
            .frame(width: width, height: proxy.size.height, alignment: .top)
            .background { chassisBackground(cornerRadius: width * 0.116, shadowOffset: width * 0.012) }
        }
        .aspectRatio(50.0 / 80.0, contentMode: .fit)
    }

    private func bezelScreen(cornerRadius: CGFloat, inset: CGFloat) -> some View {
        let bezel = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return screen
            .padding(inset)
            .background {
                bezel.fill(.black)
                    .overlay {
                        bezel.strokeBorder(
                            LinearGradient(colors: [.white.opacity(0.42), .clear, .white.opacity(0.14)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 1.5
                        )
                    }
                    .shadow(color: .black.opacity(0.82), radius: 2.5, y: 3)
            }
    }

    private func wheelPad(size: CGFloat) -> some View {
        wheel(size: size)
            .opacity(isLive ? 1 : 0.45)
            .disabled(!isLive)
            .padding(size * 0.09)
            .background { chassisBackground(cornerRadius: size * 0.18, shadowOffset: 4) }
    }

    private func chassisBackground(cornerRadius: CGFloat, shadowOffset: CGFloat) -> some View {
        let chassis = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return ZStack {
            chassis.fill(Color(white: 0.075))
                .offset(y: shadowOffset)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.65 : 0.27), radius: 16, y: 12)
            chassis.fill(
                LinearGradient(stops: [
                    .init(color: Color(white: 0.33), location: 0),
                    .init(color: Color(white: 0.24), location: 0.13),
                    .init(color: Color(white: 0.27), location: 0.48),
                    .init(color: Color(white: 0.17), location: 1),
                ], startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            .overlay {
                chassis.strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.05), .black.opacity(0.82)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2
                )
            }
        }
    }

    private var screen: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                if let error {
                    VStack(spacing: 8) {
                        Text("Q2 Screen Unavailable").font(.headline)
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                        Button("Retry") { retry += 1 }
                            .buttonStyle(.glass)
                    }
                    .multilineTextAlignment(.center)
                    .padding(16)
                    .environment(\.colorScheme, .dark)
                } else if let image {
                    Image(decorative: image, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                } else if screenOff {
                    Button("Wake Q2") { send(.init(op: "wake")) }
                        .buttonStyle(.glass)
                        .environment(\.colorScheme, .dark)
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                guard isLive, image != nil else { return }
                let point = screenPoint(value.location, in: proxy.size)
                if touchPoint != point {
                    send(.init(op: "touch", phase: touchPoint == nil ? "d" : "m",
                               x: Int(point.x), y: Int(point.y)))
                    touchPoint = point
                }
            }.onEnded { _ in endTouch() })
        }
        .aspectRatio(375.0 / 320.0, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 16))
        .accessibilityLabel("Live Q2 screen")
    }

    private func wheel(size: CGFloat) -> some View {
        let dark = colorScheme == .dark
        let rim = dark ? Color(red: 38.0 / 255, green: 38.0 / 255, blue: 40.0 / 255)
                       : Color(red: 42.0 / 255, green: 42.0 / 255, blue: 45.0 / 255)
        let centre = Color(white: 0.34)
        let label = Color(white: 0.91)
        let edge = size * 0.34
        return ZStack {
            Circle()
                .fill(.linearGradient(colors: [rim.opacity(0.85), rim],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay {
                    Circle().strokeBorder(.black.opacity(0.75), lineWidth: 1.5)
                }
                .shadow(color: .white.opacity(0.14), radius: 1, y: 1)
                .accessibilityLabel("Q2 Click Wheel")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: turnWheel(1)
                    case .decrement: turnWheel(-1)
                    @unknown default: break
                    }
                }
            Button { send(.init(op: "key", name: "centre")) } label: {
                Circle()
                    .fill(centre)
                    .overlay { Circle().strokeBorder(.white.opacity(0.13), lineWidth: 1) }
                    .overlay {
                        if heldKey == "centre" { Circle().fill(.black.opacity(0.28)) }
                    }
                    .frame(width: size * 0.36, height: size * 0.36)
            }
            .buttonStyle(DeckWheelButtonStyle())
            .simultaneousGesture(holdGesture(for: "centre"))
            .keyboardShortcut(.return, modifiers: [])
            .accessibilityLabel("Select")
            wheelKey("Back", "arrow.uturn.backward", "return", shortcut: .escape, size: size, tint: label)
                .offset(y: -edge)
            wheelKey("Play / Pause", "playpause.fill", "play", shortcut: .space, size: size, tint: label)
                .offset(y: edge)
            wheelKey("Previous", "chevron.left.2", "prev", shortcut: .leftArrow, size: size, tint: label)
                .offset(x: -edge)
            wheelKey("Next", "chevron.right.2", "next", shortcut: .rightArrow, size: size, tint: label)
                .offset(x: edge)
        }
        .background {
            HStack {
                Button("Wheel Up") { turnWheel(-1) }.keyboardShortcut(.upArrow, modifiers: [])
                Button("Wheel Down") { turnWheel(1) }.keyboardShortcut(.downArrow, modifiers: [])
            }
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .frame(width: size, height: size)
        .contentShape(.circle)
        .highPriorityGesture(DragGesture(minimumDistance: 8).onChanged { value in
            let startX = value.startLocation.x - size / 2
            let startY = value.startLocation.y - size / 2
            guard hypot(startX, startY) > size * 0.18 else { return }
            let angle = atan2(value.location.y - size / 2, value.location.x - size / 2)
            let delta = angle - (wheelAngle ?? atan2(startY, startX))
            wheelRemainder += atan2(sin(delta), cos(delta))
            let tickAngle = Double.pi / 10
            let ticks = Int(wheelRemainder / tickAngle)
            if ticks != 0 {
                wheelRemainder -= Double(ticks) * tickAngle
                turnWheel(ticks)
            }
            wheelAngle = angle
        }.onEnded { _ in
            wheelAngle = nil
            wheelRemainder = 0
        })
    }

    private func wheelKey(_ title: String, _ symbol: String, _ name: String,
                          shortcut: KeyEquivalent, size: CGFloat, tint: Color) -> some View {
        Button {
            send(.init(op: "key", name: name))
        } label: {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size * 0.26, height: size * 0.26)
                .background(heldKey == name ? .black.opacity(0.28) : .clear, in: .circle)
        }
        .buttonStyle(DeckWheelButtonStyle())
        .simultaneousGesture(holdGesture(for: name))
        .keyboardShortcut(shortcut, modifiers: [])
    }

    private func holdGesture(for name: String) -> some Gesture {
        LongPressGesture(minimumDuration: 0.25)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                if case .second(true, _) = value, heldKey == nil, isLive {
                    heldKey = name
                    wheelFeedback &+= 1
                    send(.init(op: "key", name: name, action: "down"))
                }
            }
            .onEnded { _ in
                if heldKey == name { endHeldKey() }
            }
    }

    private func endHeldKey() {
        guard let key = heldKey else { return }
        heldKey = nil
        send(.init(op: "key", name: key, action: "up"))
    }

    private func screenPoint(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: min(374, max(0, floor(point.x * 375 / max(size.width, 1)))),
                y: min(319, max(0, floor(point.y * 320 / max(size.height, 1)))))
    }

    private func endTouch() {
        guard let point = touchPoint else { return }
        touchPoint = nil
        send(.init(op: "touch", phase: "u", x: Int(point.x), y: Int(point.y)))
    }

    private func send(_ command: DeckCommand) { input.enqueue(command, client: client) }

    private func turnWheel(_ ticks: Int) {
        guard isLive else { return }
        wheelFeedback &+= 1
        send(.init(op: "wheel", ticks: ticks))
    }

    private func monitor() async {
        error = nil
        image = nil
        isLive = false
        screenOff = false
        defer { isLive = false }
        do {
            let info = try await client.info()
            guard info.screen == true else {
                throw DeckError.refused("Deck needs a Q2 Pod firmware with screen and input support.")
            }
            try await DeckScreenDecoder.stream(from: client) { image in
                self.image = image
                self.screenOff = image == nil
                self.isLive = true
            }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

private struct DeckWheelButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(.circle)
            .background(.black.opacity(configuration.isPressed ? 0.28 : 0), in: .circle)
            .brightness(configuration.isPressed ? -0.035 : 0)
    }
}

@MainActor @Observable
private final class DeckRemoteInput {
    var error: String?
    private var pending: [DeckCommand] = []
    private var sending = false

    func enqueue(_ command: DeckCommand, client: DeckClient) {
        if command.phase == "m", pending.last?.phase == "m" {
            pending[pending.count - 1] = command
        } else if let ticks = command.ticks, let last = pending.last?.ticks {
            pending[pending.count - 1].ticks = min(50, max(-50, last + ticks))
        } else {
            pending.append(command)
        }
        guard !sending else { return }
        sending = true
        Task {
            defer { sending = false }
            while !pending.isEmpty {
                let command = pending.removeFirst()
                if command.ticks == 0 { continue }
                do {
                    try await client.command(command)
                } catch {
                    self.error = error.localizedDescription
                    // Finish any touch already sent before abandoning input queued for this connection.
                    if let up = pending.last(where: { $0.phase == "u" }) {
                        try? await client.command(up)
                    }
                    pending.removeAll()
                }
            }
        }
    }
}

private struct DeckScreenDecoder {
    private static let width = 375
    private static let height = 320
    private var pixels = [UInt8](repeating: 255, count: width * height * 4)
    private var hasFrame = false

    static func stream(from client: DeckClient,
                       receive: @MainActor @Sendable (CGImage?) -> Void) async throws {
        var iterator = try await client.screen().makeAsyncIterator()
        var decoder = DeckScreenDecoder()
        while !Task.isCancelled {
            var header: [UInt8] = []
            header.reserveCapacity(20)
            for _ in 0..<20 {
                guard let byte = try await iterator.next() else {
                    throw DeckError.refused("The Q2 screen disconnected.")
                }
                header.append(byte)
            }
            guard header.starts(with: [81, 50, 83, 67]) else { throw DeckError.invalid }
            let kind = header[4]
            let length = header.littleEndian16(at: 16) | (header.littleEndian16(at: 18) << 16)
            if kind == 3 || kind == 4 {
                guard length == 0 else { throw DeckError.invalid }
                if kind == 3 {
                    decoder.hasFrame = false
                    await receive(nil)
                }
                continue
            }
            let x = header.littleEndian16(at: 8)
            let y = header.littleEndian16(at: 10)
            let w = header.littleEndian16(at: 12)
            let h = header.littleEndian16(at: 14)
            guard (kind == 1 || kind == 2), header[5] <= 1, (1...260_000).contains(length),
                  w > 0, h > 0, x + w <= width, y + h <= height,
                  kind != 1 || (x == 0 && y == 0 && w == width && h == height) else {
                throw DeckError.invalid
            }
            var payload: [UInt8] = []
            payload.reserveCapacity(length)
            for _ in 0..<length {
                guard let byte = try await iterator.next() else { throw DeckError.invalid }
                payload.append(byte)
            }
            if kind == 2 && !decoder.hasFrame { continue }
            decoder.hasFrame = true
            let image = try decoder.draw(payload, compressed: header[5] == 1, x: x, y: y, w: w, h: h)
            try Task.checkCancellation()
            await receive(image)
        }
    }

    private mutating func draw(_ payload: [UInt8], compressed: Bool,
                               x: Int, y: Int, w: Int, h: Int) throws -> CGImage {
        let count = w * h * 2
        let source: [UInt8]
        if compressed {
            var decoded = [UInt8](repeating: 0, count: count + 1)
            let decodedCount = decoded.withUnsafeMutableBufferPointer { output in
                payload.withUnsafeBufferPointer { input in
                    compression_decode_buffer(output.baseAddress!, output.count, input.baseAddress!, input.count,
                                              nil, COMPRESSION_ZLIB)
                }
            }
            guard decodedCount == count else { throw DeckError.invalid }
            source = decoded
        } else {
            guard payload.count == count else { throw DeckError.invalid }
            source = payload
        }
        for row in 0..<h {
            for column in 0..<w {
                let packed = source.littleEndian16(at: (row * w + column) * 2)
                let red = (packed >> 11) & 31
                let green = (packed >> 5) & 63
                let blue = packed & 31
                let offset = ((y + row) * Self.width + x + column) * 4
                pixels[offset] = UInt8((red << 3) | (red >> 2))
                pixels[offset + 1] = UInt8((green << 2) | (green >> 4))
                pixels[offset + 2] = UInt8((blue << 3) | (blue >> 2))
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: Self.width, height: Self.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: Self.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw DeckError.invalid }
        return image
    }
}

private extension Array where Element == UInt8 {
    func littleEndian16(at offset: Int) -> Int { Int(self[offset]) | (Int(self[offset + 1]) << 8) }
}
