import Dependencies
import Foundation
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to find a route that stops at several places.

    Use the pickers to choose the places. The list has the streets of each part of the walk, and \
    the map draws all of it as one line.

    To accomplish this, a single statement has one `route(from:to:)` for each part. `collect()` puts \
    their paths in one geometry, and `merged()` joins each line with the next one. A line is better \
    than its pieces: a map draws it without gaps, and it can be saved as one track. Lines are only \
    joined where two of them meet, so in other networks there can be several, and `parts` has each one.
    """

@Selection
struct TripLine: Equatable {
    var minutes: Double?
    var path: Geometry<Curves>?
}

struct TripLeg: Identifiable {
    let id: Int
    let end: WalkPlace
    let streets: [WalkingLeg]

    var minutes: Double { streets.map(\.minutes).reduce(0, +) }
}

struct Trip: FetchKeyRequest {
    var stops: [WalkPlace] = [.casaBatllo, .conservatori, .tetuan]

    struct Value {
        var legs: [TripLeg] = []
        var line = TripLine()
    }

    // There is no route from a place to itself.
    var pairs: [(start: WalkPlace, end: WalkPlace)] {
        zip(stops, stops.dropFirst()).filter { $0 != $1 }.map { (start: $0, end: $1) }
    }

    func fetch(_ db: Database) throws -> Value {
        guard !pairs.isEmpty else { return Value() }
        return Value(
            legs: try pairs.enumerated().map { index, pair in
                let steps = try Street
                    .steps(from: pair.start.coordinate, to: pair.end.coordinate)
                    .fetchAll(db)
                return TripLeg(id: index, end: pair.end, streets: steps.legs)
            },
            line: try TripLine.through(pairs).fetchOne(db) ?? TripLine()
        )
    }
}

extension TripLine {
    // The SQL for two parts, where `route` is the one of "Find a route" from each place to the next:
    //
    // WITH "legs"("minutes", "path") AS (SELECT * FROM (route) UNION ALL SELECT * FROM (route))
    // SELECT sum("minutes"), ST_LineMerge(ST_Collect("path")) FROM "legs"
    static func through(_ pairs: [(start: WalkPlace, end: WalkPlace)]) -> SQLQueryExpression<TripLine> {
        let legs = pairs.map { pair -> QueryFragment in
            "SELECT * FROM (\(Street.route(from: pair.start.coordinate, to: pair.end.coordinate)))"
        }
        let path = #sql(#""path""#, as: Geometry<LineString>.self)
        return #sql(
            """
            WITH "legs"("minutes", "path") AS (\(legs.joined(separator: " UNION ALL ")))
            SELECT sum("minutes"), \(path.collect().merged()) FROM "legs"
            """
        )
    }
}

struct StopsView: View {
    @State private var trip = Trip()
    @FetchAll(Street.order(by: \.id)) private var streets
    @Fetch(Trip()) private var directions = Trip.Value()

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                picker("From", at: 0)
                picker("Stop", at: 1)
                picker("To", at: 2)
                LabeledContent("Total", value: text(directions.line.minutes ?? 0))
                Map(initialPosition: .region(.eixample), interactionModes: []) {
                    ForEach(streets) { street in
                        MapPolyline(street.path)
                            .stroke(.gray, lineWidth: 1)
                    }
                    ForEach(directions.line.path?.parts ?? [], id: \.self) { line in
                        MapPolyline(line)
                            .stroke(.blue, lineWidth: 5)
                    }
                    ForEach(Array(trip.stops.enumerated()), id: \.offset) { index, stop in
                        Annotation("", coordinate: CLLocationCoordinate2D(stop.coordinate)) {
                            Image(systemName: "\(index + 1).circle.fill")
                                .font(.title2)
                                .foregroundStyle(.white, .orange)
                        }
                    }
                }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
            }
            ForEach(directions.legs) { leg in
                Section("To \(leg.end.rawValue), \(text(leg.minutes))") {
                    ForEach(Array(leg.streets.enumerated()), id: \.offset) { _, street in
                        LabeledContent(street.street, value: text(street.minutes))
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Stops")
        .task(id: trip) { await tripChanged() }
    }

    private func picker(_ title: String, at index: Int) -> some View {
        Picker(title, selection: $trip.stops[index]) {
            ForEach(WalkPlace.allCases, id: \.self) { place in
                Text(place.rawValue)
            }
        }
    }

    private func text(_ minutes: Double) -> String {
        "\(minutes.formatted(.number.precision(.fractionLength(0...1)))) min"
    }

    private func tripChanged() async {
        await withErrorReporting {
            _ = try await $directions.load(trip, animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        StopsView()
    }
}
