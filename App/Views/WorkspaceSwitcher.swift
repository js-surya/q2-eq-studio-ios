// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

enum StudioWorkspace: String, CaseIterable, Identifiable {
    case eq, deck

    static let startupKey = "studio-startup-workspace"

    static var startup: Self {
        startup(from: UserDefaults.standard.string(forKey: startupKey))
    }

    static func startup(from saved: String?) -> Self {
        if saved == "mixtape" { return .deck }
        return saved.flatMap(Self.init(rawValue:)) ?? .eq
    }

    var id: Self { self }

    var title: String {
        switch self {
        case .eq: "EQ Studio"
        case .deck: "Deck"
        }
    }

    var icon: String {
        switch self {
        case .eq: "slider.vertical.3"
        case .deck: "ipod"
        }
    }
}

struct WorkspaceSwitcher: View {
    @Binding var workspace: StudioWorkspace
    @Environment(\.deckAccent) private var deckAccent

    var body: some View {
        Menu {
            Picker("Workspace", selection: $workspace) {
                ForEach(StudioWorkspace.allCases) { choice in
                    Label(choice.title, systemImage: choice.icon).tag(choice)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: workspace.icon)
                    .foregroundStyle(workspace == .deck ? deckAccent : BandColor.accent)
                    .accessibilityHidden(true)
                Text(workspace.title)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.headline)
            .foregroundStyle(.primary)
            .lineLimit(1)
            .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Switch Workspace")
        .accessibilityValue(workspace.title)
    }
}

struct WorkspaceToolbar: ToolbarContent {
    @Binding var workspace: StudioWorkspace

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            WorkspaceSwitcher(workspace: $workspace)
        }
        .sharedBackgroundVisibility(.hidden)
    }
}
