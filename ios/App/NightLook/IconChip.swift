import SwiftUI

struct IconChip<Icon: View>: View {
    @ViewBuilder let icon: Icon

    @ScaledMetric(relativeTo: .headline) private var size = NightLook.iconChipSize

    var body: some View {
        icon
            .font(NightLook.Fonts.chipIcon)
            .foregroundStyle(NightLook.link)
            .frame(width: size, height: size)
            .background(NightLook.divider, in: RoundedRectangle(cornerRadius: NightLook.chipCorner, style: .continuous))
    }
}

extension IconChip where Icon == Image {
    init(systemImage: String) {
        self.init { Image(systemName: systemImage) }
    }
}
