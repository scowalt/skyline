import SkylineCore
import SkylineKit
import SwiftUI

struct FlightListView: View {
    @Bindable var model: AppModel
    @State private var isSearching = false
    @State private var isShowingSettings = false

    var body: some View {
        NavigationStack(path: $model.path) {
            content
                .navigationTitle("Skyline")
                .navigationDestination(for: FlightID.self) { id in
                    FlightDetailView(model: model, id: id)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Add flight", systemImage: "plus") { isSearching = true }
                            .disabled(!model.isConfigured)
                    }
                }
                .refreshable { await model.refresh() }
                .sheet(isPresented: $isSearching) { SearchView(model: model) }
                .sheet(isPresented: $isShowingSettings) { SettingsView(model: model) }
        }
        .onOpenURL { url in
            guard url.scheme == "skyline", url.host() == "flight", let id = url.pathComponents.dropFirst().first else { return }
            isSearching = false
            isShowingSettings = false
            model.open(FlightID(id))
        }
    }

    @ViewBuilder
    private var content: some View {
        if !model.isConfigured {
            ContentUnavailableView {
                Label("Connect Skyline", systemImage: "antenna.radiowaves.left.and.right")
            } description: {
                Text("Add your Worker URL and API token to load flights.")
            } actions: {
                Button("Open Settings") { isShowingSettings = true }
                    .buttonStyle(.borderedProminent)
            }
        } else if model.flights.isEmpty, model.isRefreshing {
            ProgressView()
        } else if model.flights.isEmpty {
            ContentUnavailableView {
                Label("No Flights", systemImage: "airplane")
            } description: {
                Text(model.issue?.message ?? "Add a flight by number, or let ScoBot add it from your confirmation email.")
            } actions: {
                Button("Add Flight") { isSearching = true }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            list
        }
    }

    private var list: some View {
        let sections = model.sections
        return List {
            if let issue = model.issue {
                Label(issue.message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            section("Now", sections.active)
            section("Upcoming", sections.upcoming)
            section("Recent", sections.past)
            if let fetchedAt = model.fetchedAt {
                Text(model.isDemo ? "Demo data" : "Updated \(fetchedAt, style: .relative) ago")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder
    private func section(_ title: String, _ flights: [TrackedFlight]) -> some View {
        if !flights.isEmpty {
            Section(title) {
                ForEach(flights) { flight in
                    NavigationLink(value: flight.id) {
                        FlightCard(flight: flight, now: model.now)
                    }
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            Task { await model.delete(flight.id) }
                        }
                    }
                }
            }
        }
    }
}
