import SkylineCore
import SwiftUI

struct SearchView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var ident = ""
    @State private var day = Date.now
    @State private var matches: [FlightStatus] = []
    @State private var isSearching = false
    @State private var issue: String?
    @State private var selection: FlightStatus?
    @State private var seat = ""
    @State private var confirmationCode = ""
    @State private var isAdding = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Flight number, like UA 123", text: $ident)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { Task { await search() } }
                    DatePicker("Date", selection: $day, displayedComponents: .date)
                    Button {
                        Task { await search() }
                    } label: {
                        HStack {
                            Text("Search")
                            if isSearching { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(FlightIdent(ident) == nil || isSearching)
                } footer: {
                    if !model.isConfigured {
                        Text("Connect a Skyline Worker in Settings to search flights.")
                    }
                }
                if let issue {
                    Section { Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                }
                if !matches.isEmpty {
                    Section("Matches") {
                        ForEach(matches, id: \.faFlightID) { status in
                            Button { select(status) } label: { MatchRow(status: status, isSelected: selection?.faFlightID == status.faFlightID) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                if selection != nil {
                    Section("Booking (optional)") {
                        TextField("Seat", text: $seat)
                            .textInputAutocapitalization(.characters)
                        TextField("Confirmation code", text: $confirmationCode)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                    }
                    Section {
                        Button {
                            Task { await add() }
                        } label: {
                            HStack {
                                Text("Track Flight").bold()
                                if isAdding { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(isAdding)
                    }
                }
            }
            .navigationTitle("Add Flight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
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
        defer { isSearching = false }
        do throws(SkylineAPIError) {
            matches = try await model.search(ident: parsed.normalized, date: flightDate)
            if matches.isEmpty {
                issue = "No \(parsed.display) found on \(flightDate.description)."
            } else if matches.count == 1 {
                selection = matches.first
            }
        } catch {
            matches = []
            issue = error.message
        }
    }

    private func add() async {
        guard let selection else { return }
        isAdding = true
        defer { isAdding = false }
        do throws(SkylineAPIError) {
            let date = FlightDate(date: selection.departure, in: selection.origin.timeZone ?? .current)
            try await model.add(selection, date: date, seat: seat, confirmationCode: confirmationCode)
            dismiss()
        } catch {
            issue = error.message
        }
    }
}

private struct MatchRow: View {
    let status: FlightStatus
    let isSelected: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(FlightIdent(status.ident)?.display ?? status.ident) · \(status.airlineName)")
                    .font(.headline)
                Text("\(status.origin.code) \(status.origin.time(status.departure)) → \(status.destination.code) \(status.destination.time(status.arrival))")
                    .font(.subheadline.monospacedDigit())
                Text("\(status.origin.displayCity) to \(status.destination.displayCity)\(status.aircraftType.map { " · \($0)" } ?? "")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isSelected ? .blue : .secondary)
                .font(.title3)
        }
        .contentShape(Rectangle())
    }
}
