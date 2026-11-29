import SwiftUI

struct NightPlate<Content: View>: View {
    var isProblem = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: NightLook.Spacing.large) {
            content
        }
        .padding(NightLook.platePadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(NightLook.textOnFill)
        .background(NightLook.plate, in: shape)
        .overlay {
            shape.strokeBorder(
                isProblem ? NightLook.problem : NightLook.plateBorder,
                lineWidth: isProblem ? NightLook.problemBorder : NightLook.hairline
            )
        }
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: NightLook.plateCorner, style: .continuous)
    }
}
