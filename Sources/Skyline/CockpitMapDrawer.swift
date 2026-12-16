import SkylineCore
import SwiftUI

/// Interactive bottom drawer layered over a full-screen map with collapsed, medium, and expanded detents.
struct CockpitMapDrawer<MapContent: View, MapOverlay: View, HeaderContent: View, BodyContent: View>: View {
    private enum DragAxis {
        case vertical
        case horizontal
    }

    private static var coordinateSpaceName: String { "CockpitMapDrawer" }
    private static var snapAnimation: Animation { .spring(response: 0.34, dampingFraction: 0.86) }

    @Binding var detent: MapDrawerDetent
    let mediumTopY: Double
    let collapsedVisibleHeight: Double
    var onRefresh: (@MainActor () async -> Void)? = nil
    @ViewBuilder let map: () -> MapContent
    @ViewBuilder let mapOverlay: () -> MapOverlay
    @ViewBuilder let header: () -> HeaderContent
    @ViewBuilder let bodyContent: () -> BodyContent

    @State private var dragTranslation: CGFloat = 0
    @State private var dragAxis: DragAxis?
    @GestureState private var isDragging = false

    init(
        detent: Binding<MapDrawerDetent>,
        mediumTopY: Double,
        collapsedVisibleHeight: Double,
        onRefresh: (@MainActor () async -> Void)? = nil,
        @ViewBuilder map: @escaping () -> MapContent,
        @ViewBuilder mapOverlay: @escaping () -> MapOverlay = { EmptyView() },
        @ViewBuilder header: @escaping () -> HeaderContent = { EmptyView() },
        @ViewBuilder body: @escaping () -> BodyContent
    ) {
        _detent = detent
        self.mediumTopY = mediumTopY
        self.collapsedVisibleHeight = collapsedVisibleHeight
        self.onRefresh = onRefresh
        self.map = map
        self.mapOverlay = mapOverlay
        self.header = header
        self.bodyContent = body
    }

    var body: some View {
        GeometryReader { safeProxy in
            let topInset = Double(safeProxy.safeAreaInsets.top)
            let bottomInset = Double(safeProxy.safeAreaInsets.bottom)

            GeometryReader { fullProxy in
                let totalHeight = Double(fullProxy.size.height)
                let layout = MapDrawerLayout(
                    containerHeight: totalHeight,
                    topInset: topInset,
                    bottomInset: bottomInset,
                    mediumTopY: mediumTopY,
                    collapsedVisibleHeight: collapsedVisibleHeight
                )
                let expandedTopY = layout.topY(for: .expanded)
                let currentTopY = layout.draggedTopY(from: detent, translation: Double(dragTranslation))
                let overlayOpacity = layout.mapOverlayOpacity(currentTopY: currentTopY)
                let scrollBottomPadding = max(0, layout.topY(for: detent) - expandedTopY) + bottomInset + 80

                ZStack(alignment: .top) {
                    map()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .safeAreaPadding(.top, topInset + layout.topBarClearance)
                        .safeAreaPadding(.bottom, layout.mapBottomInset(for: detent))
                        .animation(Self.snapAnimation, value: detent)

                    VStack {
                        Spacer(minLength: 0)
                        HStack {
                            Spacer(minLength: 0)
                            mapOverlay()
                        }
                        .padding(.trailing, 14)
                        .padding(.bottom, max(0, totalHeight - currentTopY) + 12)
                    }
                    .opacity(overlayOpacity)
                    .allowsHitTesting(overlayOpacity > 0.2)

                    drawerSurface(
                        layout: layout,
                        expandedTopY: expandedTopY,
                        totalHeight: totalHeight,
                        scrollBottomPadding: scrollBottomPadding
                    )
                    .offset(y: currentTopY)
                }
                .frame(width: fullProxy.size.width, height: fullProxy.size.height, alignment: .top)
                .coordinateSpace(.named(Self.coordinateSpaceName))
                .onChange(of: isDragging) { _, active in
                    if !active {
                        dragAxis = nil
                        if dragTranslation != 0 {
                            withAnimation(Self.snapAnimation) {
                                dragTranslation = 0
                            }
                        }
                    }
                }
            }
            .ignoresSafeArea()
        }
    }

    private func drawerSurface(
        layout: MapDrawerLayout,
        expandedTopY: Double,
        totalHeight: Double,
        scrollBottomPadding: Double
    ) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
        let drawerHeight = max(0, totalHeight - expandedTopY) + 80
        let drag = dragGesture(using: layout)

        return VStack(spacing: 0) {
            VStack(spacing: 0) {
                Button {
                    withAnimation(Self.snapAnimation) {
                        detent = layout.nextDetentOnGrabberTap(from: detent)
                    }
                } label: {
                    CockpitGrabber()
                        .frame(maxWidth: .infinity, minHeight: HeaderContent.self == EmptyView.self ? 44 : 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Map drawer handle")
                .accessibilityValue(detent.rawValue)
                .accessibilityHint("Drag up or down to resize the map drawer, or tap to toggle.")
                .accessibilityAction(named: "Collapse drawer") {
                    withAnimation(Self.snapAnimation) { detent = .collapsed }
                }
                .accessibilityAction(named: "Reset drawer") {
                    withAnimation(Self.snapAnimation) { detent = .medium }
                }
                .accessibilityAction(named: "Expand drawer") {
                    withAnimation(Self.snapAnimation) { detent = .expanded }
                }

                header()
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .highPriorityGesture(drag)

            scrollableBody(scrollBottomPadding: scrollBottomPadding)
                .highPriorityGesture(drag, isEnabled: detent == .collapsed)
        }
        .frame(maxWidth: .infinity)
        .frame(height: drawerHeight, alignment: .top)
        .background(CockpitTheme.sheet)
        .clipShape(shape)
        .overlay(shape.stroke(CockpitTheme.hairline, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.35), radius: 14, y: -4)
    }

    @ViewBuilder
    private func scrollableBody(scrollBottomPadding: Double) -> some View {
        let base = ScrollView {
            bodyContent()
        }
        .scrollDisabled(detent == .collapsed)
        .contentMargins(.bottom, scrollBottomPadding, for: .automatic)

        if let onRefresh {
            base.refreshable { await onRefresh() }
        } else {
            base
        }
    }

    private func dragGesture(using layout: MapDrawerLayout) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.coordinateSpaceName))
            .updating($isDragging) { _, state, _ in
                state = true
            }
            .onChanged { value in
                if dragAxis == nil {
                    dragAxis = abs(value.translation.height) >= abs(value.translation.width) ? .vertical : .horizontal
                }
                guard dragAxis == .vertical else { return }
                dragTranslation = value.translation.height
            }
            .onEnded { value in
                let wasVertical = dragAxis == .vertical
                dragAxis = nil
                guard wasVertical else {
                    dragTranslation = 0
                    return
                }
                let next = layout.targetDetent(
                    from: detent,
                    translation: Double(value.translation.height),
                    predictedEndTranslation: Double(value.predictedEndTranslation.height)
                )
                withAnimation(Self.snapAnimation) {
                    detent = next
                    dragTranslation = 0
                }
            }
    }
}
