import SwiftUI
import WidgetKit
import SkylineCore
import SkylineKit

struct NextFlightEntry: TimelineEntry {
    let date: Date
    let flight: Flight?
}

struct NextFlightProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextFlightEntry {
        NextFlightEntry(date: Date(), flight: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (NextFlightEntry) -> Void) {
        completion(NextFlightEntry(date: Date(), flight: nil))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NextFlightEntry>) -> Void) {
        let entry = NextFlightEntry(date: Date(), flight: nil)
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(1800))))
    }
}

struct NextFlightWidgetView: View {
    let entry: NextFlightEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let flight = entry.flight {
                Text(flight.ident).font(.headline)
                Text("\(flight.origin.code) → \(flight.destination.code)").font(.subheadline)
            } else {
                Label("No upcoming flights", systemImage: "airplane")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct NextFlightWidget: Widget {
    let kind = "NextFlightWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NextFlightProvider()) { entry in
            NextFlightWidgetView(entry: entry)
        }
        .configurationDisplayName("Up Next")
        .description("Your next tracked flight.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryInline, .accessoryRectangular])
    }
}

@main
struct SkylineWidgetBundle: WidgetBundle {
    var body: some Widget {
        NextFlightWidget()
    }
}
