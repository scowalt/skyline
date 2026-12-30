import SwiftUI

struct AirportMarker: View {
    let code: String
    var highlighted = true

    var body: some View {
        Circle()
            .fill(CockpitTheme.sheet)
            .stroke(highlighted ? CockpitTheme.accent : CockpitTheme.muted, lineWidth: highlighted ? 3 : 2)
            .frame(width: highlighted ? 10 : 7, height: highlighted ? 10 : 7)
            .overlay(alignment: .bottom) {
                if highlighted {
                    Text(code)
                        .font(.caption.bold())
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(CockpitTheme.sheet)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(CockpitTheme.ink, in: RoundedRectangle(cornerRadius: 7))
                        .fixedSize()
                        .padding(.bottom, 14)
                        .accessibilityHidden(true)
                }
            }
            .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
            .accessibilityLabel(code)
    }
}

struct PlaneMarker: View {
    let heading: Double
    var highlighted = true
    var tint = CockpitTheme.accent

    var body: some View {
        Image(systemName: "airplane")
            .font(.system(size: highlighted ? 26 : 18, weight: .bold))
            .foregroundStyle(highlighted ? tint : CockpitTheme.muted)
            .background {
                Image(systemName: "airplane")
                    .font(.system(size: highlighted ? 29 : 21, weight: .black))
                    .foregroundStyle(CockpitTheme.sheet)
                    .accessibilityHidden(true)
            }
            .rotationEffect(.degrees(heading - 90))
    }
}
