import SwiftUI
import UIKit

// The colours of one theme, as 0xRRGGBB values. The Dark one is taken 1:1 from the "iTa'leem AMOLED Dark" userscript.
// Themes.swift lists the themes the user can pick; each one needs a palette here.
struct Palette {
    /// How cards are lifted off the page: a soft glow (dark), a drop shadow + outline (light),
    /// a glow + outline like a terminal window, hard pixel edges with an offset block shadow (8-bit),
    /// or flat black with a red top strip and a dark drop shadow (western, Red Dead)
    enum Card { case glow, soft, terminal, pixel, western }

    let bg, surface, surface2, titleBar, line, txt, muted, accent, onAccent: UInt32
    let green, red, amber, blue: UInt32     // status colours (present / absent / late / info)
    let glow: UInt32                        // colour of the glow behind cards
    let card: Card

    static let dark = Palette(bg: 0x000000, surface: 0x060606, surface2: 0x0b0b0b, titleBar: 0x0a0a0a,
                              line: 0x1c1c1c, txt: 0xe6e6e6, muted: 0x9a9a9a, accent: 0xD2B48C,
                              onAccent: 0x000000,
                              green: 0x5fbf7f, red: 0xe0605a, amber: 0xe0b050, blue: 0x5a9be0,
                              glow: 0x1c1c1c, card: .glow)

    // Warm off-white page with white cards. The accent is a deeper tan so it stays readable on light
    // backgrounds (about 5:1 against white), and text on accent buttons is white.
    static let light = Palette(bg: 0xF7F4EF, surface: 0xFFFFFF, surface2: 0xF1EDE6, titleBar: 0xEEE9E0,
                               line: 0xE3DDD2, txt: 0x1F1B16, muted: 0x6B6458, accent: 0x8A6A3B,
                               onAccent: 0xFFFFFF,
                               green: 0x2C8A4B, red: 0xC23B35, amber: 0x9A6A00, blue: 0x2B6CB0,
                               glow: 0x000000, card: .soft)

    // Terminal look: near-black with a green tint, mint text, neon green accent, green glow around cards
    static let terminal = Palette(bg: 0x020805, surface: 0x06120B, surface2: 0x0A1B11, titleBar: 0x08160E,
                                  line: 0x15402A, txt: 0xA9F5BC, muted: 0x5FA777, accent: 0x39FF6E,
                                  onAccent: 0x02140A,
                                  green: 0x39FF6E, red: 0xFF5C5C, amber: 0xFFC83D, blue: 0x4FB3FF,
                                  glow: 0x0C3D20, card: .terminal)

    // Old arcade: black with dark olive tiles, warm white text, yellow accent. Hard dim-yellow outlines and an
    // offset block shadow instead of a glow (card: .pixel).
    static let retro = Palette(bg: 0x000000, surface: 0x0E0D00, surface2: 0x1A1800, titleBar: 0x141200,
                               line: 0x5A5100, txt: 0xF3EEC4, muted: 0x9B9560, accent: 0xFFE628,
                               onAccent: 0x000000,
                               green: 0x7CFF6B, red: 0xFF5A4F, amber: 0xFFA928, blue: 0x58B4FF,
                               glow: 0x4A4300, card: .pixel)

    // Red Dead (after the game's own artwork and website): black, rockstar red, off-white text. Flat black cards with
    // a dark-red outline and a red banner strip on top (card: .western).
    static let redDead = Palette(bg: 0x020202, surface: 0x080808, surface2: 0x101010, titleBar: 0x050505,
                                 line: 0x2E100C, txt: 0xE8E2D8, muted: 0x8E8882, accent: 0xC8281C,
                                 onAccent: 0xFFFFFF,
                                 green: 0x8FA35A, red: 0xFF5440, amber: 0xFF8040, blue: 0x7C9BB0,
                                 glow: 0x000000, card: .western)

    // Notebook (after a neo-brutalist link-saving app): near-white page, white cards with a thick black outline and a
    // solid black block shadow on the right and bottom (card: .pixel, without the pixel font), soft yellow accent
    // with black text on it, Plus Jakarta Sans.
    static let notebook = Palette(bg: 0xFAFAFA, surface: 0xFFFFFF, surface2: 0xF0F0F0, titleBar: 0xEFEFEF,
                                  line: 0x0D0D0D, txt: 0x111111, muted: 0x777777, accent: 0xF4C95D,
                                  onAccent: 0x111111,
                                  green: 0x2FBF7A, red: 0xE0483F, amber: 0xE0A21E, blue: 0x3A63D8,
                                  glow: 0x0D0D0D, card: .pixel)

    // Notebook, dark: near-black page, dark cards, a white outline and a grey block shadow (a black one would vanish
    // on the page). Text is near-white (about 16:1 on the cards), muted grey about 7:1, the status colours are lifted
    // so they read on dark, and the white accent carries black text.
    static let notebookDark = Palette(bg: 0x080808, surface: 0x141414, surface2: 0x1E1E1E, titleBar: 0x0E0E0E,
                                      line: 0xEDEDED, txt: 0xF2F2F2, muted: 0xA3A3A3, accent: 0xFFFFFF,
                                      onAccent: 0x111111,
                                      green: 0x3DD68C, red: 0xFF6B61, amber: 0xF0B73A, blue: 0x7E9CFF,
                                      glow: 0x9A9A9A, card: .pixel)

    /// Both Notebook palettes are told apart by their shadow colour
    private var isNotebookStyle: Bool { card == .pixel && (glow == 0x0D0D0D || glow == 0x9A9A9A) }

    /// Hard-shadow card styles: offset of the block shadow and width of the outline (Notebook: thin dark outline, 2 pt light edge)
    var hardOffset: CGFloat { isNotebookStyle ? 4 : 3 }
    var hardLine: CGFloat { isNotebookStyle ? 2.5 : 2 }
}

