import SkylineCore
import SkylineKit
import SwiftUI

typealias CockpitTheme = FlightColors

struct CockpitIconButton: View {
    let systemImage: String
    let label: String
    var tint: Color = CockpitTheme.ink
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(disabled ? CockpitTheme.dim : tint)
                .mapButtonBackground()
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(label)
    }
}

extension View {
    func mapButtonBackground() -> some View {
        frame(width: 44, height: 44)
            .background(CockpitTheme.sheet.opacity(0.96), in: Circle())
            .shadow(color: .black.opacity(0.1), radius: 4, y: 2)
            .contentShape(Circle())
    }

    func mapToolbar() -> some View {
        dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 8)
            .background {
                LinearGradient(colors: [CockpitTheme.canvas, CockpitTheme.canvas.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .padding(.bottom, -32)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
            }
    }
}

struct MapSizeButton: View {
    @Binding var detent: MapDrawerDetent

    var body: some View {
        let enlarged = detent == .collapsed
        CockpitIconButton(
            systemImage: enlarged ? "arrow.down.right.and.arrow.up.left" : "arrow.up.right.and.arrow.down.left",
            label: enlarged ? "Restore flight sheet" : "Expand map"
        ) {
            withAnimation(.snappy) { detent = enlarged ? .medium : .collapsed }
        }
    }
}

struct CockpitSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(CockpitTheme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

struct CockpitHelpButton: View {
    let label: String
    let text: String
    @State private var isShowing = false

    var body: some View {
        Button { isShowing = true } label: {
            Image(systemName: "questionmark.circle")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CockpitTheme.dim)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About \(label)")
        .popover(isPresented: $isShowing) {
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 260)
                .padding(14)
                .presentationCompactAdaptation(.popover)
        }
    }
}

struct CockpitGrabber: View {
    var body: some View {
        Capsule()
            .fill(CockpitTheme.muted.opacity(0.32))
            .frame(width: 40, height: 4)
            .padding(.top, 10)
            .padding(.bottom, 12)
    }
}
