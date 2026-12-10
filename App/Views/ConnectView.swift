// SPDX-License-Identifier: GPL-3.0-only
// Signing in to EQ Studio on the Q2: scan its QR code, or type the address and PIN under it.
import SwiftUI
import AVFoundation
import VisionKit

struct ConnectView: View {
    @Environment(Studio.self) private var studio
    @Environment(DeckSession.self) private var deck
    let connectThroughDeck: () -> Void
    @State private var scanning = false
    @State private var typing = false
    @State private var shown = false

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 40)
                    VStack(spacing: 22) {
                        ZStack {
                            Circle()
                                .fill(studio.accent.opacity(0.35))
                                .frame(width: 170, height: 170)
                                .blur(radius: 40)
                            Image("StudioIcon")
                                .resizable()
                                .frame(width: 112, height: 112)
                                .shadow(color: .black.opacity(0.25), radius: 14, y: 10)
                        }
                        .scaleEffect(shown ? 1 : 0.85)
                        .accessibilityHidden(true)
                        VStack(spacing: 8) {
                            Text("Q2 Studio").font(.system(.largeTitle, design: .rounded, weight: .bold))
                            Text("Tune your Q2 and control playback from this device.")
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .opacity(shown ? 1 : 0)
                    Spacer(minLength: 40)
                    VStack(spacing: 16) {
                        Text("Open **Deck** or **EQ Studio** on the Q2, on the same Wi-Fi as this device.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        let scans = DataScannerViewController.isSupported
                        Button { if scans { scanning = true } else { typing = true } } label: {
                            Label(scans ? "Scan the Q2's Code" : "Enter Address and PIN",
                                  systemImage: scans ? "qrcode.viewfinder" : "keyboard")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.extraLarge)
                        HStack(spacing: 14) {
                            if scans {
                                Button("Enter Address and PIN") { typing = true }
                                Text("·").foregroundStyle(.tertiary).accessibilityHidden(true)
                            }
                            Button("Try Without a Q2") { studio.tryWithoutQ2() }
                        }
                        .font(.subheadline.weight(.medium))
                        .buttonStyle(.borderless)
                        Button(deck.syncLink.canReconnectLast ? "Open Deck & Bluetooth SyncLink" : "Open Deck",
                               systemImage: deck.syncLink.canReconnectLast ? "antenna.radiowaves.left.and.right" : "ipod",
                               action: connectThroughDeck)
                            .buttonStyle(.glass)
                    }
                    .frame(maxWidth: 420)
                    .offset(y: shown ? 0 : 16)
                    .opacity(shown ? 1 : 0)
                    .padding(.bottom, 24)
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background { Backdrop() }
        .onAppear { withAnimation(.spring(duration: 0.8, bounce: 0.25)) { shown = true } }
        .sheet(isPresented: $typing) { SignInForm() }
        .fullScreenCover(isPresented: $scanning) {
            ScanView(typeInstead: { Task { try? await Task.sleep(for: .milliseconds(450)); typing = true } })
        }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.environment["EQS_SIGNIN"] != nil { typing = true }
            if ProcessInfo.processInfo.environment["EQS_SCAN"] != nil { scanning = true }
        }
        #endif
    }
}