// Every colour reads from the palette of the chosen theme (Themes.swift). Screens pick the new colours up
// when the theme is switched because RootView rebuilds its tabs for the new theme (see MainViews.swift).
enum Theme {
    private static var p: Palette { ThemeStore.shared.palette }

    static var bg: Color       { Color(hex: p.bg) }
    static var surface: Color  { Color(hex: p.surface) }
    static var surface2: Color { Color(hex: p.surface2) }
    static var titleBar: Color { Color(hex: p.titleBar) }   // "General" title bar / table headers
    static var line: Color     { Color(hex: p.line) }
    /// Thin line between rows inside a card: the Notebook theme draws these light grey instead of black
    static var softLine: Color { ThemeStore.shared.theme.isNotebook ? Color(hex: ThemeStore.shared.theme.scheme == .dark ? 0x3A3A3A : 0xDADADA) : Color(hex: p.line) }
    static var txt: Color      { Color(hex: p.txt) }
    static var muted: Color    { Color(hex: p.muted) }
    static var accent: Color   { Color(hex: p.accent) }
    /// Text / icons drawn on top of an accent-coloured background (black on the tan, white on the deeper tan, ...)
    static var onAccent: Color { Color(hex: p.onAccent) }

    // UIKit versions (navigation bar, tab bar, tab badges)
    static var uiBg: UIColor       { UIColor(hex: p.bg) }
    static var uiTxt: UIColor      { UIColor(hex: p.txt) }
    static var uiAccent: UIColor   { UIColor(hex: p.accent) }
    static var uiOnAccent: UIColor { UIColor(hex: p.onAccent) }

    private static let styleSizes: [(Font, CGFloat, Font.TextStyle, Bool)] = [   // font, size, scales with, Chinese Rocks?
        (.largeTitle, 34, .largeTitle, true), (.title, 28, .title, true), (.title2, 22, .title2, true),
        (.title3, 20, .title3, true), (.headline, 17, .headline, true), (.subheadline, 15, .subheadline, true),
        (.body, 17, .body, false), (.footnote, 13, .footnote, false),
        (.caption, 12, .caption, false), (.caption2, 11, .caption2, false)]

    /// A text style in the current theme: the system one, or in Red Dead Redemption 2 Chinese Rocks for titles and
    /// sub-titles (largeTitle ... subheadline) and Zilla Slab for running text (body, footnote, caption).
    /// (`.weight()` and `.bold()` can still be chained on the result; the fonts have one weight here.)
    static func font(_ style: Font) -> Font {
        if let fonts = ThemeStore.shared.theme.interfaceFonts,
           let m = styleSizes.first(where: { $0.0 == style }) {
            return .custom(m.3 || m.2 == .headline ? fonts.bold : fonts.medium, size: m.1, relativeTo: m.2)
        }
        guard ThemeStore.shared.theme.westernHeadings,
              let m = styleSizes.first(where: { $0.0 == style }) else { return style }
        if m.3 {
            let f = Face.display
            guard f.available else { return style }
            return .custom(f.name, size: m.1 * f.scale, relativeTo: m.2)
        }
        let f = Face.body
        guard f.available else { return style }
        return .custom(f.name, size: m.1 * f.scale, relativeTo: m.2)
    }

    /// Like `font`, but always the readable body font in Red Dead Redemption 2, even for the title/sub-title styles:
    /// for longer text that happens to be set in a sub-title size (descriptions, previews, page text).
    static func read(_ style: Font, bold: Bool = false) -> Font {
        if let fonts = ThemeStore.shared.theme.interfaceFonts,
           let m = styleSizes.first(where: { $0.0 == style }) {
            return .custom(bold ? fonts.bold : fonts.medium, size: m.1, relativeTo: m.2)
        }
        let f = Face.body
        guard ThemeStore.shared.theme.westernHeadings, f.available,
              let m = styleSizes.first(where: { $0.0 == style }) else { return bold ? style.bold() : style }
        return .custom(bold ? f.bold : f.name, size: m.1 * f.scale, relativeTo: m.2)
    }

    /// 19pt bold navigation bar header font matching the active theme.
    static var navHeaderFont: Font {
        if let fonts = ThemeStore.shared.theme.interfaceFonts {
            return .custom(fonts.bold, size: 19, relativeTo: .headline)
        }
        if ThemeStore.shared.theme.mono {
            return .system(size: 19, weight: .bold, design: .monospaced)
        }
        return .system(size: 19, weight: .bold)
    }

    /// Corner radius for cards: every theme keeps the rounded shape of the Dark theme
    static func cardRadius(_ r: CGFloat) -> CGFloat { r }

