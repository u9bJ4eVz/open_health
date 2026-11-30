import SwiftUI
import UIKit

// Native semantic surfaces and scalable type, shared by new tabs and existing reports.

enum Obs {
    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { trait in
            let hex = trait.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xff) / 255,
                green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255,
                alpha: 1)
        })
    }

    static let background = adaptive(light: 0xf5f4f0, dark: 0x10182f)
    static let paper = adaptive(light: 0xffffff, dark: 0x16213b)
    static let inset = adaptive(light: 0xf2f2ef, dark: 0x202b46)
    static let ink = adaptive(light:0x202535,dark:0xf0eadc)
    static let ink2 = Color.secondary
    static let muted = Color.secondary
    static let link = adaptive(light: 0x92501e, dark: 0xf3b678)
    static let rule = adaptive(light: 0xdededa, dark: 0x2c3047)

    // Diagrams sit in the same ink family. Status uses the investing-post green/orange.
    static let chart = adaptive(light: 0x88622a, dark: 0xf3b678)
    static let movement = adaptive(light: 0xb95032, dark: 0xffb07b)
    static let good = adaptive(light: 0x267553, dark: 0x6ce0c4)
    static let bad = Color(uiColor: .systemOrange)
    static let alert = Color(uiColor: .systemRed)

    // Back-compat names. `teal` is the quiet chart color; `yellow` is a problem.
    static var teal: Color { chart }
    static var yellow: Color { bad }
    static var warn: Color { bad }
    static var black: Color { paper }
    static var base: Color { paper }
    static var baseLow: Color { paper }
    static var trace: Color { rule }

    static var canvas: some View { background.ignoresSafeArea() }

    // Sleep stages keep distinct hues (deep / light / REM / wake). Other charts
    // stay gray unless a value is actually good or a problem.
    static let deep = adaptive(light: 0x354b78, dark: 0x55689d)
    static let light = adaptive(light: 0x657ba8, dark: 0xc6d0ec)
    static let rem = adaptive(light: 0x7a75ad, dark: 0x9199ce)
    static let wake = adaptive(light: 0xeb9a83, dark: 0xeb9a83)
    static func stage(_ s: Int) -> Color {
        switch s { case 1: return deep; case 2: return light; case 3: return rem; default: return wake }
    }

    /// Color a delta only when it is large enough to be worth noticing.
    static func tone(delta: Double?, goodWhenPositive: Bool = true, threshold: Double = 8) -> Color {
        guard let d = delta else { return chart }
        let isGood = d >= 0 ? goodWhenPositive : !goodWhenPositive
        if abs(d) < threshold { return chart }
        return isGood ? good : bad
    }

    static func debt(_ state: String) -> Color {
        switch state {
        case "none": return good
        case "low": return chart
        case "moderate": return bad
        case "high": return alert
        default: return chart
        }
    }

    static func serif(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(style(size), design: .serif).weight(weight)
    }
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(style(size), design: .default).weight(weight)
    }
    static func prose(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(style(size)).weight(weight)
    }
    private static func style(_ size: CGFloat) -> Font.TextStyle {
        switch size {
        case 32...: return .largeTitle
        case 26..<32: return .title
        case 22..<26: return .title2
        case 19..<22: return .title3
        case 16..<19: return .body
        case 14..<16: return .subheadline
        case 12..<14: return .footnote
        default: return .caption
        }
    }
}

struct ObsTag: View {
    let text: String
    var icon: String? = nil
    init(_ text: String, icon: String? = nil) { self.text = text; self.icon = icon }
    var body: some View {
        HStack(spacing: 7) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Obs.muted)
            }
            Text(text.uppercased())
                .font(Obs.mono(11, .medium))
                .tracking(1.6)
                .foregroundStyle(Obs.muted)
        }
    }
}

/// Hairline between home sections — the thomas.md rule, with air on both sides.
struct ObsRule: View {
    var body: some View {
        Rectangle().fill(Obs.rule).frame(height: 1)
            .padding(.top, 6).padding(.bottom, 2)
    }
}

struct ObsCard: ViewModifier {
    var padding: CGFloat = 18
    var radius: CGFloat = 24
    func body(content: Content) -> some View {
        content
            .padding(.vertical,padding)
            .frame(maxWidth:.infinity,alignment:.leading)
            .overlay(alignment:.bottom) { Rectangle().fill(Obs.rule).frame(height:0.7) }

    }
}

extension View {
    func obsCard(padding: CGFloat = 18, radius: CGFloat = 24) -> some View {
        modifier(ObsCard(padding: padding, radius: radius))
    }
}

struct ObsStat: View {
    let label: String
    let value: String
    var accent: Color = Obs.ink
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(Obs.mono(13)).foregroundStyle(Obs.ink2)
            Spacer(minLength: 16)
            Text(value).font(Obs.mono(15, .medium)).foregroundStyle(accent)
                .monospacedDigit()
        }
    }
}
