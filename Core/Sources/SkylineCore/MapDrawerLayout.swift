import Foundation

/// Resting heights for a draggable drawer layered over a full-screen map.
public enum MapDrawerDetent: String, CaseIterable, Sendable, Equatable {
    case collapsed
    case medium
    case expanded
}

/// Pure screen-space geometry and snap rules for a map drawer.
/// All vertical coordinates are measured in points from the top of the container.
public struct MapDrawerLayout: Sendable, Equatable {
    public let containerHeight: Double
    public let topInset: Double
    public let bottomInset: Double
    public let mediumTopY: Double
    public let collapsedVisibleHeight: Double
    public let topBarClearance: Double
    public let mapOverlayClearance: Double

    public init(
        containerHeight: Double,
        topInset: Double,
        bottomInset: Double,
        mediumTopY: Double,
        collapsedVisibleHeight: Double,
        topBarClearance: Double = 56,
        mapOverlayClearance: Double = 0
    ) {
        self.containerHeight = max(containerHeight, 0)
        self.topInset = max(topInset, 0)
        self.bottomInset = max(bottomInset, 0)
        self.mediumTopY = mediumTopY
        self.collapsedVisibleHeight = collapsedVisibleHeight
        self.topBarClearance = topBarClearance
        self.mapOverlayClearance = max(0, mapOverlayClearance)
    }

    public func topY(for detent: MapDrawerDetent) -> Double {
        let expanded = topInset + topBarClearance
        let minCollapsedHeight = max(collapsedVisibleHeight + bottomInset, bottomInset + 72)
        let collapsed = max(expanded + 80, containerHeight - minCollapsedHeight)
        switch detent {
        case .expanded:
            return expanded
        case .collapsed:
            return collapsed
        case .medium:
            let lower = expanded + 40
            let upper = max(lower, collapsed - 40)
            return min(max(mediumTopY, lower), upper)
        }
    }

    public func draggedTopY(from detent: MapDrawerDetent, translation: Double) -> Double {
        let expanded = topY(for: .expanded)
        let collapsed = topY(for: .collapsed)
        let raw = topY(for: detent) + translation
        if raw < expanded {
            return expanded - (expanded - raw) * 0.22
        }
        if raw > collapsed {
            return collapsed + (raw - collapsed) * 0.22
        }
        return raw
    }

    public func targetDetent(
        from detent: MapDrawerDetent,
        translation: Double,
        predictedEndTranslation: Double
    ) -> MapDrawerDetent {
        if abs(translation) < 8, abs(predictedEndTranslation) < 40 {
            return detent
        }

        let expandedY = topY(for: .expanded)
        let mediumY = topY(for: .medium)
        let collapsedY = topY(for: .collapsed)
        let startY = topY(for: detent)
        let currentY = startY + translation
        let projectedY = startY + predictedEndTranslation
        let velocityDelta = predictedEndTranslation - translation
        let upperThreshold = min(90.0, (mediumY - expandedY) * 0.35)
        let lowerThreshold = min(90.0, (collapsedY - mediumY) * 0.35)

        if predictedEndTranslation > 0 {
            switch detent {
            case .expanded:
                if currentY >= mediumY + lowerThreshold || (translation >= 0 && velocityDelta > 350) {
                    return .collapsed
                }
                if projectedY >= expandedY + upperThreshold || (translation >= 0 && velocityDelta > 120) {
                    return .medium
                }
                return .expanded
            case .medium:
                return projectedY >= mediumY + lowerThreshold ? .collapsed : .medium
            case .collapsed:
                return .collapsed
            }
        }

        if predictedEndTranslation < 0 {
            switch detent {
            case .collapsed:
                if currentY <= mediumY - upperThreshold || (translation <= 0 && velocityDelta < -350) {
                    return .expanded
                }
                if projectedY <= collapsedY - lowerThreshold || (translation <= 0 && velocityDelta < -120) {
                    return .medium
                }
                return .collapsed
            case .medium:
                return projectedY <= mediumY - upperThreshold ? .expanded : .medium
            case .expanded:
                return .expanded
            }
        }

        return detent
    }

    /// Constant bottom safe-area padding for the map, anchored to the collapsed drawer height
    /// so moving the drawer never mutates MapKit's safe area or triggers camera jumps.
    public var collapsedBottomInset: Double {
        let raw = max(0, containerHeight - topY(for: .collapsed))
        let maxInset = max(0, containerHeight - topInset - topBarClearance - 80)
        return min(raw, maxInset)
    }

    private func mapBottomY(for detent: MapDrawerDetent) -> Double {
        let drawer = topY(for: detent == .expanded ? .medium : detent)
        return max(topY(for: .expanded) + 40, drawer - mapOverlayClearance)
    }

    /// Move the fixed map's center to the midpoint between the toolbar and the drawer controls.
    public func mapLift(for detent: MapDrawerDetent) -> Double {
        (topY(for: .collapsed) - mapBottomY(for: detent)) / 2
    }

    public func mapViewport(for detent: MapDrawerDetent, width: Double) -> CGSize {
        CGSize(width: width, height: mapBottomY(for: detent) - topY(for: .expanded))
    }

    public func scrollBottomPadding(for detent: MapDrawerDetent) -> Double {
        topY(for: detent) - topY(for: .expanded) + bottomInset
    }

    public func mapOverlayOpacity(currentTopY: Double) -> Double {
        let expanded = topY(for: .expanded)
        let fadeStart = expanded + 72
        let fadeEnd = expanded + 24
        if currentTopY >= fadeStart { return 1 }
        if currentTopY <= fadeEnd { return 0 }
        return (currentTopY - fadeEnd) / (fadeStart - fadeEnd)
    }

    public func nextDetentOnGrabberTap(from detent: MapDrawerDetent) -> MapDrawerDetent {
        switch detent {
        case .collapsed: .medium
        case .medium: .collapsed
        case .expanded: .medium
        }
    }
}
