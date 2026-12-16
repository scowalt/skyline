import MapKit
import SkylineCore
import SwiftUI
import UIKit

struct WayfindingSection: View {
    let plan: WayfindingPlan
    let authorization: AirportLocationManager.Authorization
    let floorLevel: Int?
    let focusedID: String?
    let onRequestLocation: () -> Void
    let onSelect: (WayfindingItem) -> Void
    let onShowMap: (WayfindingItem) -> Void

    var body: some View {
        let focused = plan.items.first(where: { $0.id == focusedID }) ?? plan.primary
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                CockpitSectionHeader(title: headerTitle)
                if let target = focused?.poi ?? plan.context.endpoint.coordinate.map({
                    AirportPOI(id: "airport", kind: .gate, title: plan.context.endpoint.code, coordinate: $0, source: .bundledOSM)
                }) {
                    Button {
                        openInAppleMaps(target)
                    } label: {
                        HStack(spacing: 3) {
                            Text("Open Maps")
                            Image(systemName: "arrow.up.right")
                        }
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(CockpitTheme.accent)
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(spacing: 0) {
                if authorization == .notDetermined {
                    Button(action: onRequestLocation) {
                        HStack(spacing: 8) {
                            Image(systemName: "location.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(CockpitTheme.accent)
                            Text("Enable location for live walking times")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(CockpitTheme.ink)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(CockpitTheme.dim)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    if !plan.items.isEmpty {
                        Rectangle().fill(CockpitTheme.subtleHairline).frame(height: 1)
                    }
                } else if authorization == .denied {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "location.slash")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(CockpitTheme.muted)
                            Text("Location off · enable in Settings for walk times")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(CockpitTheme.muted)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(CockpitTheme.dim)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                    }
                    .buttonStyle(.plain)
                    if !plan.items.isEmpty {
                        Rectangle().fill(CockpitTheme.subtleHairline).frame(height: 1)
                    }
                } else if let primary = focused, let walk = primary.walk {
                    heroBanner(primary, walk: walk)
                    if !plan.items.isEmpty {
                        Rectangle().fill(CockpitTheme.subtleHairline).frame(height: 1)
                    }
                }

                if plan.items.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "map")
                            .foregroundStyle(CockpitTheme.muted)
                        Text("Switch the map to \(plan.context.endpoint.code) to browse the indoor terminal map.")
                            .font(.footnote)
                            .foregroundStyle(CockpitTheme.muted)
                        Spacer()
                    }
                    .padding(12)
                } else {
                    ForEach(Array(plan.items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            Rectangle().fill(CockpitTheme.subtleHairline).frame(height: 1)
                        }
                        row(item, selected: item.id == focused?.id)
                    }
                }
            }
            .background(CockpitTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(CockpitTheme.hairline, lineWidth: 1))
        }
    }

    private var headerTitle: String {
        let code = plan.context.endpoint.code
        let terminal = plan.context.endpoint.terminalKey.map { "T\($0)" }
        let level = floorLevel.map { "L\($0)" }
        let parts = ["Wayfinding", code, terminal, level].compactMap { $0 }
        return parts.joined(separator: " · ")
    }

    private func heroBanner(_ item: WayfindingItem, walk: WalkEstimate) -> some View {
        let tint = item.poi.kind.tint
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Image(systemName: "figure.walk")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(tint)
                    Text(walk.isHere ? "At \(item.poi.title)" : "\(walk.timeLabel) walk to \(item.poi.title)")
                        .font(.system(size: 15, weight: .heavy))
                        .monospacedDigit()
                        .foregroundStyle(tint)
                }
                HStack(spacing: 4) {
                    Text("\(walk.distanceLabel) · \(walk.methodLabel)")
                        .font(.system(size: 11))
                        .foregroundStyle(CockpitTheme.muted)
                    CockpitHelpButton(label: "walk estimate", text: walk.helpText)
                }
            }
            Spacer(minLength: 4)
            Button {
                onShowMap(item)
            } label: {
                Text("Map")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(tint.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(tint.opacity(0.08))
    }

    private func row(_ item: WayfindingItem, selected: Bool) -> some View {
        let tint = item.poi.kind.tint
        return Button {
            onSelect(item)
        } label: {
            HStack(alignment: .center, spacing: 10) {
                Circle()
                    .fill(tint)
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.poi.title)
                            .font(.system(size: 13, weight: selected ? .bold : .semibold))
                            .foregroundStyle(CockpitTheme.ink)
                        ForEach(item.poi.badges, id: \.self) { badge in
                            Text(badge)
                                .font(.system(size: 9, weight: .heavy, design: .monospaced))
                                .foregroundStyle(badge == "AMEX" ? CockpitTheme.accent : CockpitTheme.amber)
                        }
                    }
                    if let subtitle = item.poi.subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(CockpitTheme.muted)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                if let walk = item.walk {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(walk.timeLabel)
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(selected ? tint : CockpitTheme.ink)
                        if !walk.isHere {
                            Text(walk.distanceLabel)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(CockpitTheme.dim)
                        }
                    }
                } else {
                    Image(systemName: "mappin.and.ellipse")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(selected ? tint : CockpitTheme.dim)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(selected ? tint.opacity(0.06) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func openInAppleMaps(_ poi: AirportPOI) {
        let location = CLLocation(latitude: poi.coordinate.latitude, longitude: poi.coordinate.longitude)
        let item = MKMapItem(location: location, address: nil)
        item.name = "\(plan.context.endpoint.code) · \(poi.title)"
        item.openInMaps(launchOptions: [
            MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking,
        ])
    }
}