    /// Navigation bar, tab bar and tab badges. Bars that already exist keep the old look, so call this
    /// before the screens are rebuilt for a new theme (ThemeStore.select does).
    static func applyAppearance() {
        let theme = ThemeStore.shared.theme
        let mono = theme.mono

        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = uiBg
        nav.shadowColor = .clear
        var title: [NSAttributedString.Key: Any] = [.foregroundColor: uiTxt]
        var large: [NSAttributedString.Key: Any] = [.foregroundColor: uiTxt]
        if mono {
            title[.font] = UIFont.monospacedSystemFont(ofSize: 17, weight: .semibold)
            large[.font] = UIFont.monospacedSystemFont(ofSize: 34, weight: .bold)
            if theme.glowsText {
                let glow = NSShadow()
                glow.shadowColor = uiAccent.withAlphaComponent(0.6)
                glow.shadowBlurRadius = 6
                glow.shadowOffset = .zero
                title[.shadow] = glow
                large[.shadow] = glow
            } else if theme.pixelHeadings {
                // arcade title: hard block shadow and the pixel font
                let hard = NSShadow()
                hard.shadowColor = UIColor(hex: p.glow)
                hard.shadowBlurRadius = 0
                hard.shadowOffset = CGSize(width: 2, height: 2)
                title[.shadow] = hard
                large[.shadow] = hard
                if let f = UIFont(name: PixelFont.bold, size: 14) { title[.font] = f }
                if let f = UIFont(name: PixelFont.bold, size: 28) { large[.font] = f }
            }
        }
        if let fonts = theme.interfaceFonts {
            if let f = UIFont(name: fonts.bold, size: 17) { title[.font] = f }
            if let f = UIFont(name: fonts.largeTitle, size: 34) { large[.font] = f }
        }
        if theme.westernHeadings {
            // the game's lettering, a little bigger than the system sizes (17 / 34) since the letters are narrow
            // Chinese Rocks Rg, with a little letter spacing
            let face = Face.display
            if let f = face.ui(face.navTitle) ?? UIFont(name: Face.body.name, size: 26) { title[.font] = f; title[.kern] = face.navKern }
            if let f = face.ui(face.navLarge) ?? UIFont(name: Face.body.name, size: 44) { large[.font] = f; large[.kern] = face.navKern * 1.3 }
        }
        nav.titleTextAttributes = title
        nav.largeTitleTextAttributes = large
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav

        let tab = UITabBarAppearance()
        if #available(iOS 26.0, *) {
            // iOS 26's tab bar is a floating glass pill: no painted background behind it, so screens
            // scroll underneath instead of ending in a solid band (the pill itself stays glass)
            tab.configureWithTransparentBackground()
        } else {
            tab.configureWithOpaqueBackground()
            tab.backgroundColor = uiBg
        }
        tab.shadowColor = .clear
        // Tab badges in the app's accent colour with contrasting text. SwiftUI's .badge ignores
        // UITabBarItem.appearance().badgeColor, so it is set through UITabBarAppearance instead.
        let badgeText: [NSAttributedString.Key: Any] = [.foregroundColor: uiOnAccent]
        for item in [tab.stackedLayoutAppearance, tab.inlineLayoutAppearance, tab.compactInlineLayoutAppearance] {
            for state in [item.normal, item.selected] {
                state.badgeBackgroundColor = uiAccent
                state.badgeTextAttributes = badgeText
            }
            if mono {
                let f = UIFont.monospacedSystemFont(ofSize: 10, weight: .medium)
                item.normal.titleTextAttributes = [.font: f, .foregroundColor: UIColor(hex: p.muted)]
                item.selected.titleTextAttributes = [.font: f, .foregroundColor: uiAccent]
            } else if theme.usesGoogleSans,
                      let normal = UIFont(name: GoogleSansFont.medium, size: 10),
                      let selected = UIFont(name: GoogleSansFont.bold, size: 10) {
                item.normal.titleTextAttributes = [.font: normal, .foregroundColor: UIColor(hex: p.muted)]
                item.selected.titleTextAttributes = [.font: selected, .foregroundColor: uiAccent]
            }
        }
        // UIKit controls that SwiftUI wraps (segmented pickers, bar buttons) need the font set here as well
        let seg = UISegmentedControl.appearance()
        let barButton = UIBarButtonItem.appearance()
        if theme.westernHeadings, let f = Face.display.ui(Face.display.bar) ?? UIFont(name: Face.body.name, size: 17) {
            seg.setTitleTextAttributes([.font: f], for: .normal)
            seg.setTitleTextAttributes([.font: f], for: .selected)
            barButton.setTitleTextAttributes([.font: f], for: .normal)
            barButton.setTitleTextAttributes([.font: f], for: .highlighted)
        } else if theme.pixelHeadings, let f = UIFont(name: PixelFont.bold, size: 11) {
            // Retro: pixel font on the segmented pickers (All / Unread, ...) and bar buttons
            seg.setTitleTextAttributes([.font: f], for: .normal)
            seg.setTitleTextAttributes([.font: f], for: .selected)
            barButton.setTitleTextAttributes([.font: f], for: .normal)
            barButton.setTitleTextAttributes([.font: f], for: .highlighted)
        } else if theme.mono {
            // Terminal: monospaced
            let f = UIFont.monospacedSystemFont(ofSize: 14, weight: .medium)
            seg.setTitleTextAttributes([.font: f], for: .normal)
            seg.setTitleTextAttributes([.font: f], for: .selected)
            barButton.setTitleTextAttributes([.font: f], for: .normal)
            barButton.setTitleTextAttributes([.font: f], for: .highlighted)
        } else if theme.usesGoogleSans, let f = UIFont(name: GoogleSansFont.medium, size: 13),
                  let bold = UIFont(name: GoogleSansFont.bold, size: 13),
                  let bar = UIFont(name: GoogleSansFont.medium, size: 17) {
            seg.setTitleTextAttributes([.font: f], for: .normal)
            seg.setTitleTextAttributes([.font: bold], for: .selected)
            barButton.setTitleTextAttributes([.font: bar], for: .normal)
            barButton.setTitleTextAttributes([.font: bar], for: .highlighted)
        } else {
            seg.setTitleTextAttributes(nil, for: .normal)
            seg.setTitleTextAttributes(nil, for: .selected)
            barButton.setTitleTextAttributes(nil, for: .normal)
            barButton.setTitleTextAttributes(nil, for: .highlighted)
        }
        if theme.westernHeadings, let f = Face.display.ui(Face.display.tab) ?? UIFont(name: Face.body.name, size: 15) {
            // tab bar labels: Chinese Rocks Rg; the kern keeps the narrow capitals from touching and
            // "Assignments" still fits its slot (about 71 pt wide at this size)
            for item in [tab.stackedLayoutAppearance, tab.inlineLayoutAppearance, tab.compactInlineLayoutAppearance] {
                item.normal.titleTextAttributes = [.font: f, .kern: Face.display.tabKern, .foregroundColor: UIColor(hex: p.muted)]
                item.selected.titleTextAttributes = [.font: f, .kern: Face.display.tabKern, .foregroundColor: uiAccent]
            }
        }
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 255) / 255,
                  green: Double((hex >> 8) & 255) / 255,
                  blue: Double(hex & 255) / 255)
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 255) / 255,
                  green: CGFloat((hex >> 8) & 255) / 255,
                  blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

