import SwiftUI

/// The look of the app screen: a night page after the Live Activity, the same in the light and the dark mode of the
/// phone.
/// This file is the one place for the colours, fonts, spacings, corners and sizes of the views of `ios/App/`, and
/// `make lint` refuses a number or a colour written in a view: add a missing value here, as a token.
///
/// Colours (each text on its background keeps a contrast of at least 4.5:1):
/// - The page: a gradient from `pageTop` at the top to `pageBottom` from the middle down.
/// - A card: `card`, with `text`, and `secondaryText` for the explanations.
/// - A divider inside a card, and the background of a chip: `divider`.
/// - The plate (the Live Activity in small): a gradient from `plateTop` to `plateBottom`, with a `hairline` border of
///   `plateBorder`, and `textOnFill` text.
/// - A state that is fine: a `fine` pill. A state that the rider must fix: a `problem` pill, a `problem` border of
///   `problemBorder` on its card, and a `problem` button inside that card.
/// - A link in a text: `link`, underlined (`underliningLinks()`), so that more than its colour tells it from the text.
///
/// Type: `Fonts`, each a text style of the system, so that it grows with the text size of the phone.
///
/// Shapes and spacing: every space is a step of `Spacing`. A card has continuous corners of `cardCorner`, the plate of
/// `plateCorner`. The page margin is `pageMargin`, the space between two cards `cardSpacing`, the padding inside a
/// card `cardPadding` (`platePadding` in the plate).
///
/// Elements:
/// - A row: an `IconChip` (`iconChipSize`, `chipCorner`), its title, and an arrow up and right when it opens a web
///   page.
/// - A state: a `StatePill`, a filled capsule with an icon and a word: a check when fine, a triangle when the rider
///   must act, and, on grey, the icon of a state where the rider has nothing to do (a snooze, a question that the
///   app asks by itself).
/// - A button: a capsule at least `buttonHeight` high (`ProblemButtonStyle`), or a grey `ChipLabel` at least
///   `minimumTapHeight` high for a quiet action. The switch and the menus stay the system ones.
///
/// The testing tools keep the look of a system list: its `.primary` and `.secondary` styles, and the colours of
/// `Tools`.
enum NightLook {
    static let pageTop = Color(hex: 0x0F1752)
    static let pageBottom = Color(hex: 0x05060D)
    static let card = Color(hex: 0x161A2E)
    static let text = Color(hex: 0xF4F5F8)
    static let secondaryText = Color(hex: 0xA3A9BE)
    static let divider = Color(hex: 0x262B45)
    static let plateTop = Color(hex: 0x2A3BC0)
    static let plateBottom = Color(hex: 0x141E78)
    static let fine = Color(hex: 0x157A3F)
    static let problem = Color(hex: 0xB04A00)
    static let link = Color(hex: 0x9AA6FF)
    static let showingDot = Color(hex: 0x30D158)
    static let textOnFill = Color.white
    static let plateSecondaryText = Color.white.opacity(0.85)
    static let plateBorder = Color.white.opacity(0.12)
    /// The icon of the "Update the app" notice, and the fake position banner of a debug build.
    static let attention = Color.orange
    static let progress = Color.accentColor

    /// The steps of every padding and every space between two views.
    enum Spacing {
        static let xxSmall: CGFloat = 2
        static let xSmall: CGFloat = 4
        static let small: CGFloat = 6
        static let medium: CGFloat = 8
        static let large: CGFloat = 12
        static let xLarge: CGFloat = 16
        static let xxLarge: CGFloat = 24
    }

    static let pageMargin = Spacing.xLarge
    static let cardSpacing = Spacing.large
    static let cardPadding = Spacing.xLarge
    static let platePadding = Spacing.xLarge
    /// The inset of a text that sits on the page, out of a card.
    static let pageTextInset = Spacing.xSmall

    static let chipCorner: CGFloat = 9
    static let pillCorner: CGFloat = 14
    static let cardCorner: CGFloat = 20
    static let plateCorner: CGFloat = 24
    /// Half the smallest height: a capsule.
    static let chipLabelCorner = minimumTapHeight / 2
    static let buttonCorner = buttonHeight / 2

    static let hairline: CGFloat = 1
    static let problemBorder: CGFloat = 2
    static let showingDotSize: CGFloat = 10
    static let iconChipSize: CGFloat = 32
    static let minimumTapHeight: CGFloat = 44
    static let buttonHeight: CGFloat = 48

    static let pressedOpacity = 0.7
    static let disabledOpacity = 0.5

    /// The fonts, each a text style of the system, so that Dynamic Type still works.
    enum Fonts {
        static let screenTitle = Font.largeTitle.bold()
        static let plateTitle = Font.title2.bold()
        static let plateIcon = Font.title3.weight(.semibold)
        static let rowTitle = Font.headline
        static let chipIcon = Font.body.weight(.semibold)
        static let button = Font.body.bold()
        /// A chip, a notice, an error.
        static let label = Font.subheadline.weight(.semibold)
        static let detail = Font.subheadline
        static let explanation = Font.footnote
        /// The arrow of a link row, and the fake position banner of a debug build.
        static let smallMark = Font.footnote.bold()
        static let pill = Font.caption.weight(.heavy)
        static let toolCaption = Font.caption
        static let toolButton = Font.callout
        static let toolLineName = Font.subheadline.bold()
    }

    /// The colours and shapes of the testing tools and the Wake log: the system ones, as in a plain list.
    enum Tools {
        static let error = Color.red
        static let sent = Color.accentColor
        static let wakeLaunch = Color.secondary
        static let wakeSystem = Color.blue
        static let wakeRegions = Color.teal
        static let wakeDecision = Color.orange
        static let wakeNotification = Color.green
        static let wakeSilentStart = Color.purple
        static let wakeTrains = Color.indigo
        static let wakePRIM = Color.pink
        static let trainRowCorner: CGFloat = 10
    }

    static let page = LinearGradient(colors: [pageTop, pageBottom], startPoint: .top, endPoint: .center)
    static let plate = LinearGradient(
        colors: [plateTop, plateBottom],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

private extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
