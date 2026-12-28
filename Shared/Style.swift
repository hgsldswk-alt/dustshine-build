import SwiftUI
import UIKit

func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }

func LF(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: L(key), locale: Locale.current, arguments: arguments)
}

enum Access {
    private static let defaults = UserDefaults(suiteName: "group.com.hgsldswk.dustshine")
    static var isPro: Bool {
        get { defaults?.bool(forKey: "unlocked") ?? false }
        set { defaults?.set(newValue, forKey: "unlocked") }
    }
}

extension Color {
    static let mintInk = Color(red: 0.196, green: 0.431, blue: 0.463)
}

enum Palette {
    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
    static let paper = pair(0xF8EADA, 0x201B19)
    static let card = pair(0xFFFAF5, 0x372D28)
    static let ink = pair(0x603F30, 0xFFF4E7)
    static let muted = pair(0x795E50, 0xE1CBBB)
    static let coral = pair(0xC84F39, 0xFFA58F)
    static let amber = pair(0x924A15, 0xFFBD75)
    static let warn = pair(0xA33F2C, 0xFFAB99)
    static let pool = pair(0xDAE9E9, 0x1B373E)
    static let foam = pair(0xF5FAFA, 0x25464A)
    static let rim = pair(0xFFFFFF, 0x866E5D)
    static let shadow = pair(0x713C1A, 0x000000)
    static let colors = [pair(0x326E76, 0x91D7DB), pair(0x28698D, 0x85CCED),
                         pair(0xAC5324, 0xFFA779), pair(0x795298, 0xD6AAFF),
                         pair(0xA33D62, 0xFFA3BD), pair(0x536F32, 0xC2E297)]
    static let fills: [Color] = [.mintInk, pair(0x28698D,0x28698D), pair(0xAC5324,0xAC5324),
                                 pair(0x795298,0x795298), pair(0xA33D62,0xA33D62), pair(0x536F32,0x536F32)]
    static var names: [String] { [L("青瓷"), L("湖蓝"), L("陶橙"), L("紫藤"), L("蔷薇"), L("青苔")] }
    static func color(_ index: Int) -> Color { colors[colors.indices.contains(index) ? index : 0] }
}

extension View {
    func houseBackground() -> some View {
        background { HouseLinen().ignoresSafeArea() }
    }

    func paperCard(radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background {
            shape.fill(Palette.card)
                .overlay { shape.strokeBorder(Palette.rim.opacity(0.62), lineWidth: 1) }
                .shadow(color: Palette.shadow.opacity(0.16), radius: 2, y: 2)
                .shadow(color: Palette.shadow.opacity(0.15), radius: 8, y: 6)
        }
    }

    func shineCard(_ inset: CGFloat = 16) -> some View {
        padding(inset).paperCard(radius: 22)
    }
}

private struct HouseLinen: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Palette.paper.overlay {
            ArtImage("Linen").scaledToFill().opacity(scheme == .dark ? 0.055 : 0.79)
        }
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
}
