import SwiftUI

struct StatePill: View {
    enum Kind {
        case fine
        case problem
        case neutral(systemImage: String)
    }

    let state: LocalizedStringKey
    let kind: Kind

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NightLook.Spacing.xSmall) {
            Image(systemName: systemImage)
                .accessibilityHidden(true)
            Text(state)
                .textCase(.uppercase)
        }
        .font(NightLook.Fonts.pill)
        .foregroundStyle(NightLook.textOnFill)
        .padding(.horizontal, NightLook.Spacing.medium)
        .padding(.vertical, NightLook.Spacing.xSmall)
        .background(background, in: RoundedRectangle(cornerRadius: NightLook.pillCorner, style: .continuous))
    }

    private var systemImage: String {
        switch kind {
        case .fine: "checkmark"
        case .problem: "exclamationmark.triangle.fill"
        case .neutral(let systemImage): systemImage
        }
    }

    private var background: Color {
        switch kind {
        case .fine: NightLook.fine
        case .problem: NightLook.problem
        case .neutral: NightLook.divider
        }
    }
}