// Card background. Dark: soft glow (the 10/30/64px rgba(28,28,28) shadows from the userscript).
// Light: a gentle drop shadow and a thin outline, since a glow doesn't show on a light page.
// Terminal: a green glow and a thin green outline, like a terminal window.
// Red Dead: flat black card, dark-red outline, red strip on top and a dark drop shadow, like the game's banners.
// Retro: the usual rounded corners with a thick outline and a hard offset block shadow, like an arcade bezel.
struct GlowCard: ViewModifier {
    var radius: CGFloat = 14
    var compact: Bool = false
    @ObservedObject private var themes = ThemeStore.shared
    func body(content: Content) -> some View {
        // One fixed structure (only the values change), so switching theme never rebuilds what is inside the card
        let p = themes.theme.palette
        let pixel = p.card == .pixel
        let western = p.card == .western
        let notebook = themes.theme.isNotebook
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius(radius), style: .continuous)
        let g = Color(hex: p.glow)
        // three shadow layers: colour, blur, x offset, y offset
        let layers: [(Color, CGFloat, CGFloat, CGFloat)]
        switch p.card {
        case .glow, .terminal:
            layers = compact
                ? [(g.opacity(0.75), 4, 0, 0), (g.opacity(0.30), 10, 0, 0), (Color.clear, 0, 0, 0)]
                : [(g.opacity(0.85), 5, 0, 0), (g.opacity(0.5), 15, 0, 0), (g.opacity(0.25), 32, 0, 0)]
        case .soft:
            layers = [(Color.black.opacity(0.06), 6, 0, 2), (Color.black.opacity(0.04), 18, 0, 6), (Color.clear, 0, 0, 0)]
        case .pixel:
            // Notebook draws its block shadow as its own shape behind the card (see below), so the outline is never doubled
            layers = notebook ? [(Color.clear, 0, 0, 0), (Color.clear, 0, 0, 0), (Color.clear, 0, 0, 0)]
                              : [(g, 0, p.hardOffset, p.hardOffset), (Color.clear, 0, 0, 0), (Color.clear, 0, 0, 0)]
        case .western:
            layers = [(Color.black.opacity(0.7), 6, 0, 3), (Color.black.opacity(0.45), 18, 0, 8), (Color.clear, 0, 0, 0)]
        }
        return content
            .background(Color(hex: p.surface))
            // western: a red banner along the top edge with a torn-paper lower edge (inside the rounded corners)
            .overlay(alignment: .top) { TornBand().fill(Color(hex: p.accent)).frame(height: western ? 9 : 0) }
            .clipShape(shape)
            .overlay(shape.stroke(Color(hex: p.line), lineWidth: p.card == .glow ? 0 : (pixel ? p.hardLine : 1)))
            .background {
                if notebook { shape.fill(g).offset(x: p.hardOffset, y: p.hardOffset) }
            }

            .shadow(color: layers[0].0, radius: layers[0].1, x: layers[0].2, y: layers[0].3)
            .shadow(color: layers[1].0, radius: layers[1].1, x: layers[1].2, y: layers[1].3)
            .shadow(color: layers[2].0, radius: layers[2].1, x: layers[2].2, y: layers[2].3)
    }
}
extension View {
    func glowCard(radius: CGFloat = 14, compact: Bool = false) -> some View {
        modifier(GlowCard(radius: radius, compact: compact))
    }
}

// MARK: - Notebook widgets
enum NotebookFolder { static let tabHeight: CGFloat = 17 }

// The tab of a folder: rounded on the top corners, flat at the bottom (that part is hidden behind the card)
struct FolderTabShape: Shape {
    var radius: CGFloat = 12
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + radius))
        p.addArc(center: CGPoint(x: r.minX + radius, y: r.minY + radius), radius: radius,
                 startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.addLine(to: CGPoint(x: r.maxX - radius, y: r.minY))
        p.addArc(center: CGPoint(x: r.maxX - radius, y: r.minY + radius), radius: radius,
                 startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

// Notebook: a black folder tab behind a card
struct NotebookFolderTab<Content: View>: View {
    private let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        ZStack(alignment: .topLeading) {
            FolderTabShape()
                .fill(Theme.line)
                .frame(width: 87, height: NotebookFolder.tabHeight + 14)
                .padding(.leading, 7)
            content.padding(.top, NotebookFolder.tabHeight)
        }
    }
}

// Notebook artwork for the course covers and the course page header: a dot grid with a few flat shapes in a thick
// outline, like stickers on a page. `soft` is the quieter version behind the text of the course page.
struct NotebookPattern: View {
    var seed: Int = 0
    var soft: Bool = false
    @ObservedObject private var themes = ThemeStore.shared

    var body: some View {
        let dark = themes.theme.scheme == .dark
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let unit = min(w, h)
            let k = CGFloat(abs(seed) % 3)
            let accent = Theme.accent   // yellow in Notebook, white in Notebook dark

            // dot grid
            var dots = Path()
            let step: CGFloat = 14
            var y = step / 2
            while y < h {
                var x = step / 2
                while x < w {
                    dots.addEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
                    x += step
                }
                y += step
            }
            ctx.fill(dots, with: .color((dark ? Color.white : Color.black).opacity(soft ? 0.10 : 0.14)))

            let outline = (dark ? Color.white : Color.black).opacity(soft ? 0.45 : 0.7)
            let pale = Color.white.opacity(dark ? 0.10 : 0.22)
            let style = StrokeStyle(lineWidth: soft ? 2.5 : 2, lineJoin: .round)
            func draw(_ path: Path, _ fill: Color) {
                ctx.fill(path, with: .color(fill))
                ctx.stroke(path, with: .color(outline), style: style)
            }

            // big circle, top right
            let r = unit * 0.27
            let cx = w * 0.80, cy = h * (0.26 + 0.04 * k)
            draw(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)),
                 soft ? Color.white.opacity(dark ? 0.08 : 0.45) : accent.opacity(dark ? 0.32 : 0.45))

            // tilted rounded square, bottom right
            let s = unit * 0.30
            let t = CGAffineTransform(translationX: w * 0.92, y: h * 0.78).rotated(by: (-18 + 14 * k) * .pi / 180)
            draw(Path(roundedRect: CGRect(x: -s / 2, y: -s / 2, width: s, height: s), cornerRadius: s * 0.22).applying(t),
                 soft ? accent.opacity(dark ? 0.35 : 0.6) : pale)

            // small triangle, top middle (covers only)
            if !soft {
                let tc = CGPoint(x: w * 0.50, y: h * 0.18), e = unit * 0.09
                var tri = Path()
                tri.move(to: CGPoint(x: tc.x, y: tc.y - e))
                tri.addLine(to: CGPoint(x: tc.x + e, y: tc.y + e))
                tri.addLine(to: CGPoint(x: tc.x - e, y: tc.y + e))
                tri.closeSubpath()
                draw(tri, pale)
            }
        }
    }
}

