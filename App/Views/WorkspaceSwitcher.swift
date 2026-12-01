// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

enum StudioWorkspace: String, CaseIterable, Identifiable {
    case eq, deck, mixtape

    var id: Self { self }

    var title: String {
        switch self {
        case .eq: "EQ Studio"
        case .deck: "Deck"
        case .mixtape: "Mixtape"
        }
    }

    var icon: String {
        switch self {
        case .eq: "slider.vertical.3"
        case .deck: "play.rectangle"
        case .mixtape: "music.note.list"
        }
    }
}

struct WorkspaceSwitcher: View {
    @Binding var workspace: StudioWorkspace

    var body: some View {
        Menu {
            Picker("Workspace", selection: $workspace) {
                ForEach(StudioWorkspace.allCases) { choice in
                    Label(choice.title, systemImage: choice.icon).tag(choice)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(workspace.title).font(.headline)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(minHeight: 44)
        }
        .accessibilityLabel("Switch Workspace")
        .accessibilityValue(workspace.title)
    }
}
