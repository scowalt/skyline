import SwiftUI
import SkylineCore
import SkylineKit

@main
struct SkylineApp: App {
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                ContentUnavailableView(
                    "No Flights",
                    systemImage: "airplane",
                    description: Text("Add a flight by number or let ScoBot sync your confirmations.")
                )
                .navigationTitle("Skyline")
            }
        }
    }
}
