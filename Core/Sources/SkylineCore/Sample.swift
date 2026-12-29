import Foundation

public enum SampleAirports {
    public static let sea = Endpoint(code: "SEA", icao: "KSEA", name: "Seattle-Tacoma Intl", city: "Seattle", timezone: "America/Los_Angeles", coordinate: GeoPoint(latitude: 47.4502, longitude: -122.3088))
    public static let jfk = Endpoint(code: "JFK", icao: "KJFK", name: "John F Kennedy Intl", city: "New York", timezone: "America/New_York", coordinate: GeoPoint(latitude: 40.6413, longitude: -73.7781))
    public static let sfo = Endpoint(code: "SFO", icao: "KSFO", name: "San Francisco Intl", city: "San Francisco", timezone: "America/Los_Angeles", coordinate: GeoPoint(latitude: 37.6189, longitude: -122.3750))
    public static let ord = Endpoint(code: "ORD", icao: "KORD", name: "Chicago O'Hare Intl", city: "Chicago", timezone: "America/Chicago", coordinate: GeoPoint(latitude: 41.9742, longitude: -87.9073))
    public static let lax = Endpoint(code: "LAX", icao: "KLAX", name: "Los Angeles Intl", city: "Los Angeles", timezone: "America/Los_Angeles", coordinate: GeoPoint(latitude: 33.9416, longitude: -118.4085))
    public static let aus = Endpoint(code: "AUS", icao: "KAUS", name: "Austin-Bergstrom Intl", city: "Austin", timezone: "America/Chicago", coordinate: GeoPoint(latitude: 30.1975, longitude: -97.6664))
    public static let las = Endpoint(code: "LAS", icao: "KLAS", name: "Harry Reid Intl", city: "Las Vegas", timezone: "America/Los_Angeles", coordinate: GeoPoint(latitude: 36.0840, longitude: -115.1537))
    public static let oak = Endpoint(code: "OAK", icao: "KOAK", name: "Oakland Intl", city: "Oakland", timezone: "America/Los_Angeles", coordinate: GeoPoint(latitude: 37.7126, longitude: -122.2197))
}

