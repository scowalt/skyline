import SkylineCore
import SwiftUI

struct CockpitMapDrawer<MapContent: View, MapOverlay: View, HeaderContent: View, BodyContent: View>: View {
    private static var coordinateSpaceName: String { "CockpitMapDrawer" }

    @Binding var detent: MapDrawerDetent
    let mediumTopY: Double
    let collapsedVisibleHeight: Double
    let mapOverlayClearance: Double
    let scrollResetID: AnyHashable?
    var onRefresh: (@MainActor () async -> Void)? = nil
    @ViewBuilder let map: (CGSize) -> MapContent
    @ViewBuilder let mapOverlay: () -> MapOverlay
    @ViewBuilder let header: () -> HeaderContent
    @ViewBuilder let bodyContent: () -> BodyContent

    init(
        detent: Binding<MapDrawerDetent>,
        mediumTopY: Double,
        collapsedVisibleHeight: Double,
        mapOverlayClearance: Double = 0,
        scrollResetID: AnyHashable? = nil,
        onRefresh: (@MainActor () async -> Void)? = nil,
        @ViewBuilder map: @escaping (CGSize) -> MapContent,
        @ViewBuilder mapOverlay: @escaping () -> MapOverlay = { EmptyView() },
        @ViewBuilder header: @escaping () -> HeaderContent = { EmptyView() },
        @ViewBuilder body: @escaping () -> BodyContent
    ) {
        _detent = detent
        self.mediumTopY = mediumTopY
        self.collapsedVisibleHeight = collapsedVisibleHeight
        self.mapOverlayClearance = mapOverlayClearance
        self.scrollResetID = scrollResetID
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
                    collapsedVisibleHeight: collapsedVisibleHeight,
                    mapOverlayClearance: mapOverlayClearance
                )
                let extraDepth = layout.mapLift(for: .medium)

                ZStack(alignment: .top) {
                    map(layout.mapViewport(for: detent, width: fullProxy.size.width))
                        .safeAreaPadding(.top, layout.topY(for: .expanded))
                        .safeAreaPadding(.bottom, layout.collapsedBottomInset + extraDepth)
                        .frame(width: fullProxy.size.width, height: totalHeight + extraDepth)
                        .offset(y: -layout.mapLift(for: detent))
                        .animation(nil, value: detent)

                    DrawerSheetOverlay(
                        detent: $detent,
                        layout: layout,
                        coordinateSpaceName: Self.coordinateSpaceName,
                        scrollResetID: scrollResetID,
                        onRefresh: onRefresh,
                        mapOverlay: mapOverlay,
                        header: header,
                        bodyContent: bodyContent
                    )
                }
                .frame(width: fullProxy.size.width, height: fullProxy.size.height, alignment: .top)
                .coordinateSpace(.named(Self.coordinateSpaceName))
            }
            .ignoresSafeArea()
        }
    }
}

/// Owns live drag translation separately from the map layer so dragging never re-evaluates MapKit.
private struct DrawerSheetOverlay<MapOverlay: View, HeaderContent: View, BodyContent: View>: View {
    private enum DragAxis {
        case vertical
        case horizontal
    }

    private static var snapAnimation: Animation { .spring(response: 0.32, dampingFraction: 0.92) }

    @Binding var detent: MapDrawerDetent
    let layout: MapDrawerLayout
    let coordinateSpaceName: String
    let scrollResetID: AnyHashable?
    let onRefresh: (@MainActor () async -> Void)?
    @ViewBuilder let mapOverlay: () -> MapOverlay
    @ViewBuilder let header: () -> HeaderContent
    @ViewBuilder let bodyContent: () -> BodyContent

    @State private var scrollPosition = ScrollPosition(edge: .top)
    @State private var dragTranslation: CGFloat = 0
    @State private var dragAxis: DragAxis?
    @GestureState private var isDragging = false

    var body: some View {
        let expandedTopY = layout.topY(for: .expanded)
        let currentTopY = layout.draggedTopY(from: detent, translation: Double(dragTranslation))
        let overlayOpacity = layout.mapOverlayOpacity(currentTopY: currentTopY)
        let shape = UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
        let drawerHeight = max(0, layout.containerHeight - expandedTopY)
        let drag = dragGesture

        VStack(spacing: 0) {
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

            scrollableBody
                .highPriorityGesture(drag, isEnabled: detent == .collapsed)
        }
        .frame(maxWidth: .infinity)
        .frame(height: drawerHeight, alignment: .top)
        .clipShape(shape)
        .background(
            shape
                .fill(CockpitTheme.sheet)
                .overlay(shape.stroke(CockpitTheme.hairline, lineWidth: 1))
                .padding(.bottom, -80)
                .shadow(color: Color.black.opacity(0.35), radius: 14, y: -4)
        )
        .overlay(alignment: .topTrailing) {
            mapOverlay()
                .padding(.trailing, 14)
                .alignmentGuide(.top) { $0[.bottom] + 12 }
                .opacity(overlayOpacity)
                .allowsHitTesting(overlayOpacity > 0.2)
        }
        .offset(y: currentTopY)
        .onChange(of: isDragging) { _, active in
            guard !active else { return }
            Task { @MainActor in
                guard !isDragging else { return }
                dragAxis = nil
                if dragTranslation != 0 {
                    withAnimation(Self.snapAnimation) {
                        dragTranslation = 0
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var scrollableBody: some View {
        let base = ScrollView {
            bodyContent()
        }
        .scrollDisabled(detent == .collapsed)
        .contentMargins(.bottom, layout.scrollBottomPadding(for: detent), for: .automatic)
        .scrollPosition($scrollPosition)
        .onChange(of: detent) {
            if detent == .collapsed { scrollPosition.scrollTo(edge: .top) }
        }
        .onChange(of: scrollResetID) { scrollPosition.scrollTo(edge: .top) }

        if let onRefresh {
            base.refreshable { await onRefresh() }
        } else {
            base
        }
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(coordinateSpaceName))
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
