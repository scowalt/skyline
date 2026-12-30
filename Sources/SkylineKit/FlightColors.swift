import SwiftUI
import UIKit

package enum FlightColors {
    package static let canvas = color(0xF0F5F9, dark: 0x0A0D12)
    package static let sheet = color(0xFFFFFF, dark: 0x10151F)
    package static let surface = color(0xF5F8FB, dark: 0x141A26)
    package static let elevated = color(0xFFFFFF, dark: 0x171E2C)
    package static let hairline = color(0xD4DFE8, dark: 0x303847)
    package static let subtleHairline = hairline.opacity(0.7)
    package static let ink = color(0x0B1F36, dark: 0xF2F5FA)
    package static let muted = color(0x53667B, dark: 0x9CA8BC)
    package static let dim = color(0x5C7085, dark: 0x8C98AD)
    package static let accent = color(0x154DDE, dark: 0x38BDF8)
    package static let green = color(0x087453, dark: 0x34D399)
    package static let amber = color(0x985000, dark: 0xFBBF24)
    package static let red = color(0xB4371A, dark: 0xF87171)

    private static func color(_ light: Int, dark: Int) -> Color {
        Color(uiColor: UIColor { @Sendable traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((rgb >> 16) & 255) / 255,
                green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255,
                alpha: 1
            )
        })
    }
}
