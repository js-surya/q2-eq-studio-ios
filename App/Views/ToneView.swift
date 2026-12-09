// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import EQCore
import SwiftUI

struct ToneView: View {
    private enum Output: String, CaseIterable, Identifiable {
        case phone = "This Device"
        case q2 = "Q2"
        var id: Self { self }
    }

    private enum Side: String, CaseIterable, Identifiable {
        case both = "all", left = "L", right = "R"
        var id: Self { self }
        var title: String { self == .both ? "Both" : self == .left ? "Left" : "Right" }
    }

    @Environment(Studio.self) private var studio
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var output = Output.phone
    @State private var side = Side.both
    @State private var frequency = 440.0
    @State private var level = -40.0
    @State private var supportsQ2 = false
    @State private var confirmsQ2 = false
    @State private var remoteUp = false
    @State private var remoteClient: Q2Client?
    @State private var remoteLoop: Task<Void, Never>?
    @State private var stopping = false
    @State private var engine: AVAudioEngine?
    @State private var error: String?

    private var running: Bool { engine != nil || remoteLoop != nil }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        Picker("Output", selection: $output) {
                            ForEach(Output.allCases) { choice in
                                Text(choice.rawValue).tag(choice).disabled(choice == .q2 && !supportsQ2)
                            }
                        }
                        .pickerStyle(.segmented)
                        .disabled(running || stopping)
                    }
                    Section("Tone") {
                        LabeledContent("Frequency", value: "\(Int(frequency)) Hz")
                        Slider(value: .init(get: { log10(frequency) }, set: { frequency = pow(10, $0).rounded() }),
                               in: log10(20)...log10(20_000))
                            .accessibilityLabel("Frequency")
                            .accessibilityValue("\(Int(frequency)) hertz")
                        LabeledContent("Level", value: "\(Int(level)) dBFS")
                        Slider(value: $level, in: -60 ... -12, step: 1)
                            .accessibilityLabel("Level")
                            .accessibilityValue("\(Int(level)) decibels")
                        Picker("Channel", selection: $side) {
                            ForEach(Side.allCases) { Text($0.title).tag($0) }
                        }
                    }
                    .disabled(running || stopping)
                    Section {
                        Button(running ? "Stop Tone" : "Start Tone", systemImage: running ? "stop.fill" : "play.fill") {
                            if running { stop() }
                            else if output == .q2 { confirmsQ2 = true }
                            else { startLocal() }
                        }
                        .disabled(stopping)
                        if remoteLoop != nil {
                            Text(remoteUp ? "Playing on Q2. Hold Back on the Q2 to quit." :
                                  "On the Q2, open Library → Apps → EQ Studio → Tone Generator.")
                                .foregroundStyle(.secondary)
                        }
                        if let error { Text(error).foregroundStyle(.secondary) }
                    } footer: {
                        if !supportsQ2 {
                            Text("To play tones on the Q2, connect EQ Studio 1.5 or later on firmware with screen support.")
                        }
                    }
                }
                .listRowBackground(Color.rowBackgroundBase)
            }
            .basePalette()
            .navigationTitle("Tone Generator")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Play a tone on the Q2?", isPresented: $confirmsQ2, titleVisibility: .visible) {
                Button("Prepare Q2 Tone") { startRemote() }
            } message: { Text("Opening Tone Generator on the Q2 pauses its music and uses the selected audio output.") }
            .task(id: studio.client) {
                let state = try? await studio.client?.state()
                if !Task.isCancelled { supportsQ2 = state?.tone?.q2 == true }
            }
            .onChange(of: studio.client) { if remoteLoop != nil { stop() } }
            .onDisappear { stop() }
            .onChange(of: phase) { if phase != .active { stop() } }
        }
    }

    private func tone(rate: Double) -> Q2Tone {
        let preset = studio.preset
        let gain = EQCore.response(preset, at: frequency, rate: rate)
        let preamp = preset.auto ? autoPreamp(preset, rate: rate) : preset.preamp
        return Q2Tone(on: true, freq: frequency, level: level, side: side.rawValue,
                      left: side == .right ? nil : min(-12, level + preamp + gain.left - max(0, preset.balance)),
                      right: side == .left ? nil : min(-12, level + preamp + gain.right + min(0, preset.balance)))
    }

    private func startLocal() {
        let rate = 48_000.0
        let settings = tone(rate: rate)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate)),
              let samples = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(rate)
        let gains = [settings.left, settings.right].map { $0.map { pow(10, $0 / 20) } ?? 0 }
        for frame in 0..<Int(buffer.frameLength) {
            let value = sin(Double(frame) * 2 * .pi * settings.freq / rate)
            samples[0][frame] = Float(value * gains[0])
            samples[1][frame] = Float(value * gains[1])
        }
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        do {
            try engine.start()
            node.scheduleBuffer(buffer, at: nil, options: .loops)
            node.play()
            self.engine = engine
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func startRemote() {
        guard remoteLoop == nil, !stopping, let client = studio.client else { return }
        remoteClient = client
        let settings = tone(rate: 44_100)
        error = nil
        remoteLoop = Task {
            var wasUp = false
            do {
                while !Task.isCancelled {
                    let up = try await client.setTone(settings)
                    try Task.checkCancellation()
                    if wasUp && !up { stop(); return }
                    wasUp = up
                    remoteUp = up
                    try await Task.sleep(for: .seconds(2))
                }
            } catch {
                if !Task.isCancelled {
                    self.error = error.localizedDescription
                    stop()
                }
            }
        }
    }

    private func stop() {
        engine?.stop()
        engine = nil
        guard let loop = remoteLoop, let client = remoteClient else { return }
        loop.cancel()
        remoteLoop = nil
        remoteClient = nil
        remoteUp = false
        stopping = true
        Task {
            await loop.value
            defer { stopping = false }
            do { try await client.stopTone() }
            catch { self.error = "Couldn't stop the tone remotely. Hold Back on the Q2." }
        }
    }
}
