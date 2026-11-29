import SwiftUI

struct ChipLabel<Icon: View>: View {
    let title: Text
    @ViewBuilder let icon: Icon

    var body: some View {
        Label { title } icon: { icon }
            .font(NightLook.Fonts.label)
            .foregroundStyle(NightLook.text)
            .padding(.horizontal, NightLook.Spacing.xLarge)
            .padding(.vertical, NightLook.Spacing.medium)
            .frame(minHeight: NightLook.minimumTapHeight)
            .background(NightLook.divider, in: .rect(cornerRadius: NightLook.chipLabelCorner, style: .continuous))
            .contentShape(.rect)
    }
}

extension ChipLabel where Icon == Image {
    init(_ title: LocalizedStringKey, systemImage: String) {
        self.init(title: Text(title)) { Image(systemName: systemImage) }
    }
}