/// The welcome's background: EQ Studio's blues, drifting slowly, a faint EQ curve across them.
private struct Backdrop: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { context in
            let t = still ? 0 : context.date.timeIntervalSinceReferenceDate
            let dark = scheme == .dark
            let a = Color(red: 0.13, green: 0.38, blue: 0.88), b = Color(red: 0.43, green: 0.64, blue: 1.0)
            let base = dark ? Color(white: 0.05) : Color(white: 0.97)
            let mid = Float(0.5 + 0.12 * sin(t / 3))
            ZStack {
                MeshGradient(width: 3, height: 3, points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [mid, Float(0.45 + 0.08 * cos(t / 4))], [1, 0.5],
                    [0, 1], [0.5, 1], [1, 1],
                ], colors: [
                    a.opacity(dark ? 0.55 : 0.35), base, b.opacity(dark ? 0.35 : 0.25),
                    base, a.opacity(dark ? 0.25 : 0.15), base,
                    b.opacity(dark ? 0.30 : 0.20), base, a.opacity(dark ? 0.45 : 0.30),
                ])
                Canvas { ctx, size in
                    var path = Path()
                    for i in 0...120 {
                        let x = size.width * CGFloat(i) / 120
                        let p = Double(i) / 120 * .pi * 2
                        let y = size.height * 0.66 + CGFloat(sin(p * 1.5 + t / 2) * 26 + sin(p * 3.7 - t / 3) * 12)
                        i == 0 ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
                    }
                    ctx.stroke(path, with: .color(b.opacity(dark ? 0.35 : 0.3)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

struct SignInForm: View {
    @Environment(Studio.self) private var studio
    @Environment(DeckSession.self) private var deck
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var pin = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var field: Field?
    @State private var scanning = false
    enum Field { case address, pin }

    private var ready: Bool { !address.isEmpty && (pin.count == 6 || Q2Link(scanned: address) != nil) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 26) {
                    VStack(spacing: 8) {
                        Image("StudioIcon").resizable().frame(width: 64, height: 64)
                            .shadow(color: studio.accent.opacity(0.4), radius: 12, y: 6)
                        Text("Sign In").font(.system(.title, design: .rounded, weight: .bold))
                        Text("Under the QR code in Deck or EQ Studio on your Q2.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .padding(.top, 8)

                    // Quicker than typing, where there's a camera: the same code the welcome scans.
                    if DataScannerViewController.isSupported {
                        Button { field = nil; scanning = true } label: {
                            Label("Scan the Q2's Code", systemImage: "qrcode.viewfinder")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 2)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Address").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4)
                        HStack(spacing: 10) {
                            Image(systemName: "network").foregroundStyle(.tint)
                            TextField("192.168.1.20:8020", text: $address)
                                .focused($field, equals: .address)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .submitLabel(.next)
                                .onSubmit { field = .pin }
                        }
                        .padding(14)
                        .background(.fill.tertiary, in: .rect(cornerRadius: 14))
                        Text("Away from the Q2's Wi-Fi: its Tailscale address, from Tailscale's Settings → Apps Shared Now. Or paste the code's link.")
                            .font(.caption).foregroundStyle(.secondary).padding(.leading, 4)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("PIN").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4)
                        PinBoxes(pin: $pin, focused: field == .pin) { field = .pin }
                            .overlay {
                                // The real field, invisible over the boxes: the keyboard, paste and the code autofill.
                                TextField("", text: Binding(get: { pin }, set: { pin = String($0.filter(\.isNumber).prefix(6)); if pin.count == 6 { signIn() } }))
                                    .focused($field, equals: .pin)
                                    .keyboardType(.numberPad)
                                    .textContentType(.oneTimeCode)
                                    .foregroundStyle(.clear)
                                    .tint(.clear)
                                    .opacity(0.02)
                            }
                    }

                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(.red.opacity(0.1), in: .rect(cornerRadius: 12))
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    Button(action: signIn) {
                        Group {
                            if busy { ProgressView().tint(.white) } else { Text("Sign In").font(.headline) }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(!ready || busy)
                }
                .padding(24)
                .frame(maxWidth: 460)
                .frame(maxWidth: .infinity)
                .animation(.default, value: error)
            }
            .background { Backdrop().opacity(0.6) }
            .sensoryFeedback(.error, trigger: error) { _, new in new != nil }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() } }
            }
            // The keyboard at once only where there's no scanning: else Scan is in sight first.
            .onAppear { if !DataScannerViewController.isSupported { field = .address } }
            .fullScreenCover(isPresented: $scanning) {
                ScanView(typeInstead: { field = .address }, connected: { dismiss() })
            }
        }
        .frame(minWidth: 400, minHeight: 520)
    }

    private func signIn() {
        guard !busy else { return }
        if let link = Q2Link(scanned: address) { // the QR code's link, pasted
            Task { await check(link) }
            return
        }
        guard let deckBase = DeckClient.address(address), let eqBase = Q2Link.base(typed: address) else {
            error = "That isn't an address. It looks like 192.168.1.20:8030 or :8020."
            return
        }
        let trimmedPin = pin.trimmingCharacters(in: .whitespaces)
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let signedIn: DeckClient.ServiceSignIn
                if deckBase == eqBase {
                    signedIn = try await DeckClient.signInUnified(base: deckBase, pin: trimmedPin)
                } else {
                    do {
                        signedIn = try await DeckClient.signInUnified(base: deckBase, pin: trimmedPin)
                    } catch let deckErr as DeckError {
                        switch deckErr {
                        case .missing, .invalid:
                            signedIn = try await DeckClient.signInUnified(base: eqBase, pin: trimmedPin)
                        case .signIn, .refused:
                            throw deckErr
                        }
                    } catch is URLError {
                        signedIn = try await DeckClient.signInUnified(base: eqBase, pin: trimmedPin)
                    }
                }
                switch signedIn {
                case .deck(let link):
                    try await connectDeckAndEQ(link, deck: deck, studio: studio)
                case .eq(let link):
                    _ = try await Q2Client(link: link).state()
                    studio.connect(link)
                }
                dismiss()
            } catch {
                self.error = error.localizedDescription
                pin = ""
            }
        }
    }

    private func check(_ link: Q2Link) async {
        busy = true
        defer { busy = false }
        do {
            try await connectUnifiedLink(link, deck: deck, studio: studio)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

@MainActor
private func connectDeckAndEQ(_ link: Q2Link, deck: DeckSession, studio: Studio) async throws {
    try await deck.connect(link)
    await studio.checkDeckEQ(link)
    if studio.deckEQLink != nil {
        studio.useDeckForEQ()
    } else {
        NotificationCenter.default.post(name: Notification.Name("deck.openWorkspace"), object: nil)
    }
}

@MainActor
private func connectUnifiedLink(_ link: Q2Link, deck: DeckSession, studio: Studio) async throws {
    do {
        try await DeckClient(link: link).verify()
        try await connectDeckAndEQ(link, deck: deck, studio: studio)
    } catch let deckError as DeckError {
        switch deckError {
        case .invalid, .missing, .signIn:
            _ = try await Q2Client(link: link).state()
            studio.connect(link)
        case .refused:
            throw deckError
        }
    }
}

/// The PIN as six boxes, as a verification code is entered: the next one to fill ringed.
private struct PinBoxes: View {
    @Environment(Studio.self) private var studio
    @Binding var pin: String
    let focused: Bool
    let tap: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<6, id: \.self) { i in
                let digit = i < pin.count ? String(pin[pin.index(pin.startIndex, offsetBy: i)]) : ""
                let next = focused && i == min(pin.count, 5)
                Text(digit.isEmpty ? " " : "•")
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(.fill.tertiary, in: .rect(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(next ? studio.accent : .clear, lineWidth: 2)
                    }
                    .animation(.snappy(duration: 0.15), value: pin)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: tap)
        .accessibilityElement()
        .accessibilityLabel("PIN, \(pin.count) of 6 digits")
    }
}

/// The camera, reading the Q2's QR code for Deck or EQ Studio.
private struct ScanView: View {
    @Environment(Studio.self) private var studio
    @Environment(DeckSession.self) private var deck
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var typeInstead: () -> Void = {}
    var connected: () -> Void = {} // after it signs in: the form it opened from closes too
    @State private var error: String?
    @State private var busy = false
    @State private var done = false
    @State private var shake = 0
    @State private var torch = false

    private static let size: CGFloat = 260

    var body: some View {
        ZStack {
            #if DEBUG
            if ProcessInfo.processInfo.environment["EQS_SCAN"] != nil {
                // The simulator has no camera: a stand-in, for a look at the screen.
                LinearGradient(colors: [Color(white: 0.25), Color(white: 0.1)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            } else {
                camera
            }
            #else
            camera
            #endif
            Viewfinder(size: Self.size, state: done ? .done : error != nil ? .wrong : busy ? .busy : .looking,
                       moving: !reduceMotion && !busy && !done, shake: shake)
                .ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass)
                        .controlSize(.large)
                }
                .padding(.horizontal, 20)
                VStack(spacing: 6) {
                    Text("Scan the Q2's Code").font(.system(.title2, design: .rounded, weight: .bold))
                    Text("On the Q2: Deck or EQ Studio").font(.subheadline).foregroundStyle(.white.opacity(0.75))
                }
                .foregroundStyle(.white)
                .padding(.top, 8)
                Spacer()
                card
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
            }
        }
        .sensoryFeedback(.success, trigger: done) { _, new in new }
        .sensoryFeedback(.error, trigger: shake)
        .onDisappear { setTorch(false) }
    }

    private var camera: some View {
        QRScanner(unavailable: { wrong($0) }) { text in
            guard !busy, !done, error == nil else { return }
            guard let link = Q2Link(scanned: text) else {
                wrong("That isn't a Q2 Deck or EQ Studio code.")
                return
            }
            busy = true
            Task {
                do {
                    try await connectUnifiedLink(link, deck: deck, studio: studio)
                    withAnimation(.spring(duration: 0.4, bounce: 0.4)) { done = true }
                    try? await Task.sleep(for: .milliseconds(700))
                    dismiss()
                    connected()
                } catch {
                    busy = false
                    wrong(error.localizedDescription)
                }
            }
        }
        .ignoresSafeArea()
    }

    private var card: some View {
        VStack(spacing: 14) {
            Group {
                if done {
                    Label("Signed in", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else if busy {
                    HStack(spacing: 10) { ProgressView(); Text("Signing in…") }
                } else if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else {
                    Text("Hold the camera over the code on the Q2. It signs in as soon as it sees it.")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 40)
            HStack(spacing: 10) {
                // Only where there's a light to turn on: most iPads have none.
                if Self.torchDevice != nil {
                    Button { setTorch(!torch) } label: {
                        Label(torch ? "Light On" : "Light", systemImage: torch ? "flashlight.on.fill" : "flashlight.off.fill")
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                }
                Button {
                    dismiss()
                    typeInstead()
                } label: {
                    Label("Type PIN", systemImage: "keyboard").lineLimit(1).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
            }
            .controlSize(.large)
        }
        .padding(18)
        .frame(maxWidth: 440)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .animation(.default, value: error)
        .animation(.default, value: busy)
    }

    /// The wrong code, or the Q2 not answering: said, the brackets shaken, scanning again shortly.
    private func wrong(_ text: String) {
        withAnimation(.default) { error = text }
        shake += 1
        Task {
            try? await Task.sleep(for: .seconds(3))
            withAnimation(.default) { error = nil }
        }
    }

    /// The back camera with a light: the scanner runs a Pro iPhone's combined camera, so that one first, then
    /// the single ones; the default video camera isn't always the one with the light. None on most iPads.
    static var torchDevice: AVCaptureDevice? {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera,
                                                       .builtInWideAngleCamera],
                                         mediaType: .video, position: .back).devices.first { $0.hasTorch }
    }

    private func setTorch(_ on: Bool) {
        guard let d = Self.torchDevice, d.isTorchAvailable || !on, (try? d.lockForConfiguration()) != nil else {
            if on { studio.say("The light isn't available right now.") }
            return
        }
        if on { try? d.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel) } else { d.torchMode = .off }
        d.unlockForConfiguration()
        torch = on
    }
}

/// The dimmed camera with a rounded window, its corners bracketed: white while looking, a line sweeping
/// across; green with a check once signed in; red, shaken, for the wrong code.
private struct Viewfinder: View {
    @Environment(Studio.self) private var studio
    enum State { case looking, busy, done, wrong }
    let size: CGFloat
    let state: State
    let moving: Bool
    let shake: Int

    var body: some View {
        GeometryReader { geo in
            let rect = CGRect(x: (geo.size.width - size) / 2, y: (geo.size.height - size) / 2 - 20, width: size, height: size)
            let colour: Color = state == .done ? .green : state == .wrong ? .red : .white
            ZStack {
                // The dimming, with the window cut out.
                Path { p in
                    p.addRect(CGRect(origin: .zero, size: geo.size))
                    p.addRoundedRect(in: rect, cornerSize: CGSize(width: 32, height: 32))
                }
                .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))

                Brackets(rect: rect)
                    .stroke(colour, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    .shadow(color: colour.opacity(0.7), radius: 8)
                    .modifier(Shake(times: CGFloat(shake)))

                if moving {
                    TimelineView(.animation) { context in
                        let t = context.date.timeIntervalSinceReferenceDate
                        let y = rect.minY + 24 + (rect.height - 48) * (0.5 + 0.5 * sin(t * 1.6))
                        Capsule()
                            .fill(LinearGradient(colors: [.clear, studio.accent, .clear], startPoint: .leading, endPoint: .trailing))
                            .frame(width: rect.width - 40, height: 3)
                            .shadow(color: studio.accent, radius: 6)
                            .position(x: rect.midX, y: y)
                    }
                }
                if state == .done {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 72, weight: .semibold))
                        .foregroundStyle(.white, .green)
                        .position(x: rect.midX, y: rect.midY)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.35), value: state == .done)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The viewfinder's four corners.
private struct Brackets: Shape {
    let rect: CGRect
    func path(in _: CGRect) -> Path {
        let r: CGFloat = 32, l: CGFloat = 46
        var p = Path()
        for (corner, dx, dy) in [(CGPoint(x: rect.minX, y: rect.minY), 1.0, 1.0), (CGPoint(x: rect.maxX, y: rect.minY), -1.0, 1.0),
                                 (CGPoint(x: rect.minX, y: rect.maxY), 1.0, -1.0), (CGPoint(x: rect.maxX, y: rect.maxY), -1.0, -1.0)] {
            p.move(to: CGPoint(x: corner.x, y: corner.y + dy * l))
            p.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * r))
            p.addQuadCurve(to: CGPoint(x: corner.x + dx * r, y: corner.y), control: corner)
            p.addLine(to: CGPoint(x: corner.x + dx * l, y: corner.y))
        }
        return p
    }
}

