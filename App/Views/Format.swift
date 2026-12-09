// SPDX-License-Identifier: GPL-3.0-only
import EQCore
import SwiftUI

enum Format {
    /// 31 Hz, 250 Hz, 1 kHz, 1.2 kHz, 16 kHz.
    static func hertz(_ f: Double) -> String {
        if f >= 1000 {
            let k = f / 1000
            return (k >= 10 ? String(format: "%.1f", k) : String(format: "%.2f", k))
                .replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression) + " kHz"
        }
        return String(format: f < 100 ? "%.1f" : "%.0f", f).replacingOccurrences(of: #"\.0$"#, with: "", options: .regularExpression) + " Hz"
    }

    static func gridHertz(_ f: Double) -> String { f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))" }

    static func dB(_ v: Double, digits: Int = 1) -> String {
        let s = String(format: "%.\(digits)f", abs(v) < 0.05 ? 0 : v)
        return (v >= 0.05 ? "+" : "") + s.replacingOccurrences(of: "-", with: "−") + " dB"
    }

    static func q(_ v: Double) -> String { "Q " + decimal(v, 2) }

    static func typeName(_ t: FilterType) -> String {
        switch t {
        case .peak: "Peak"
        case .lowShelf: "Low Shelf"
        case .highShelf: "High Shelf"
        }
    }

    static func typeShort(_ t: FilterType) -> String {
        switch t {
        case .peak: "PK"
        case .lowShelf: "LS"
        case .highShelf: "HS"
        }
    }

    static func channelName(_ c: Channel) -> String {
        switch c {
        case .all: "Both"
        case .left: "Left"
        case .right: "Right"
        }
    }
}

/// A band's colour, as the page has it (web/style.css, light and dark): the accent, orange for the right
/// side alone, faint when off; the picked dot filled with the accent's fill.
enum BandColor {
    /// EQ Studio's page's colours (web/style.css), light and dark, in the asset catalogue: the curve and dots
    /// --accent, a picked dot --accent-fill, a band on the right side alone --right, a band off --faint.
    static let accent = Color("AccentColor")
    static let fill = Color("AccentFill")
    static let right = Color("RightSide")
    static let faint = Color("Faint")
    static func of(_ band: Band) -> Color { !band.on ? faint : band.channel == .right ? right : accent }
    static func picked(_ band: Band) -> Color { !band.on ? faint : band.channel == .right ? right : fill }

    /// Parses a `#rrggbb` accent from Q2 Pod's state, returning nil for empty or neutral grey values.
    static func q2Accent(from hex: String?) -> Color? {
        guard let hex else { return nil }
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count == 7, clean.hasPrefix("#"), let rgb = UInt32(clean.dropFirst(), radix: 16) else { return nil }
        let r = Double((rgb >> 16) & 0xFF)
        let g = Double((rgb >> 8) & 0xFF)
        let b = Double(rgb & 0xFF)
        guard max(r, g, b) - min(r, g, b) > 14 else { return nil }
        return Color(red: r / 255, green: g / 255, blue: b / 255)
    }
}

extension EnvironmentValues {
    @Entry var deckAccent: Color = BandColor.accent
}

/// The app's haptics, as Apple's patterns name them.
enum Haptic {
    case tick // a step: a whole dB, a grid frequency, a width step
    case bump // a landmark: 0 dB, a slider's centre
    case limit // as far as it goes
    case light // a pick, a toggle, undo
    case add, remove
    case success, failure

    var feedback: SensoryFeedback {
        switch self {
        case .tick: .selection
        case .bump: .impact(weight: .medium, intensity: 0.8)
        case .limit: .impact(flexibility: .rigid, intensity: 1)
        case .light: .impact(weight: .light, intensity: 0.7)
        case .add: .impact(weight: .medium)
        case .remove: .impact(weight: .heavy, intensity: 0.8)
        case .success: .success
        case .failure: .error
        }
    }
}

struct HapticEvent: Equatable {
    let id = UUID()
    let kind: Haptic
}

/// The app's accent choices: EQ Studio's blue first, then iOS's own colours.
