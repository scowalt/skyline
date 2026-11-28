import SwiftUI
import WidgetKit

@main
struct SkylineWidgetBundle: WidgetBundle {
    var body: some Widget {
        UpNextWidget()
        FlightLiveActivity()
    }
}
