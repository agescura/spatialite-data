import Dependencies
import Foundation
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to find the best corner for two people to meet.

    Use the pickers to choose where each one is. The list has the three corners where they can meet \
    first, and the map shows the way of each one to the best of them. What counts is how long the \
    last one takes: a corner where one waits for a quarter of an hour is not a good one.

    To accomplish this, a single statement reads the network twice. `reachable(from:within:)` gives \
    the minutes from each person to every corner, a join puts both together, and `max` is the time \
    of the last one. The network does not give the corner where each one already is, so a `UNION` \
    adds it with 0 minutes.
    """

@Selection
struct MeetingPoint: Identifiable, Equatable {
    let id: Corner.ID
    let streets: String
    let location: Geometry<SpatiaLiteQueries.Point>
    let firstMinutes: Double
    let secondMinutes: Double

    /// When both are there.
    var minutes: Double { Swift.max(firstMinutes, secondMinutes) }
}

extension Street {
    // Every corner, with the minutes to walk there. The SQL, where `reachable` is the one of
    // "Find a route":
    //
    // SELECT "NodeTo" AS "cornerID", "Cost" AS "minutes" FROM (reachable) UNION ALL SELECT corner, 0.0
    static func minutes(from corner: some QueryExpression<Corner.ID>) -> QueryFragment {
        """
        SELECT "NodeTo" AS "cornerID", "Cost" AS "minutes" \
        FROM (\(network.reachable(from: corner, within: 60))) \
        UNION ALL SELECT \(corner), 0.0
        """
    }
}

extension MeetingPoint {
    // The SQL, where `minutes` is the query above, from the corner that is nearest to each person:
    //
    // WITH "first" AS (minutes), "second" AS (minutes)
    // SELECT "corners"."id", (
    //   SELECT group_concat("name", ' / ') FROM (
    //     SELECT DISTINCT "name" FROM "streets" WHERE "corners"."id" IN ("startID", "endID") ORDER BY "id"
    //   )
    // ), "corners"."location", "first"."minutes", "second"."minutes"
    // FROM "corners"
    // JOIN "first" ON "first"."cornerID" = "corners"."id"
    // JOIN "second" ON "second"."cornerID" = "corners"."id"
    // ORDER BY max("first"."minutes", "second"."minutes"), "first"."minutes" + "second"."minutes", "corners"."id"
    // LIMIT 3
    static func best(for first: Coordinate, and second: Coordinate) -> SQLQueryExpression<MeetingPoint> {
        #sql(
            """
            WITH "first" AS (\(Street.minutes(from: Corner.nearest(to: first)))), \
            "second" AS (\(Street.minutes(from: Corner.nearest(to: second))))
            SELECT \(Corner.id), (
                SELECT group_concat("name", ' / ') FROM (
                    SELECT DISTINCT "name" FROM \(Street.self)
                    WHERE \(Corner.id) IN ("startID", "endID") ORDER BY "id"
                )
            ), \(Corner.location), "first"."minutes", "second"."minutes"
            FROM \(Corner.self)
            JOIN "first" ON "first"."cornerID" = \(Corner.id)
            JOIN "second" ON "second"."cornerID" = \(Corner.id)
            ORDER BY max("first"."minutes", "second"."minutes"), "first"."minutes" + "second"."minutes", \(Corner.id)
            LIMIT 3
            """
        )
    }
}

struct Meeting: FetchKeyRequest {
    var first = WalkPlace.casaBatllo
    var second = WalkPlace.tetuan

    struct Value: Equatable, Sendable {
        var points: [MeetingPoint] = []
        /// The way to the best corner. There is none for who is already there.
        var firstRoute: NetworkRoute<WGS84>?
        var secondRoute: NetworkRoute<WGS84>?
    }

    func fetch(_ db: Database) throws -> Value {
        var value = Value(
            points: try MeetingPoint.best(for: first.coordinate, and: second.coordinate).fetchAll(db)
        )
        if let best = value.points.first {
            value.firstRoute = try Street.route(from: first.coordinate, to: best.location.coordinates)
                .fetchOne(db)
            value.secondRoute = try Street.route(from: second.coordinate, to: best.location.coordinates)
                .fetchOne(db)
        }
        return value
    }
}

struct MeetingPointView: View {
    @State private var request = Meeting()
    @FetchAll(Street.order(by: \.id)) private var streets
    @Fetch(Meeting()) private var meeting = Meeting.Value()

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("You are at", selection: $request.first) {
                    places
                }
                Picker("Your friend is at", selection: $request.second) {
                    places
                }
                Map(initialPosition: .region(.eixample), interactionModes: []) {
                    ForEach(streets) { street in
                        MapPolyline(street.path)
                            .stroke(.gray, lineWidth: 1)
                    }
                    if let route = meeting.firstRoute {
                        MapPolyline(route.path)
                            .stroke(.blue, lineWidth: 5)
                    }
                    if let route = meeting.secondRoute {
                        MapPolyline(route.path)
                            .stroke(.orange, lineWidth: 5)
                    }
                    if let best = meeting.points.first {
                        Annotation("", coordinate: CLLocationCoordinate2D(best.location.coordinates)) {
                            Image(systemName: "person.2.circle.fill")
                                .font(.title)
                                .foregroundStyle(.white, .green)
                        }
                    }
                }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
            }
            ForEach(meeting.points) { point in
                Section(point.streets) {
                    LabeledContent("You", value: text(point.firstMinutes))
                    LabeledContent("Your friend", value: text(point.secondMinutes))
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Meeting point")
        .task(id: request) { await requestChanged() }
    }

    private var places: some View {
        ForEach(WalkPlace.allCases, id: \.self) { place in
            Text(place.rawValue)
        }
    }

    private func text(_ minutes: Double) -> String {
        "\(minutes.formatted(.number.precision(.fractionLength(0...1)))) min"
    }

    private func requestChanged() async {
        await withErrorReporting {
            _ = try await $meeting.load(request, animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        MeetingPointView()
    }
}
