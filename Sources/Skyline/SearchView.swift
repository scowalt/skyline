import SkylineCore
import SwiftUI

struct SearchView: View {
    let model: AppModel
    /// Set when rebooking: the search picks the flight this one moves to.
    var moving: TrackedFlight? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var ident = ""
    @State private var day = Date.now
    @State private var matches: [FlightStatus] = []
    @State private var isSearching = false
    @State private var issue: String?
    @State private var selection: FlightStatus?
    @State private var seat = ""
    @State private var confirmationCode = ""
    @State private var offlineIdent: FlightIdent?
    @State private var isMoving = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    let searchLayout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                        : AnyLayout(HStackLayout(spacing: 8))
                    searchLayout {
                        TextField("UA 431", text: $ident)
                            .font(.system(.subheadline, design: .monospaced, weight: .bold))
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit { Task { await search() } }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .background(CockpitTheme.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(CockpitTheme.hairline, lineWidth: 1))

                        DatePicker("", selection: $day, displayedComponents: .date)
                            .labelsHidden()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .background(CockpitTheme.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(CockpitTheme.hairline, lineWidth: 1))
                    }

                    Button {
                        Task { await search() }
                    } label: {
                        HStack {
                            Spacer()
                            if isSearching {
                                ProgressView().tint(CockpitTheme.canvas)
                            } else {
                                Text("Search Airline")
                                    .font(.system(size: 14, weight: .bold))
                            }
                            Spacer()
                        }
                        .foregroundStyle(CockpitTheme.canvas)
                        .padding(.vertical, 12)
                        .background(FlightIdent(ident) == nil || isSearching ? CockpitTheme.dim : CockpitTheme.accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(FlightIdent(ident) == nil || isSearching)

                    if let issue {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(CockpitTheme.amber)
                            Text(issue)
                                .font(.footnote)
                                .foregroundStyle(CockpitTheme.ink)
                            Spacer()
                        }
                        .padding(10)
                        .background(CockpitTheme.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    if !matches.isEmpty {
                        CockpitSectionHeader(title: "Matches")
                            .padding(.top, 4)
                        ForEach(matches, id: \.faFlightID) { status in
                            Button { select(status) } label: {
                                MatchRow(status: status, isSelected: selection?.faFlightID == status.faFlightID)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if let moving, let selection {
                        Button {
                            Task { await move(moving, to: selection) }
                        } label: {
                            HStack {
                                Spacer()
                                if isMoving {
                                    ProgressView().tint(CockpitTheme.canvas)
                                } else {
                                    Text("Move \(moving.displayIdent) Here")
                                        .font(.system(size: 14, weight: .bold))
                                }
                                Spacer()
                            }
                            .foregroundStyle(CockpitTheme.canvas)
                            .padding(.vertical, 12)
                            .background(isMoving ? CockpitTheme.dim : CockpitTheme.accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(isMoving)
                    } else if moving == nil, selection != nil || offlineIdent != nil {
                        CockpitSectionHeader(title: "Booking (Optional)")
                            .padding(.top, 4)
                        HStack(spacing: 8) {
                            TextField("Seat", text: $seat)
                                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                                .textInputAutocapitalization(.characters)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(CockpitTheme.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(CockpitTheme.hairline, lineWidth: 1))

                            TextField("PNR", text: $confirmationCode)
                                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(CockpitTheme.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(CockpitTheme.hairline, lineWidth: 1))
                        }

                        Button {
                            add()
                        } label: {
                            HStack {
                                Spacer()
                                Text("Track Flight")
                                    .font(.system(size: 14, weight: .bold))
                                Spacer()
                            }
                            .foregroundStyle(CockpitTheme.canvas)
                            .padding(.vertical, 12)
                            .background(CockpitTheme.accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .background(CockpitTheme.canvas.ignoresSafeArea())
            .navigationTitle(moving.map { "Move \($0.displayIdent)" } ?? "Add Flight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .onChange(of: ident) { offlineIdent = nil }
        .onChange(of: day) { offlineIdent = nil }
    }

    private var flightDate: FlightDate { FlightDate(date: day, in: .current) }

    private func select(_ status: FlightStatus) {
        selection = selection?.faFlightID == status.faFlightID ? nil : status
    }

    private func search() async {
        guard let parsed = FlightIdent(ident) else { return }
        isSearching = true
        issue = nil
        selection = nil
        offlineIdent = nil
        defer { isSearching = false }
        do throws(SkylineAPIError) {
            matches = try await searchPatiently(parsed)
            if matches.isEmpty {
                issue = "No \(parsed.display) found on \(flightDate.description)."
            } else if matches.count == 1 {
                selection = matches.first
            }
        } catch {
            matches = []
            switch error {
            case .offline where moving != nil:
                issue = "You're offline. Moving a flight needs the airline to confirm the new one."
            case .offline where Airlines.tracked.contains(parsed.airline):
                offlineIdent = parsed
                issue = "You're offline. Track \(parsed.display) now and Skyline checks it with \(Airlines.name(for: parsed.airline)) when you're back online."
            case .offline:
                issue = "You're offline. Skyline reads United, American, Delta and Southwest. Check \(Airlines.name(for: parsed.airline)) flights when you're back online."
            default:
                issue = error.message
            }
        }
    }

    /// Delta is read one flight a minute through a browser, so a busy relay can miss the server's wait.
    /// The request stays queued, so asking again picks up the answer once it lands.
    private func searchPatiently(_ parsed: FlightIdent) async throws(SkylineAPIError) -> [FlightStatus] {
        let date = flightDate
        var attempt = 1
        while true {
            do throws(SkylineAPIError) {
                return try await model.search(ident: parsed.normalized, date: date)
            } catch .airlineSlow where attempt < 6 && FlightIdent(ident) == parsed && flightDate == date && !Task.isCancelled {
                attempt += 1
                issue = "\(Airlines.name(for: parsed.airline)) is slow, still looking…"
                try? await Task.sleep(for: .seconds(5))
                issue = nil
            }
        }
    }

    private func move(_ flight: TrackedFlight, to status: FlightStatus) async {
        isMoving = true
        issue = nil
        defer { isMoving = false }
        do throws(SkylineAPIError) {
            try await model.move(flight.id, to: status)
            dismiss()
        } catch {
            issue = error == .offline ? "You're offline. Try the move again when you're back online." : error.message
        }
    }

    private func add() {
        if let selection {
            let date = FlightDate(date: selection.departure, in: selection.origin.timeZone ?? .current)
            model.add(ident: selection.ident, date: date, status: selection, seat: seat, confirmationCode: confirmationCode)
        } else if let offlineIdent {
            model.add(ident: offlineIdent.normalized, date: flightDate, status: nil, seat: seat, confirmationCode: confirmationCode)
        } else {
            return
        }
        dismiss()
    }
}

private struct MatchRow: View {
    let status: FlightStatus
    let isSelected: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(FlightIdent(status.ident)?.display ?? status.ident) · \(status.airlineName)")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(CockpitTheme.ink)
                Text("\(status.origin.code) \(status.origin.time(status.departure)) → \(status.destination.code) \(status.destination.time(status.arrival))")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(CockpitTheme.ink)
                Text("\(status.origin.displayCity) to \(status.destination.displayCity)\(status.aircraftType.map { " · \($0)" } ?? "")")
                    .font(.system(size: 11))
                    .foregroundStyle(CockpitTheme.muted)
            }
            Spacer()
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isSelected ? CockpitTheme.accent : CockpitTheme.dim)
                .font(.title3)
        }
        .padding(12)
        .background(CockpitTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isSelected ? CockpitTheme.accent.opacity(0.6) : CockpitTheme.hairline, lineWidth: 1)
        )
    }
}
