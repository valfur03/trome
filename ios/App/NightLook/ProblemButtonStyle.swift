import SwiftUI

struct ProblemButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NightLook.Fonts.button)
            .multilineTextAlignment(.center)
            .foregroundStyle(NightLook.textOnFill)
            .padding(.horizontal, NightLook.Spacing.xLarge)
            .padding(.vertical, NightLook.Spacing.large)
            .frame(maxWidth: .infinity, minHeight: NightLook.buttonHeight)
            .background(NightLook.problem, in: .rect(cornerRadius: NightLook.buttonCorner, style: .continuous))
            .opacity(configuration.isPressed ? NightLook.pressedOpacity : 1)
            .contentShape(.rect)
    }
}

extension ButtonStyle where Self == ProblemButtonStyle {
    static var problem: ProblemButtonStyle { ProblemButtonStyle() }
}
