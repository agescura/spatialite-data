import Dependencies
import Foundation
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to know at what time somebody will pass by each place, before \
    they leave.

    Use the pickers to choose when they leave and how they go. The list has the places on the way, \
    in order, with the time of each one. Nobody has gone there yet: the times come from the length of \
    the way, as if the speed were always the same.

    To accomplish this, `length()` says how long the way is, and with the speed, when it ends. \
    `addingMeasures(from:to:)` gives each point of the line its time, in proportion to its length, \
    and `measure(closestTo:)` says the time of the point that is closest to a place. The line is the \
    ride of "Where and when", and `withoutMeasures()` takes away the times that it already had.
    """

enum Pace: String, CaseIterable {
    case walking = "Walking"
    case running = "Running"
    case cycling = "By bicycle"

    var metersPerSecond: Double {
        switch self {
        case .walking: 5_000 / 3_600
        case .running: 10_000 / 3_600
        case .cycling: 15_000 / 3_600
        }
    }
}

@Selection
struct Arrival: Identifiable, Equatable {
    let id: Place.ID
    let name: String
    let location: Geometry<SpatiaLiteQueries.Point>
    /// In seconds, from midnight.
    let time: Double?
}

struct ArrivalTimes: FetchKeyRequest {
    struct Value: Equatable, Sendable {
        var path: Geometry<LineString>?
        var meters = 0.0
        var arrivals: [Arrival] = []
    }

    static let zone = SRID.utm(around: Center.catalunya.coordinate)

    var departure = 9 * 3_600.0
    var pace = Pace.walking

    func fetch(_ db: Database) throws -> Value {
        let ride = try Ride.find(1)
            .select {
                let path = $0.path.withoutMeasures()
                return (path.asGeometry(), path.transform(to: Self.zone).length())
            }
            .fetchOne(db)
        guard let (path, meters) = ride, let meters else { return Value() }
        let arrival = departure + meters / pace.metersPerSecond
        return Value(
            path: path,
            meters: meters,
            arrivals: try Arrival.all(along: path, from: departure, to: arrival).fetchAll(db)
        )
    }
}

extension Arrival {
    // The SQL, where `line` and `place` are the way and the place in UTM, `timed` is the line with its
    // times, and `time` is all that it takes to know when the line passes by the place:
    //
    // CASE WHEN ST_Length(line) > 0 AND ST_Length(line) < 1e999
    //   THEN ST_AddMeasure(line, 32400.0, 36000.0) END
    //
    // (SELECT CASE WHEN ST_Length(timed) > 0 AND ST_Length(timed) < 1e999
    //   THEN ST_InterpolatePoint(timed, "g2") END FROM (SELECT place AS "g2"))
    //
    // SELECT "places"."id" AS "id", "places"."name" AS "name", "places"."location" AS "location", time AS "time"
    // FROM "places"
    // WHERE ((ST_Distance(line, place)) < (100.0))
    // ORDER BY time
    static func all(
        along path: Geometry<LineString>, from departure: Double, to arrival: Double
    ) -> Select<Arrival, Place, ()> {
        let line = path.transform(to: ArrivalTimes.zone)
        let timed = line.addingMeasures(from: departure, to: arrival)
        return Place
            .where { line.distance(to: $0.location.transform(to: ArrivalTimes.zone)) < 100 }
            .order { timed.measure(closestTo: $0.location.transform(to: ArrivalTimes.zone)) }
            .select {
                Arrival.Columns(
                    id: $0.id,
                    name: $0.name,
                    location: $0.location,
                    time: timed.measure(closestTo: $0.location.transform(to: ArrivalTimes.zone))
                )
            }
    }
}

struct ArrivalTimesView: View {
    @State private var request = ArrivalTimes()
    @Fetch(ArrivalTimes()) private var value = ArrivalTimes.Value()

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Leaves at", selection: $request.departure) {
                    ForEach([9.0, 12.5, 18], id: \.self) { hour in
                        Text(time(hour * 3_600)).tag(hour * 3_600)
                    }
                }
                Picker("How", selection: $request.pace) {
                    ForEach(Pace.allCases, id: \.self) { pace in
                        Text(pace.rawValue)
                    }
                }
                LabeledContent("Length", value: kilometers(value.meters))
                Map(initialPosition: .region(.barcelona), interactionModes: []) {
                    if let path = value.path {
                        MapPolyline(path)
                            .stroke(.blue, lineWidth: 5)
                    }
                    ForEach(Array(value.arrivals.enumerated()), id: \.element.id) { index, arrival in
                        Annotation("", coordinate: CLLocationCoordinate2D(arrival.location.coordinates)) {
                            Image(systemName: "\(index + 1).circle.fill")
                                .foregroundStyle(.white, .orange)
                        }
                    }
                }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
            }
            Section("Arrives at") {
                ForEach(Array(value.arrivals.enumerated()), id: \.element.id) { index, arrival in
                    LabeledContent("\(index + 1). \(arrival.name)", value: arrival.time.map(time) ?? "")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Arrival times")
        .task(id: request) { await requestChanged() }
    }

    private func time(_ seconds: Double) -> String {
        Duration.seconds((seconds / 60).rounded() * 60).formatted(.time(pattern: .hourMinute))
    }

    private func kilometers(_ meters: Double) -> String {
        "\((meters / 1_000).formatted(.number.precision(.fractionLength(1)))) km"
    }

    private func requestChanged() async {
        await withErrorReporting {
            _ = try await $value.load(request, animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        ArrivalTimesView()
    }
}
