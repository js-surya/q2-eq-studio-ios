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
    let editEQ: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false

    var body: some View {
        HStack(spacing: 0) {
            Label("EQ", systemImage: StudioWorkspace.eq.icon)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .padding(.leading, 14)
                .padding(.trailing, 5)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .gesture(LongPressGesture(minimumDuration: 0.35).exclusively(before: TapGesture())
                    .onEnded { value in
                        switch value {
                        case .first: expanded = true
                        case .second: select(.eq)
                        }
                    })
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Opens EQ. Use Switch Workspace for more options.")
                .accessibilityAction { select(.eq) }

            Button("Switch Workspace", systemImage: "chevron.up") { expanded.toggle() }
                .labelStyle(.iconOnly)
                .font(.caption.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
        }
        .foregroundStyle(Color.accentColor)
        .glassEffect(.regular.interactive(), in: .capsule)
        .popover(isPresented: $expanded, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(StudioWorkspace.allCases) { choice in
                    Button { select(choice); expanded = false } label: {
                        HStack(spacing: 12) {
                            Image(systemName: choice.icon).frame(width: 24)
                            Text(choice.title).font(.body.weight(.medium))
                            Spacer(minLength: 18)
                            if workspace == choice { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .background(workspace == choice ? Color.accentColor.opacity(0.13) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(workspace == choice ? .isSelected : [])
                }
            }
            .padding(8)
            .frame(minWidth: 220)
            .presentationCompactAdaptation(.popover)
        }
    }

    private func select(_ choice: StudioWorkspace) {
        withAnimation(reduceMotion ? nil : .snappy) {
            workspace = choice
            if choice == .eq { editEQ() }
        }
    }
}
