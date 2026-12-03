import SwiftUI

enum CockpitTheme {
    static let canvas = Color(red: 10 / 255, green: 13 / 255, blue: 18 / 255)
    static let sheet = Color(red: 16 / 255, green: 21 / 255, blue: 31 / 255)
    static let surface = Color(red: 20 / 255, green: 26 / 255, blue: 38 / 255)
    static let elevated = Color(red: 23 / 255, green: 30 / 255, blue: 44 / 255)
    static let hairline = Color.white.opacity(0.09)
    static let subtleHairline = Color.white.opacity(0.06)
    static let ink = Color(red: 242 / 255, green: 245 / 255, blue: 250 / 255)
    static let muted = Color(red: 140 / 255, green: 152 / 255, blue: 173 / 255)
    static let dim = Color(red: 126 / 255, green: 138 / 255, blue: 160 / 255)
    static let accent = Color(red: 56 / 255, green: 189 / 255, blue: 248 / 255)
    static let green = Color(red: 52 / 255, green: 211 / 255, blue: 153 / 255)
    static let amber = Color(red: 251 / 255, green: 191 / 255, blue: 36 / 255)
    static let red = Color(red: 248 / 255, green: 113 / 255, blue: 113 / 255)
}

struct CockpitIconButton: View {
    let systemImage: String
    let label: String
    var tint: Color = CockpitTheme.ink
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(disabled ? CockpitTheme.dim : tint)
                .frame(width: 36, height: 36)
                .background(CockpitTheme.canvas.opacity(0.78), in: Circle())
                .overlay(Circle().stroke(CockpitTheme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(label)
    }
}

struct CockpitSectionHeader: View {
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .bold))
            .tracking(0.8)
            .foregroundStyle(CockpitTheme.dim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 2)
    }
}

struct CockpitMetricCell: View {
    let label: String
    let value: String
    var monospaced = true
    var help: String?
    @State private var isShowingHelp = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                Text(label.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(CockpitTheme.dim)
                if let help {
                    Button { isShowingHelp = true } label: {
                        Image(systemName: "questionmark.circle")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(CockpitTheme.dim)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("About \(label)")
                    .popover(isPresented: $isShowingHelp) {
                        Text(help)
                            .font(.footnote)
                            .padding(12)
                            .frame(width: 260)
                            .presentationCompactAdaptation(.popover)
                    }
                }
            }
            Text(value)
                .font(.system(size: 13, weight: .bold, design: monospaced ? .monospaced : .default))
                .monospacedDigit()
                .foregroundStyle(CockpitTheme.ink)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CockpitGrabber: View {
    var body: some View {
        Capsule()
            .fill(Color.white.opacity(0.18))
            .frame(width: 36, height: 4)
            .padding(.top, 10)
            .padding(.bottom, 12)
    }
}
