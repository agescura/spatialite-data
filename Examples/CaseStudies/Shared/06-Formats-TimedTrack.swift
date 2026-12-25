import Dependencies
import Foundation
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to store when somebody was at each point of a track, and how \
    to ask the database about it.

    Use the picker to choose a time. The map shows where the bicycle was, and the blue line is its \
    way until then. The list has the places that it passed by, in order, with the time \
    of each one. It stopped for nine minutes at La Boqueria.

    To accomplish this, the column stores a `LineStringM`, and each of its points is a \
    `MeasuredCoordinate`: a coordinate with a number, which here is the time in seconds. \
    `point(atMeasure:)` calculates the position between two points, and \
    `portion(fromMeasure:toMeasure:)` gives the points that were recorded until a time. \
    `measure(closestTo:)` says when the track passed by a place, and needs meters, so \
    `transform(to:)` projects both.
    """

@Table
struct Ride: Identifiable, Equatable {
    let id: Int
    var name = ""
    var path: Geometry<LineStringM>
}

extension Ride {
    static let start = 1_790_000_000.0

    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "rides" (
                "id" INTEGER PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL DEFAULT ''
            )
            """
        )
        .execute(db)
        _ = try Ride.addGeometryColumn(\.path).fetchOne(db)
        try Ride.insert {
            Ride(
                id: 1,
                name: "From the center to Sant Pau",
                path: Geometry([
                    point(41.3870, 2.1700, minutes: 0),
                    point(41.3817, 2.1716, minutes: 4),
                    point(41.3818, 2.1716, minutes: 13),
                    point(41.3840, 2.1762, minutes: 16),
                    point(41.3875, 2.1753, minutes: 19),
                    point(41.4036, 2.1744, minutes: 27),
                    point(41.4114, 2.1744, minutes: 32),
                ])
            )
        }
        .execute(db)
    }

    private static func point(_ latitude: Double, _ longitude: Double, minutes: Double) -> MeasuredCoordinate {
        MeasuredCoordinate(
            Coordinate(latitude: latitude, longitude: longitude),
            measure: start + minutes * 60
        )
    }
}

@Selection
struct RideMoment: Equatable {
    let position: Geometry<PointM>?
    let done: Geometry<CurvesM>?

    // The recorded points, and the last piece until the position.
    var line: [CLLocationCoordinate2D] {
        let positions = (done?.coordinates.flatMap(\.self) ?? []) + [position?.coordinates].compactMap(\.self)
        return positions.map { CLLocationCoordinate2D($0.coordinate) }
    }
}

@Selection
struct PassedPlace: Identifiable, Equatable {
    let id: Place.ID
    let name: String
    let time: Double?
}

struct RideAtATime: FetchKeyRequest {
    struct Value: Equatable, Sendable {
        var ride: Ride?
        var moment: RideMoment?
        var places: [PassedPlace] = []
    }

    var minutes = 0.0

    func fetch(_ db: Database) throws -> Value {
        guard let ride = try Ride.find(1).fetchOne(db) else { return Value() }
        return Value(
            ride: ride,
            moment: try Ride.moment(id: ride.id, time: Ride.start + minutes * 60).fetchOne(db),
            places: try Place.passed(by: ride.path).fetchAll(db)
        )
    }
}

extension Ride {
    // The SQL, where `time` is the number of seconds:
    //
    // SELECT CASE WHEN time BETWEEN ST_MinM("rides"."path") AND ST_MaxM("rides"."path")
    //     THEN ST_TrajectoryInterpolatePoint("rides"."path", time) END AS "position",
    //   ST_CollectionExtract(ST_LocateBetween("rides"."path", 0.0, time), 2) AS "done"
    // FROM "rides"
    // WHERE (("rides"."id") = (1))
    static func moment(id: Ride.ID, time: Double) -> Select<RideMoment, Ride, ()> {
        Ride
            .where { $0.id.eq(id) }
            .select {
                RideMoment.Columns(
                    position: $0.path.point(atMeasure: time).asGeometry(),
                    done: $0.path.portion(fromMeasure: 0.0, toMeasure: time).asGeometry()
                )
            }
    }
}

extension Place {
    // The SQL, where `line` and `place` are the track and the place in UTM, and `time` is all that it
    // takes to know when the track passed by the place:
    //
    // (SELECT CASE WHEN ST_Length(line) > 0 AND ST_Length(line) < 1e999
    //   THEN ST_InterpolatePoint(line, "g2") END FROM (SELECT place AS "g2"))
    //
    // SELECT "places"."id" AS "id", "places"."name" AS "name", time AS "time"
    // FROM "places"
    // WHERE ((ST_Distance(line, place)) < (100.0))
    // ORDER BY time
    static func passed(by path: Geometry<LineStringM>) -> Select<PassedPlace, Place, ()> {
        let zone = SRID.utm(around: Center.catalunya.coordinate)
        let line = path.transform(to: zone)
        return Place
            .where { line.distance(to: $0.location.transform(to: zone)) < 100 }
            .order { line.measure(closestTo: $0.location.transform(to: zone)) }
            .select {
                PassedPlace.Columns(
                    id: $0.id,
                    name: $0.name,
                    time: line.measure(closestTo: $0.location.transform(to: zone))
                )
            }
    }
}

struct TimedTrackView: View {
    @State private var minutes = 22.0
    @Fetch private var ride = RideAtATime.Value()

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Time", selection: $minutes) {
                    ForEach([0.0, 2, 8, 15, 22, 32], id: \.self) { minutes in
                        Text(time(Ride.start + minutes * 60))
                    }
                }
                Map(initialPosition: .region(.barcelona), interactionModes: []) {
                    if let path = ride.ride?.path {
                        MapPolyline(path)
                            .stroke(.gray.opacity(0.6), lineWidth: 5)
                    }
                    MapPolyline(coordinates: ride.moment?.line ?? [])
                        .stroke(.blue, lineWidth: 5)
                    if let position = ride.moment?.position?.coordinates.coordinate {
                        Annotation("", coordinate: CLLocationCoordinate2D(position)) {
                            Image(systemName: "bicycle.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.white, .blue)
                        }
                    }
                }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
            }
            Section("Passed by") {
                ForEach(ride.places) { place in
                    LabeledContent(place.name, value: place.time.map(time) ?? "")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Where and when")
        .task(id: minutes) { await minutesChanged() }
    }

    private func time(_ seconds: Double) -> String {
        Date(timeIntervalSince1970: seconds).formatted(date: .omitted, time: .shortened)
    }

    private func minutesChanged() async {
        await withErrorReporting {
            _ = try await $ride.load(RideAtATime(minutes: minutes), animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        TimedTrackView()
    }
}
