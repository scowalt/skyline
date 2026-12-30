import SkylineCore
import SwiftUI

private nonisolated let mapOverlayGap: CGFloat = 12
private nonisolated let grabberHeight: CGFloat = 44

private nonisolated struct CollapsedContentBottom: PreferenceKey {
    static let coordinateSpaceName = "CockpitMapDrawerContent"
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

extension View {
    func collapsedDrawerBottom() -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: CollapsedContentBottom.self,
                    value: proxy.frame(in: .named(CollapsedContentBottom.coordinateSpaceName)).maxY
                )
            }
        }
    }
}

struct CockpitMapDrawer<MapContent: View, MapOverlay: View, BodyContent: View>: View {
    private static var coordinateSpaceName: String { "CockpitMapDrawer" }

    @Binding var detent: MapDrawerDetent
    let mediumTopY: Double
    let scrollResetID: AnyHashable?
    var onRefresh: (@MainActor () async -> Void)? = nil
    @ViewBuilder let map: (CGSize) -> MapContent
    @ViewBuilder let mapOverlay: () -> MapOverlay
    @ViewBuilder let bodyContent: () -> BodyContent

    @State private var collapsedContentHeight: CGFloat = 0

    init(
        detent: Binding<MapDrawerDetent>,
        mediumTopY: Double,
        scrollResetID: AnyHashable? = nil,
        onRefresh: (@MainActor () async -> Void)? = nil,
        @ViewBuilder map: @escaping (CGSize) -> MapContent,
        @ViewBuilder mapOverlay: @escaping () -> MapOverlay,
        @ViewBuilder body: @escaping () -> BodyContent
    ) {
        _detent = detent
        self.mediumTopY = mediumTopY
        self.scrollResetID = scrollResetID
        self.onRefresh = onRefresh
        self.map = map
        self.mapOverlay = mapOverlay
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
                    collapsedVisibleHeight: Double(grabberHeight + collapsedContentHeight),
                    mapOverlayClearance: 44 + mapOverlayGap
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
                        bodyContent: bodyContent
                    )
                    .onPreferenceChange(CollapsedContentBottom.self) { collapsedContentHeight = $0 }
                }
                .frame(width: fullProxy.size.width, height: fullProxy.size.height, alignment: .top)
                .coordinateSpace(.named(Self.coordinateSpaceName))
            }
            .ignoresSafeArea()
        }
    }
}

/// Owns live drag translation separately from the map layer so dragging never re-evaluates MapKit.
private struct DrawerSheetOverlay<MapOverlay: View, BodyContent: View>: View {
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
    @ViewBuilder let bodyContent: () -> BodyContent

    @State private var scrollPosition = ScrollPosition(edge: .top)
    @State private var dragTranslation: CGFloat = 0
    @State private var dragAxis: DragAxis?
    @GestureState private var isDragging = false

    private var dragFromBody: Bool {
        let measuredTop = layout.containerHeight - layout.bottomInset - layout.collapsedVisibleHeight
        return detent == .collapsed && layout.topY(for: .collapsed) <= measuredTop
    }

    var body: some View {
        let expandedTopY = layout.topY(for: .expanded)
        let currentTopY = layout.draggedTopY(from: detent, translation: Double(dragTranslation))
        let overlayOpacity = layout.mapOverlayOpacity(currentTopY: currentTopY)
        let shape = UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28)
        let drawerHeight = max(0, layout.containerHeight - expandedTopY)
        let contentHeight = layout.collapsedVisibleHeight - grabberHeight
        let revealed = max(0, layout.topY(for: .collapsed) - currentTopY)
        let drag = dragGesture

        VStack(spacing: 0) {
            Button {
                withAnimation(Self.snapAnimation) {
                    detent = layout.nextDetentOnGrabberTap(from: detent)
                }
            } label: {
                CockpitGrabber()
                    .frame(maxWidth: .infinity, minHeight: grabberHeight)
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
            .highPriorityGesture(drag)

            scrollableBody
                .mask(alignment: .top) {
                    Rectangle().frame(height: contentHeight + 2 * revealed)
                }
                .highPriorityGesture(drag, isEnabled: dragFromBody)
        }
        .frame(maxWidth: .infinity)
        .frame(height: drawerHeight, alignment: .top)
        .clipShape(shape)
        .background(
            shape
                .fill(CockpitTheme.sheet)
                .padding(.bottom, -80)
                .shadow(color: CockpitTheme.ink.opacity(0.10), radius: 12, y: -2)
        )
        .overlay(alignment: .topTrailing) {
            mapOverlay()
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .padding(.trailing, 14)
                .alignmentGuide(.top) { $0[.bottom] + mapOverlayGap }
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
                .coordinateSpace(.named(CollapsedContentBottom.coordinateSpaceName))
        }
        .scrollDisabled(dragFromBody)
        .contentMargins(.bottom, layout.scrollBottomPadding(for: detent), for: .automatic)
        .scrollPosition($scrollPosition)
        .onChange(of: detent == .collapsed ? dragFromBody : nil) {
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
