import SkylineCore
import Testing

private let detailLayout = MapDrawerLayout(
    containerHeight: 874,
    topInset: 62,
    bottomInset: 34,
    mediumTopY: 245,
    collapsedVisibleHeight: 108
)

@Test func detentPositionsStayOrderedAndMatchDefaultHeight() {
    let expanded = detailLayout.topY(for: .expanded)
    let medium = detailLayout.topY(for: .medium)
    let collapsed = detailLayout.topY(for: .collapsed)

    #expect(expanded == 118)
    #expect(medium == 245)
    #expect(collapsed == 732)
    #expect(expanded < medium)
    #expect(medium < collapsed)
}

@Test func compactScreensClampMediumBetweenExpandedAndCollapsed() {
    let compact = MapDrawerLayout(
        containerHeight: 360,
        topInset: 47,
        bottomInset: 20,
        mediumTopY: 320,
        collapsedVisibleHeight: 108
    )
    let expanded = compact.topY(for: .expanded)
    let medium = compact.topY(for: .medium)
    let collapsed = compact.topY(for: .collapsed)

    #expect(expanded < medium)
    #expect(medium < collapsed)
    #expect(collapsed <= 360 - 20 - 72)
}

@Test func oversizedSummaryKeepsTheMapAndControlsAboveTheDrawer() {
    let layout = MapDrawerLayout(
        containerHeight: 874, topInset: 62, bottomInset: 34,
        mediumTopY: 364, collapsedVisibleHeight: 664, mapOverlayClearance: 56
    )
    #expect(layout.topY(for: .medium) == 364)
    #expect(layout.topY(for: .collapsed) == 404)
    #expect(layout.mapViewport(for: .medium, width: 402).height == 190)
    #expect(layout.mapViewport(for: .collapsed, width: 402).height == 230)
}

@Test func draggedTopYFollowsFingerWithinBoundsAndRubberBandsPastEdges() {
    let medium = detailLayout.topY(for: .medium)
    let expanded = detailLayout.topY(for: .expanded)
    let collapsed = detailLayout.topY(for: .collapsed)

    #expect(detailLayout.draggedTopY(from: .medium, translation: 120) == medium + 120)
    #expect(detailLayout.draggedTopY(from: .expanded, translation: -100) == expanded - 22)
    #expect(detailLayout.draggedTopY(from: .collapsed, translation: 100) == collapsed + 22)
}

@Test func tinyJiggleKeepsCurrentDetent() {
    for detent in MapDrawerDetent.allCases {
        #expect(detailLayout.targetDetent(from: detent, translation: 5, predictedEndTranslation: 18) == detent)
        #expect(detailLayout.targetDetent(from: detent, translation: -4, predictedEndTranslation: -15) == detent)
    }
}

@Test func pullingDownFromMediumCollapsesDrawerToRevealMap() {
    #expect(detailLayout.targetDetent(from: .medium, translation: 30, predictedEndTranslation: 40) == .medium)
    #expect(detailLayout.targetDetent(from: .medium, translation: 95, predictedEndTranslation: 100) == .collapsed)
    #expect(detailLayout.targetDetent(from: .medium, translation: 300, predictedEndTranslation: 320) == .collapsed)
    #expect(detailLayout.targetDetent(from: .medium, translation: 50, predictedEndTranslation: 220) == .collapsed)
}

@Test func pullingUpFromMediumExpandsDrawer() {
    #expect(detailLayout.targetDetent(from: .medium, translation: -100, predictedEndTranslation: -120) == .expanded)
    #expect(detailLayout.targetDetent(from: .medium, translation: -30, predictedEndTranslation: -180) == .expanded)
}

@Test func draggingFromCollapsedSnapsToMediumOrExpanded() {
    #expect(detailLayout.targetDetent(from: .collapsed, translation: -220, predictedEndTranslation: -240) == .medium)
    #expect(detailLayout.targetDetent(from: .collapsed, translation: -40, predictedEndTranslation: -200) == .medium)
    #expect(detailLayout.targetDetent(from: .collapsed, translation: -560, predictedEndTranslation: -600) == .expanded)
}

@Test func cancelFlickFromMediumReturnsToMediumInsteadOfOvershooting() {
    #expect(detailLayout.targetDetent(from: .medium, translation: 200, predictedEndTranslation: -20) == .medium)
    #expect(detailLayout.targetDetent(from: .medium, translation: -100, predictedEndTranslation: 30) == .medium)
}

@Test func gentleDragFromExpandedStopsAtMediumInsteadOfSkipping() {
    #expect(detailLayout.targetDetent(from: .expanded, translation: 80, predictedEndTranslation: 260) == .medium)
    #expect(detailLayout.targetDetent(from: .expanded, translation: 520, predictedEndTranslation: 560) == .collapsed)
}

@Test func collapsedBottomInsetAndMapViewportMatchScreenGeometry() {
    #expect(detailLayout.collapsedBottomInset == 142)
    #expect(detailLayout.mapViewport(for: .collapsed, width: 402).height == 614)
    let medium = detailLayout.mapViewport(for: .medium, width: 402)
    #expect(medium.width == 402)
    #expect(medium.height == 127)
    #expect(detailLayout.mapViewport(for: .expanded, width: 402) == medium)
}

@Test func tallScreensFitTheRouteIntoTheActualSpaceAboveTheDrawer() {
    let layout = MapDrawerLayout(
        containerHeight: 1194, topInset: 24, bottomInset: 20,
        mediumTopY: 245, collapsedVisibleHeight: 108
    )
    #expect(layout.mapViewport(for: .medium, width: 834).height == 165)
}

@Test func mapCenterAndScaleAccountForTheModeSwitchOnlyWhenPresent() {
    let layout = MapDrawerLayout(
        containerHeight: 874, topInset: 62, bottomInset: 34,
        mediumTopY: 289, collapsedVisibleHeight: 108, mapOverlayClearance: 44
    )
    let center = (118.0 + 732) / 2
    #expect(center - layout.mapLift(for: .medium) == (118.0 + 245) / 2)
    #expect(center - layout.mapLift(for: .collapsed) == (118.0 + 688) / 2)
    #expect(layout.mapViewport(for: .medium, width: 402) == detailLayout.mapViewport(for: .medium, width: 402))
    #expect(layout.mapViewport(for: .collapsed, width: 402).height == 570)
    #expect(layout.mapLift(for: .expanded) == layout.mapLift(for: .medium))
    #expect(detailLayout.mapLift(for: .collapsed) == 0)
    #expect(center - detailLayout.mapLift(for: .medium) == (118.0 + 245) / 2)
}

@Test func expandedDrawerDoesNotKeepMediumScrollClearance() {
    #expect(detailLayout.scrollBottomPadding(for: .medium) == 161)
    #expect(detailLayout.scrollBottomPadding(for: .expanded) == 34)
}

@Test func mapOverlayFadesOutBeforeReachingTopBar() {
    let expanded = detailLayout.topY(for: .expanded)
    #expect(detailLayout.mapOverlayOpacity(currentTopY: expanded + 100) == 1)
    #expect(detailLayout.mapOverlayOpacity(currentTopY: expanded + 48) == 0.5)
    #expect(detailLayout.mapOverlayOpacity(currentTopY: expanded + 10) == 0)
}

@Test func grabberTapCyclesBetweenCollapsedAndMedium() {
    #expect(detailLayout.nextDetentOnGrabberTap(from: .medium) == .collapsed)
    #expect(detailLayout.nextDetentOnGrabberTap(from: .collapsed) == .medium)
    #expect(detailLayout.nextDetentOnGrabberTap(from: .expanded) == .medium)
}
