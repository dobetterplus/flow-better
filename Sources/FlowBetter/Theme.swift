import AppKit
import CoreText
import SwiftUI

// The DoBetter skin:
// navy canvas, gold as the single accent, Sora type. Everything in the main window reads from here.

// The DoBetter Mac app look (locked 12/11/2026).
// Colors come in a light and a dark column and follow the system appearance. Sora type, gold only as a small accent.

enum Theme {
    /// A color that switches with the window's appearance (light, dark).
    static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: pairNS(light, dark))
    }

    static func pairNS(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            return NSColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }

    // Brand
    static let navy = Color(hex: 0x08488F)
    static let blue = Color(hex: 0x1666BA)
    static let gold = Color(hex: 0xFCBC04)
    /// Listening red (a recording light), the only non-brand color.
    static let stop = Color(hex: 0xD83A3A)

    // Content area
    static let canvas = pair(0xF1F4F9, 0x191D24)
    static let bar = pair(0xFFFFFF, 0x191D24)
    static let card = pair(0xFFFFFF, 0x191D24)
    static let cardEdge = pair(0xD4DDE9, 0x353E4A)
    static let rowLine = pair(0xE8EEF6, 0x353E4A)
    static let line = pair(0xDCE3EE, 0x353E4A)
    static let field = pair(0xFFFFFF, 0x242B35)
    static let fieldEdge = pair(0xCBD6E6, 0x536278)
    static let searchBg = pair(0xFFFFFF, 0x252C36)
    static let searchEdge = pair(0xCBD6E6, 0x353E4A)
    static let ink = pair(0x0B192C, 0xF5F8FF)
    static let secondary = pair(0x475870, 0xC2CCDA)
    static let muted = pair(0x64748B, 0xAFBDD0)
    static let icon = pair(0x687A93, 0xB6C6DA)
    static let wash = pair(0xF5F8FD, 0x252C36)
    static let tint = pair(0xE8F1FC, 0x203D5E)
    static let accent = pair(0x08488F, 0x9CCBF7)
    static let focus = pair(0x1666BA, 0x9CCBF7)
    /// Primary button fill.
    static let buttonFill = pair(0x08488F, 0x1666BA)
    static let buttonEdge = pair(0x063C78, 0x9CCBF7).opacity(1)
    static let titleDo = pair(0x08488F, 0x9CCBF7)
    static let titleBetter = pair(0x1666BA, 0x5FAAF5)

    static let paperNS = pairNS(0xF1F4F9, 0x191D24)

    /// Rail gradient (strong, top to bottom).
    static let railGradient = LinearGradient(
        stops: [.init(color: pair(0x2479CF, 0x1A64B3), location: 0),
                .init(color: pair(0x0D55A3, 0x0A4A92), location: 0.30),
                .init(color: pair(0x08488F, 0x073A73), location: 0.57),
                .init(color: pair(0x052F62, 0x03193A), location: 1)],
        startPoint: UnitPoint(x: 0.25, y: 0), endPoint: UnitPoint(x: 0.75, y: 1))

    /// Sora, bundled with the app. Falls back to the system face if the file is missing.
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let name: String
        switch weight {
        case .light, .thin, .ultraLight: name = "Sora-Light"
        case .medium: name = "Sora-Medium"
        case .semibold: name = "Sora-SemiBold"
        case .bold, .heavy, .black: name = "Sora-Bold"
        default: name = "Sora-Regular"
        }
        if NSFont(name: name, size: size) != nil { return .custom(name, size: size) }
        return .system(size: size, weight: weight)
    }

    /// Registers the Sora files build.sh copies into the app. Harmless if Sora is already installed.
    static func registerFonts() {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return }
        for file in files where file.pathExtension.lowercased() == "ttf" {
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        }
    }
}


extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// The primary button (Add, Start): navy with a gold "+" in light mode, brighter blue in dark.
struct PrimaryButtonStyle: ButtonStyle {
    var plus = false
    var fill: Color? = nil
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            if plus { Image(systemName: "plus").font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.gold) }
            configuration.label.font(Theme.font(14, .semibold)).tracking(-0.14)
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 22)
        .frame(height: 44)
        .background(fill ?? Theme.buttonFill)
        .overlay(Color.white.opacity(configuration.isPressed ? 0.14 : 0))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.buttonEdge.opacity(0.9), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.16), radius: 1.5, y: 1)
        .opacity(isEnabled ? 1 : 0.45)
        .contentShape(Rectangle())
    }
}

/// Quiet secondary buttons: field color, hairline edge.
struct QuietButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.font(12, .medium))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(configuration.isPressed ? Theme.tint : Theme.field)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.fieldEdge, lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

/// Small icon buttons on a row (edit, delete, copy): grey icon, tinted square on hover.
struct IconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration)
    }

    struct IconButtonBody: View {
        let configuration: ButtonStyle.Configuration
        @StateObject private var hover = ViewState()

        var body: some View {
            let lit = hover.on || configuration.isPressed
            configuration.label
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(lit ? Theme.accent : Theme.icon)
                .frame(width: 34, height: 34)
                .background(lit ? Theme.tint : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(Rectangle())
                .onHover { hover.on = $0 }
        }
    }
}

/// A square check box, blue when on.
struct BrandToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(configuration.isOn ? Theme.buttonFill : Theme.field)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(configuration.isOn ? Theme.buttonFill : Theme.fieldEdge, lineWidth: 1.2)
                    if configuration.isOn {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(Color.white)
                    }
                }
                .frame(width: 18, height: 18)
                configuration.label
                    .font(Theme.font(14, .medium))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
    }
}

/// Text boxes: field color, hairline edge, 10 px corners.
struct BrandTextFieldStyle: TextFieldStyle {
    var height: CGFloat = 36

    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .textFieldStyle(.plain)
            .font(Theme.font(13))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 14)
            .frame(height: height)
            .background(Theme.field)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.fieldEdge, lineWidth: 1))
    }
}

/// The "+" from the DoBetter logo (the title mark).
struct PlusMark: View {
    var size: CGFloat = 13
    var color: Color = Theme.gold

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 1).fill(color).frame(width: size, height: size * 0.28)
            RoundedRectangle(cornerRadius: 1).fill(color).frame(width: size * 0.28, height: size)
        }
        .frame(width: size, height: size)
    }
}

/// The real DoBetter logo, drawn from the SVG at 18 px tall; light-ground or dark-ground colors.
struct DoBetterLogo: View {
    @Environment(\.colorScheme) private var scheme
    private static let lightImage = NSImage(data: Data(LogoSVG.light.utf8))
    private static let darkImage = NSImage(data: Data(LogoSVG.dark.utf8))

    var body: some View {
        if let image = scheme == .dark ? Self.darkImage : Self.lightImage {
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(7993.0 / 1269.0, contentMode: .fit)
                .frame(width: 113, height: 18)
                .accessibilityLabel("DoBetter")
        } else {
            EmptyView()
        }
    }
}