/// A side-to-side shake, once for each count.
private struct Shake: GeometryEffect {
    var times: CGFloat
    var animatableData: CGFloat {
        get { times }
        set { times = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 10 * sin(times * .pi * 4), y: 0))
    }
}

struct QRScanner: UIViewControllerRepresentable {
    var unavailable: (String) -> Void = { _ in }
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> Controller {
        Controller(found: found, unavailable: unavailable)
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.found = found
        controller.unavailable = unavailable
    }

    final class Controller: UIViewController, DataScannerViewControllerDelegate {
        var found: (String) -> Void
        var unavailable: (String) -> Void
        private var scanner: DataScannerViewController?
        private var startup: Task<Void, Never>?

        init(found: @escaping (String) -> Void, unavailable: @escaping (String) -> Void) {
            self.found = found
            self.unavailable = unavailable
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            startup?.cancel()
            startup = Task { [weak self] in
                let authorized: Bool
                switch AVCaptureDevice.authorizationStatus(for: .video) {
                case .authorized: authorized = true
                case .notDetermined: authorized = await AVCaptureDevice.requestAccess(for: .video)
                default: authorized = false
                }
                guard let self, !Task.isCancelled, self.view.window != nil else { return }
                guard authorized else {
                    self.unavailable("Allow camera access for Q2 Studio in Settings, or enter the PIN.")
                    return
                }
                self.startScanner()
            }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            startup?.cancel()
            scanner?.stopScanning()
        }

        private func startScanner() {
            guard DataScannerViewController.isSupported, DataScannerViewController.isAvailable else {
                unavailable("The camera is unavailable. Enter the PIN instead.")
                return
            }
            let camera: DataScannerViewController
            if let scanner {
                camera = scanner
            } else {
                camera = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                   qualityLevel: .balanced, recognizesMultipleItems: false,
                                                   isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: false)
                camera.delegate = self
                addChild(camera)
                camera.view.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(camera.view)
                NSLayoutConstraint.activate([
                    camera.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                    camera.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                    camera.view.topAnchor.constraint(equalTo: view.topAnchor),
                    camera.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                ])
                camera.didMove(toParent: self)
                scanner = camera
            }
            do { try camera.startScanning() }
            catch { unavailable("Couldn't start the camera. Close the scanner and try again, or enter the PIN.") }
        }

        func dataScanner(_ dataScanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            unavailable("The camera became unavailable. Close the scanner and try again, or enter the PIN.")
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in items {
                if let payload = code.payloadStringValue { found(payload); return }
            }
        }
    }
}