// The warm yellow page behind the course header in the Notebook theme
struct NotebookHeaderArt: View {
    @ObservedObject private var themes = ThemeStore.shared
    var body: some View {
        let dark = themes.theme.scheme == .dark
        ZStack {
            LinearGradient(colors: dark ? [Color(hex: 0x1E1E1E), Color(hex: 0x111111)]   // dark and neutral: the light text stays readable
                                        : [Color(hex: 0xFAE9B4), Color(hex: 0xF5D98C)],
                           startPoint: .top, endPoint: .bottom)
            NotebookPattern(seed: 1, soft: true)
        }
    }
}

// Icon in a settings row. Notebook: dark icon in a light grey rounded square. Other themes: the bare accent-coloured icon.
struct RowIcon<Content: View>: View {
    private let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        if ThemeStore.shared.theme.isNotebook {
            content
                .font(.system(size: 18, weight: .regular))
                .foregroundColor(Theme.txt)
                .frame(width: 34, height: 34)
                .background(Color(hex: ThemeStore.shared.theme.scheme == .dark ? 0x2E2E30 : 0xF2F2F4), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            content.foregroundColor(Theme.accent).frame(width: 26)
        }
    }
}

// Line between two rows of a card. Notebook: thin light grey, starting at the text. Other themes: the usual full-width line.
struct RowDivider: View {
    var body: some View {
        if ThemeStore.shared.theme.isNotebook {
            Rectangle().fill(Theme.softLine).frame(height: 1).padding(.leading, 64)
        } else {
            Rectangle().fill(Theme.line).frame(height: 1)
        }
    }
}