public enum SampleFlights {
    public static func all(now: Date) -> [TrackedFlight] {
        let now = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60)
        return [inFlight(now: now), delayedInbound(now: now), tomorrow(now: now), landed(now: now)]
    }

    public static func inFlight(now: Date) -> TrackedFlight {
        let out = now.addingTimeInterval(-2 * 3600 - 10 * 60)
        let progress = 0.55
        let status = FlightStatus(
            faFlightID: "DAL2410-demo",
            ident: "DL2410",
            identICAO: "DAL2410",
            airlineIATA: "DL",
            flightNumber: "2410",
            aircraftType: "A321",
            registration: "N391DN",
            statusText: "En Route / On Time",
            progressPercent: Int(progress * 100),
            origin: with(SampleAirports.sea, terminal: "S", gate: "S12"),
            destination: with(SampleAirports.jfk, terminal: "4", gate: "B32", baggageClaim: "6"),
            times: FlightTimes(
                gateDeparture: EventTimes(scheduled: out.addingTimeInterval(-5 * 60), estimated: out, actual: out),
                takeoff: EventTimes(scheduled: out.addingTimeInterval(10 * 60), actual: out.addingTimeInterval(18 * 60)),
                landing: EventTimes(scheduled: out.addingTimeInterval(5 * 3600 - 15 * 60), estimated: out.addingTimeInterval(5 * 3600 - 22 * 60)),
                gateArrival: EventTimes(scheduled: out.addingTimeInterval(5 * 3600), estimated: out.addingTimeInterval(5 * 3600 - 8 * 60))
            ),
            position: AircraftPosition(
                coordinate: Geo.interpolate(SampleAirports.sea.coordinate!, SampleAirports.jfk.coordinate!, fraction: progress),
                altitudeFeet: 36000,
                groundspeedKnots: 478,
                heading: 96,
                timestamp: now.addingTimeInterval(-60)
            )
        )
        return tracked("flt_demo_dl2410", status: status, seat: "21C", confirmation: "HX7Q2M", source: .scobot, now: now)
    }

    public static func delayedInbound(now: Date) -> TrackedFlight {
        let out = now.addingTimeInterval(1 * 3600 + 50 * 60)
        let status = FlightStatus(
            faFlightID: "UAL431-demo",
            ident: "UA431",
            identICAO: "UAL431",
            airlineIATA: "UA",
            flightNumber: "431",
            aircraftType: "B39M",
            registration: "N37522",
            statusText: "Scheduled / Delayed",
            inboundFAFlightID: "UAL1932-demo",
            origin: with(SampleAirports.sfo, terminal: "3", gate: "F14"),
            destination: with(SampleAirports.ord, terminal: "1", gate: "C18"),
            times: FlightTimes(
                gateDeparture: EventTimes(scheduled: out, estimated: out.addingTimeInterval(20 * 60)),
                takeoff: EventTimes(scheduled: out.addingTimeInterval(15 * 60), estimated: out.addingTimeInterval(35 * 60)),
                landing: EventTimes(scheduled: out.addingTimeInterval(4 * 3600), estimated: out.addingTimeInterval(4 * 3600 + 20 * 60)),
                gateArrival: EventTimes(scheduled: out.addingTimeInterval(4 * 3600 + 15 * 60), estimated: out.addingTimeInterval(4 * 3600 + 35 * 60))
            ),
            airlineBoardingTime: out.addingTimeInterval(20 * 60 - 45 * 60)
        )
        let inboundOff = now.addingTimeInterval(-20 * 60)
        let inboundIn = out.addingTimeInterval(-35 * 60 + 50 * 60)
        let progress = 0.30
        let inbound = FlightStatus(
            faFlightID: "UAL1932-demo",
            ident: "UA1932",
            identICAO: "UAL1932",
            airlineIATA: "UA",
            flightNumber: "1932",
            aircraftType: "B39M",
            registration: "N37522",
            statusText: "En Route / Delayed",
            progressPercent: Int(progress * 100),
            origin: with(SampleAirports.lax, terminal: "7", gate: "71A"),
            destination: with(SampleAirports.sfo, terminal: "3", gate: "F14"),
            times: FlightTimes(
                gateDeparture: EventTimes(scheduled: inboundOff.addingTimeInterval(-65 * 60), actual: inboundOff.addingTimeInterval(-15 * 60)),
                takeoff: EventTimes(scheduled: inboundOff.addingTimeInterval(-50 * 60), actual: inboundOff),
                landing: EventTimes(scheduled: inboundIn.addingTimeInterval(-50 * 60 - 8 * 60), estimated: inboundIn.addingTimeInterval(-8 * 60)),
                gateArrival: EventTimes(scheduled: inboundIn.addingTimeInterval(-50 * 60), estimated: inboundIn)
            ),
            position: AircraftPosition(
                coordinate: Geo.interpolate(SampleAirports.lax.coordinate!, SampleAirports.sfo.coordinate!, fraction: progress),
                heading: 319,
                timestamp: now.addingTimeInterval(-2 * 60)
            )
        )
        var flight = tracked("flt_demo_ua431", status: status, seat: "7A", confirmation: "KD82NP", source: .scobot, now: now)
        flight.inbound = inbound
        return flight
    }

    public static func tomorrow(now: Date) -> TrackedFlight {
        let out = now.addingTimeInterval(26 * 3600)
        let status = FlightStatus(
            faFlightID: "AAL2299-demo",
            ident: "AA2299",
            identICAO: "AAL2299",
            airlineIATA: "AA",
            flightNumber: "2299",
            aircraftType: "Airbus A321neo",
            registration: "N14565",
            statusText: "Scheduled",
            origin: with(SampleAirports.ord, terminal: "Terminal 1, Concourse B", gate: "B10"),
            destination: with(SampleAirports.aus),
            times: FlightTimes(
                gateDeparture: EventTimes(scheduled: out),
                takeoff: EventTimes(scheduled: out.addingTimeInterval(15 * 60)),
                landing: EventTimes(scheduled: out.addingTimeInterval(2 * 3600 + 35 * 60)),
                gateArrival: EventTimes(scheduled: out.addingTimeInterval(2 * 3600 + 45 * 60))
            )
        )
        return tracked("flt_demo_aa2299", status: status, seat: "12F", confirmation: "QWE4RT", source: .app, now: now)
    }

    public static func landed(now: Date) -> TrackedFlight {
        let arrived = now.addingTimeInterval(-25 * 60)
        let status = FlightStatus(
            faFlightID: "SWA1402-demo",
            ident: "WN1402",
            identICAO: "SWA1402",
            airlineIATA: "WN",
            flightNumber: "1402",
            aircraftType: "B38M",
            registration: "N8710M",
            statusText: "Arrived / Gate Arrival",
            progressPercent: 100,
            origin: with(SampleAirports.las, terminal: "1", gate: "B9"),
            destination: with(SampleAirports.oak, terminal: "2", gate: "28", baggageClaim: "3"),
            times: FlightTimes(
                gateDeparture: EventTimes(scheduled: arrived.addingTimeInterval(-95 * 60), actual: arrived.addingTimeInterval(-92 * 60)),
                takeoff: EventTimes(scheduled: arrived.addingTimeInterval(-85 * 60), actual: arrived.addingTimeInterval(-80 * 60)),
                landing: EventTimes(scheduled: arrived.addingTimeInterval(-12 * 60), actual: arrived.addingTimeInterval(-7 * 60)),
                gateArrival: EventTimes(scheduled: arrived.addingTimeInterval(-3 * 60), actual: arrived)
            )
        )
        return tracked("flt_demo_wn1402", status: status, seat: nil, confirmation: "8XKD2L", source: .scobot, now: now)
    }

    private static func with(_ endpoint: Endpoint, terminal: String? = nil, gate: String? = nil, baggageClaim: String? = nil) -> Endpoint {
        var endpoint = endpoint
        endpoint.terminal = terminal
        endpoint.gate = gate
        endpoint.baggageClaim = baggageClaim
        return endpoint
    }

    private static func tracked(_ id: String, status: FlightStatus, seat: String?, confirmation: String, source: FlightSource, now: Date) -> TrackedFlight {
        TrackedFlight(
            id: FlightID(id),
            ident: status.ident,
            flightDate: FlightDate(date: status.times.gateDeparture.scheduled, in: status.origin.timeZone ?? .current),
            source: source,
            confirmationCode: confirmation,
            seat: seat,
            status: status,
            lastPolledAt: now.addingTimeInterval(-90),
            createdAt: now.addingTimeInterval(-7 * 24 * 3600),
            updatedAt: now.addingTimeInterval(-90)
        )
    }
}