extension String {
    private func decodeOnce() -> String {
        guard contains("&") else { return self }
        let named: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
            "nbsp": " ", "ndash": "\u{2013}", "mdash": "\u{2014}", "hellip": "\u{2026}",
            "lsquo": "\u{2018}", "rsquo": "\u{2019}", "ldquo": "\u{201C}", "rdquo": "\u{201D}", "copy": "\u{A9}"]
        guard let re = try? NSRegularExpression(pattern: "&(#[xX][0-9A-Fa-f]+|#[0-9]+|[A-Za-z]+);") else { return self }
        let ns = self as NSString
        var result = ""
        var last = 0
        for m in re.matches(in: self, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let ent = ns.substring(with: m.range(at: 1))
            var rep: String? = nil
            if ent.hasPrefix("#x") || ent.hasPrefix("#X") {
                if let n = UInt32(ent.dropFirst(2), radix: 16), let u = Unicode.Scalar(n) { rep = String(Character(u)) }
            } else if ent.hasPrefix("#") {
                if let n = UInt32(ent.dropFirst()), let u = Unicode.Scalar(n) { rep = String(Character(u)) }
            } else { rep = named[ent] }
            result += rep ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    /// "Foo &amp; Bar" -> "Foo & Bar" (Moodle HTML-encodes names; runs twice for double-encoded text)
    var decodedEntities: String {
        var s = self
        for _ in 0..<2 { let n = s.decodeOnce(); if n == s { break }; s = n }
        return s
    }

    var plainText: String {
        var s = replacingOccurrences(of: "<br\\s*/?>|</p>|</div>|</li>", with: "\n",
                                     options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return s.decodedEntities.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// Making a DateFormatter is slow, and lists call fmt for every row on every redraw: the two kinds are made once
private let fmtWithTime: DateFormatter = { let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; return f }()
private let fmtDateOnly: DateFormatter = { let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .none; return f }()

func fmt(_ ts: Int?, time: Bool = true) -> String {
    guard let ts, ts > 0 else { return "-" }
    return (time ? fmtWithTime : fmtDateOnly).string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
}

// Dark CSS injected into every page shown in the in-app web view
// (trimmed port of the userscript's stylesheet).
// Notes: text colour is only forced on the page/body and headings and is otherwise inherited, so coloured status
// text and text inside buttons keep their own colour; the <style> is moved to the very end of the document once
// the page's own stylesheets have loaded, so it wins over Moodle's !important rules.
enum WebTheme {
    static let js = #"""
    (function(){
      if (window.__amoledTheme) return;
      window.__amoledTheme = true;
      var s=document.createElement('style');
      s.id='amoled-theme';
      s.textContent=`
      :root{--amoled-bg:#000;--amoled-surface:#060606;--amoled-surface-2:#0b0b0b;--amoled-border:#1c1c1c;
        --amoled-text:#e6e6e6;--amoled-muted:#9a9a9a;--amoled-accent:#D2B48C;
        --bs-body-bg:#000;--bs-body-color:#e6e6e6;--bs-border-color:#1c1c1c;--bs-link-color:#D2B48C;
        --bs-primary:#D2B48C;--bs-primary-rgb:210,180,140;--bs-secondary-color:#9a9a9a;--bs-emphasis-color:#e6e6e6;
        color-scheme:dark;accent-color:#D2B48C}
      html,body,#page,#page-wrapper,#page-content,#region-main,#region-main-box,#topofscroll,.main-inner,.drawers{background:#000!important}
      body,#region-main{color:#e6e6e6!important}
      .navbar,nav.navbar,.primary-navigation,.secondary-navigation,.drawer,.drawer-left,.drawer-right,.moremenu{background:#000!important;border-color:transparent!important;box-shadow:none!important}
      .card,.block,.box,.well,.list-group-item,.popover,.modal-content,.dropdown-menu,.generalbox,.activity-item,.course-content .section,.que .content,.que .info,.bg-white,.bg-light,.table-light{background:#060606!important;border-color:#1c1c1c!important;box-shadow:none!important}
      .card,.block,.well,.list-group-item,.popover,.modal-content,.dropdown-menu,.generalbox,.activity-item{color:#e6e6e6}
      h1,h2,h3,h4,h5,h6,legend,.text-dark,.text-body,.card-title,.breadcrumb-item{color:#e6e6e6!important}
      .text-muted,.text-secondary,small,.small,.dimmed_text,.text-black-50{color:#9a9a9a!important}
      a:not(.btn):not(.nav-link):not(.dropdown-item):not(.page-link):not(.badge){color:#D2B48C}
      input,select,textarea,.form-control,.form-select,.custom-select,.input-group-text{background-color:#060606!important;color:#e6e6e6!important;border-color:#1c1c1c!important}
      .form-check-input{background-color:#060606!important;border-color:#3a3a3a!important}
      .form-check-input:checked{background-color:#D2B48C!important;border-color:#D2B48C!important}
      .btn-primary,.btn-primary:hover,.btn-primary:focus,.btn-primary:active,.bg-primary{background:#D2B48C!important;border-color:#D2B48C!important;color:#000!important}
      .btn-primary *,.bg-primary *,.progress-bar *{color:#000!important}
      .btn-outline-primary,.btn-outline-primary:hover{background:transparent!important;border-color:#D2B48C!important;color:#D2B48C!important}
      .btn-secondary,.btn-light,.btn-outline-secondary,.btn-default{background:#0b0b0b!important;color:#e6e6e6!important;border-color:#1c1c1c!important}
      .btn-secondary *,.btn-light *,.btn-outline-secondary *,.btn-default *{color:#e6e6e6!important}
      .btn-link{color:#D2B48C!important}
      .btn-check:checked+.btn,.btn.active,.btn:active{background:#D2B48C!important;border-color:#D2B48C!important;color:#000!important}
      .badge.bg-primary,.badge-primary{background:#D2B48C!important;color:#000!important}
      .progress{background:#1c1c1c!important}
      .progress-bar{background:#D2B48C!important;color:#000!important}
      .alert{background:#0b0b0b!important;color:#e6e6e6!important;border-color:#1c1c1c!important}
      table,.table,.generaltable{--bs-table-bg:transparent;--bs-table-color:#e6e6e6;--bs-table-striped-bg:#060606;--bs-table-striped-color:#e6e6e6;--bs-table-hover-bg:#0b0b0b;--bs-table-hover-color:#e6e6e6;--bs-table-border-color:#1c1c1c;color:#e6e6e6;border-color:#1c1c1c!important}
      .table>:not(caption)>*>*,.generaltable td,.generaltable th,.generaltable .cell{background-color:transparent!important;border-color:#1c1c1c!important}
      .table-striped>tbody>tr:nth-of-type(odd)>*,.generaltable tbody tr:nth-of-type(odd)>*{background-color:#060606!important}
      .generaltable thead th,.generaltable .header,.table thead th{background-color:#0a0a0a!important}
      .nav-tabs{border-color:#1c1c1c!important}
      .nav-tabs .nav-link,.nav-pills .nav-link{color:#9a9a9a!important;background:transparent!important;border-color:transparent!important}
      .nav-link.active,.nav-tabs .nav-link.active,.nav-pills .nav-link.active{color:#D2B48C!important;background:transparent!important;border-bottom-color:#D2B48C!important}
      .page-link{background:#060606!important;border-color:#1c1c1c!important;color:#D2B48C!important}
      .page-item.active .page-link{background:#D2B48C!important;border-color:#D2B48C!important;color:#000!important}
      .dropdown-item{color:#e6e6e6!important}
      .dropdown-item:hover,.dropdown-item:focus{background:#1c1c1c!important}
      hr{border-color:#1c1c1c!important}
      /* quiz pages: attempt, summary and review */
      .que .info{background:transparent!important;border:0!important;box-shadow:none!important}
      .que .info .no,.que .info .qno{color:#fff!important;font-weight:700!important}
      .que .info .state,.que .info .grade{color:#9a9a9a!important}
      .que .info .questionflag,.que .info .questionflag label{color:#c9ad86!important}
      .que .content{background:#0f0f0f!important;border:1px solid rgba(210,180,140,.22)!important;border-radius:6px!important;box-shadow:none!important}
      .que .formulation,.que .qtext,.que .answer label,.que .answer .flex-fill{color:#e6e6e6!important}
      .que .answer .answernumber{color:#e6e6e6!important}
      .que .answer .form-check-input[type=radio],.que .answer input[type=radio]{background-color:#05070c!important;border:1.5px solid #3a4a6a!important}
      .que .answer .form-check-input[type=checkbox],.que .answer input[type=checkbox]{background-color:#05070c!important;border:1.5px solid #3a4a6a!important}
      .que .answer .form-check-input:checked{background-color:#D2B48C!important;border-color:#D2B48C!important}
      .que .qtype_multichoice_clearchoice a,.que .qtype_multichoice_clearchoice button,.que .qtype_multichoice_clearchoice .btn-link{color:#D2B48C!important;font-weight:600!important;background:transparent!important;border:0!important}
      .que .outcome,.que .specificfeedback,.que .generalfeedback,.que .rightanswer,.que .feedback,.que .comment{background:#0b0b0b!important;color:#e6e6e6!important;border-color:#1c1c1c!important}
      .que.correct .info .state,.que .correct{color:#6fcf97!important}
      .que.incorrect .info .state,.que .incorrect{color:#eb7d6b!important}
      #quiz-timer,#quiz-timer-wrapper,#quiz-time-left{background:#0b0b0b!important;color:#e6e6e6!important;border-color:#1c1c1c!important;box-shadow:none!important}
      #quiz-timer .btn,#quiz-timer-wrapper .btn,#quiz-timer a{background:#0b0b0b!important;color:#e6e6e6!important;border:1px solid #1c1c1c!important}
      #mod_quiz_navblock,#mod_quiz_navblock .card-body,.mod_quiz-navblock{background:transparent!important;border:0!important}
      .qn_buttons .qnbutton,#mod_quiz_navblock .qnbutton{background:#0b0b0b!important;color:#e6e6e6!important;border:0!important;border-radius:3px!important;box-shadow:none!important}
      .qn_buttons .qnbutton .trafficlight,#mod_quiz_navblock .qnbutton .trafficlight{background:transparent!important}
      .qn_buttons .qnbutton.answersaved,.qn_buttons .qnbutton.complete{box-shadow:inset 0 -3px 0 #D2B48C!important}
      .qn_buttons .qnbutton.thispage{outline:1px solid #D2B48C!important}
      .qn_buttons .qnbutton.flagged .thispageholder,.qn_buttons .qnbutton .flagged{color:#D2B48C!important}
      .mod_quiz-next-nav,input.mod_quiz-next-nav,.submitbtns .btn-primary{background:#D2B48C!important;border-color:#D2B48C!important;color:#000!important}
      .mod_quiz-prev-nav{background:#0b0b0b!important;color:#e6e6e6!important;border-color:#1c1c1c!important}
      .quizinfo,.quizattempt,.quizreviewsummary th,.quizreviewsummary td{color:#e6e6e6!important;border-color:#1c1c1c!important}
      .navbar-brand,#page-footer,footer{display:none!important}
      *,*::before,*::after{transition:none!important}
      `;
      function put(){ (document.documentElement||document).appendChild(s); }   // re-appending moves it to the end
      put();
      document.addEventListener('DOMContentLoaded', put);
      window.addEventListener('load', put);
    })();
    """#
}

// MARK: - Notebook: square buttons, back button, flat cards

/// Square outlined button: white, thick black outline, solid black block shadow to the bottom right.
struct NotebookSquare<Content: View>: View {
    var size: CGFloat = 39
    private let content: Content
    init(size: CGFloat = 39, @ViewBuilder content: () -> Content) { self.size = size; self.content = content() }
    var body: some View {
        let p = ThemeStore.shared.palette
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        content
            .frame(width: size, height: size)
            .background(Color(hex: p.surface), in: shape)
            .overlay(shape.stroke(Color(hex: p.line), lineWidth: p.hardLine))
            .background(shape.fill(Color(hex: p.glow)).offset(x: 3, y: 3))
    }
}

/// The square back button of the Notebook theme (arrow in an outlined square)
struct NotebookBackLabel: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            NotebookSquare { Image(systemName: "arrow.left").font(.system(size: 19, weight: .semibold)).foregroundColor(Theme.txt) }
                .padding(.trailing, 3).padding(.bottom, 3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back")
    }
}

/// Leading toolbar item with the square back button. On iOS 26 the system's glass background behind bar buttons is switched off.
struct NotebookBackToolbar: ToolbarContent {
    let action: () -> Void
    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .navigationBarLeading) { NotebookBackLabel(action: action) }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .navigationBarLeading) { NotebookBackLabel(action: action) }
        }
    }
}

/// Hiding the system back button switches off iOS's swipe back from the left edge; this keeps it working on the screen it is attached to.
private final class PermissiveEdgePop: NSObject, UIGestureRecognizerDelegate {
    static let shared = PermissiveEdgePop()
    weak var nav: UINavigationController?
    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { (nav?.viewControllers.count ?? 0) > 1 }
}
private struct KeepEdgeSwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ vc: Controller, context: Context) {}
    final class Controller: UIViewController {
        private weak var saved: UIGestureRecognizerDelegate?
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let nav = navigationController, let g = nav.interactivePopGestureRecognizer else { return }
            if g.delegate !== PermissiveEdgePop.shared { saved = g.delegate }
            PermissiveEdgePop.shared.nav = nav
            g.delegate = PermissiveEdgePop.shared
            g.isEnabled = true
        }
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            if let g = navigationController?.interactivePopGestureRecognizer, g.delegate === PermissiveEdgePop.shared { g.delegate = saved }
        }
    }
}

/// Observes the vertical UIScrollView of the enclosing screen so the top navbar fade appears when scrolled.
private struct TopScrollProbe: UIViewRepresentable {
    let onChange: (CGFloat) -> Void
    var onDetach: () -> Void = {}

    func makeUIView(context: Context) -> ProbeView {
        let v = ProbeView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        v.onChange = onChange
        v.onDetach = onDetach
        return v
    }

    func updateUIView(_ v: ProbeView, context: Context) {
        v.onChange = onChange
        v.onDetach = onDetach
        v.attachIfNeeded()
    }

    final class ProbeView: UIView {
        var onChange: (CGFloat) -> Void = { _ in }
        var onDetach: () -> Void = {}
        private var observation: NSKeyValueObservation?
        private weak var observedScrollView: UIScrollView?
        private var retryTimer: Timer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                retryTimer?.invalidate()
                retryTimer = nil
                let hadObservation = observation != nil
                observation = nil
                observedScrollView = nil
                if hadObservation {
                    DispatchQueue.main.async { [weak self] in self?.onDetach() }
                }
            } else {
                attachIfNeeded()
                if observation == nil && retryTimer == nil {
                    retryTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] t in
                        guard let self, self.window != nil else { t.invalidate(); return }
                        self.attachIfNeeded()
                        if self.observation != nil {
                            t.invalidate()
                            self.retryTimer = nil
                        }
                    }
                }
            }
        }

        private func findScrollView() -> UIScrollView? {
            var v: UIView? = superview
            while let cur = v {
                if let sv = cur as? UIScrollView, isEligible(sv) { return sv }
                v = cur.superview
            }
            var stopView: UIView?
            var responder: UIResponder? = self
            while let r = responder {
                if let vc = r as? UIViewController {
                    stopView = vc.view
                    break
                }
                responder = r.next
            }
            var ancestor: UIView? = superview
            while let a = ancestor {
                if let sv = searchDescendants(of: a) { return sv }
                if a === stopView { break }
                ancestor = a.superview
            }
            return nil
        }

        private func searchDescendants(of root: UIView) -> UIScrollView? {
            var queue: [UIView] = [root]
            while !queue.isEmpty {
                let cur = queue.removeFirst()
                if cur === self { continue }
                if let sv = cur as? UIScrollView, isEligible(sv) { return sv }
                queue.append(contentsOf: cur.subviews)
            }
            return nil
        }

        private func isEligible(_ sv: UIScrollView) -> Bool {
            if sv is UITextView { return false }
            if sv.isPagingEnabled || sv.alwaysBounceHorizontal { return false }
            let supName = String(describing: type(of: sv.superview as Any))
            if supName.contains("WKWebView") || supName.contains("PDFView") { return false }
            let isVertical = sv.showsVerticalScrollIndicator || sv.alwaysBounceVertical || sv.contentSize.height > sv.bounds.height
            return isVertical && sv.bounds.height > 80
        }

        func attachIfNeeded() {
            if let existing = observedScrollView, existing.window != nil, observation != nil { return }
            observation = nil
            observedScrollView = nil
            guard window != nil, let sv = findScrollView() else { return }
            observedScrollView = sv
            observation = sv.observe(\.contentOffset, options: [.new]) { [weak self] s, _ in
                self?.report(s)
            }
            DispatchQueue.main.async { [weak self, weak sv] in
                if let sv { self?.report(sv) }
            }
        }

        private func report(_ s: UIScrollView) {
            onChange(s.contentOffset.y + s.adjustedContentInset.top)
        }
    }
}

/// Fades scrolled content smoothly under the top navigation bar using the same 28pt 3-stop gradient as CourseDetailView's TopFadeMask.
struct TopNavFade: ViewModifier {
    var enabled: Bool = true
    @State private var scrolled: CGFloat = 0

    func body(content: Content) -> some View {
        if enabled {
            let progress = Double(min(max(scrolled / 18, 0), 1))
            content
                .noTopEdgeEffect()
                .background(
                    TopScrollProbe(
                        onChange: { y in
                            let clamped = min(max(y, 0), 20)
                            if abs(clamped - scrolled) > 0.5 { scrolled = clamped }
                        },
                        onDetach: { scrolled = 0 }
                    )
                )
                .overlay(alignment: .top) {
                    VStack(spacing: 0) {
                        Theme.bg
                            .ignoresSafeArea(edges: .top)
                            .frame(height: 0)
                        LinearGradient(stops: [
                            .init(color: Theme.bg, location: 0),
                            .init(color: Theme.bg.opacity(0.65), location: 0.45),
                            .init(color: Theme.bg.opacity(0), location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                        .frame(height: 28)
                    }
                    .opacity(progress)
                    .allowsHitTesting(false)
                }
        } else {
            content
        }
    }
}

/// Notebook: replaces the system back button (liquid glass on iOS 26) with the square one. Also applies the top navbar scroll fade.
struct NotebookBack: ViewModifier {
    var topFade: Bool = true
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var themes = ThemeStore.shared
    func body(content: Content) -> some View {
        let base = content.modifier(TopNavFade(enabled: topFade))
        if themes.theme.isNotebook {
            base
                .navigationBarBackButtonHidden(true)
                .toolbar { NotebookBackToolbar { dismiss() } }
                .background(KeepEdgeSwipeBack())
        } else {
            base
        }
    }
}

/// Left-aligned 19pt bold navigation bar header next to the back button (same style as AssignmentView).
struct LeftHeaderTitle: ViewModifier {
    let title: String
    var subtitle: String? = nil

    func body(content: Content) -> some View {
        content
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    if let subtitle, !subtitle.isEmpty {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title)
                                .font(Theme.navHeaderFont)
                                .foregroundColor(Theme.txt)
                                .lineLimit(1)
                            Text(subtitle)
                                .font(Theme.font(.caption))
                                .foregroundColor(Theme.muted)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(title)
                            .font(Theme.navHeaderFont)
                            .foregroundColor(Theme.txt)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
    }
}

/// A card with the theme's glow / outline effect.
struct FlatCard: ViewModifier {
    var radius: CGFloat = 14
    func body(content: Content) -> some View {
        content.glowCard(radius: radius)
    }
}
extension View {
    func appHeader(_ title: String, subtitle: String? = nil) -> some View { modifier(LeftHeaderTitle(title: title, subtitle: subtitle)) }
    func notebookBack(topFade: Bool = true) -> some View { modifier(NotebookBack(topFade: topFade)) }
    func topNavFade(_ enabled: Bool = true) -> some View { modifier(TopNavFade(enabled: enabled)) }
    func flatCard(radius: CGFloat = 14) -> some View { modifier(FlatCard(radius: radius)) }
}
