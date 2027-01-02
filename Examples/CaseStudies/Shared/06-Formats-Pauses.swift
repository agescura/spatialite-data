import Charts
import Dependencies
import Foundation
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to find where somebody stopped in a recorded track, how long \
    they were there, and how fast they went the rest of the time.

    The track has a position every 30 seconds. A telephone moves some meters even if it is on a \
    table, so a stop is not a line with no length: it is where the speed is less than a slow walk. \
    Use the picker to choose how long a stop has to be. With one minute, a traffic light is also a \
    stop.

    To accomplish this, a recursive query reads each position of the line with \
    `position(number:)`, and another one joins each position with the next one, to know the meters \
    and the seconds between them. The slow pieces that are together have the same difference \
    between their number and `row_number()`, so a `GROUP BY` of it makes one stop of them. \
    `collect()` and `centroid()` say where it was.
    """

@Table("deliveries")
struct Delivery: Identifiable, Equatable {
    let id: Int
    var name = ""
    var path: Geometry<LineStringM>
}

extension Delivery {
    static let start = Date(timeIntervalSince1970: 1_790_000_000)

    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "deliveries" (
                "id" INTEGER PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL DEFAULT ''
            )
            """
        )
        .execute(db)
        _ = try Delivery.addGeometryColumn(\.path).fetchOne(db)
        try Delivery.insert {
            Delivery(id: 1, name: "Bread for the center", path: Geometry(DeliveryTrack.positions))
        }
        .execute(db)
    }
}

// What a telephone would record in a bicycle: a position every 30 seconds.
enum DeliveryTrack {
    /// Each place, with the minutes to get there and the minutes that the bicycle is there.
    private static let legs: [(place: Coordinate, minutes: Double, stop: Double)] = [
        (Coordinate(latitude: 41.3870, longitude: 2.1700), 0, 0),
        (Coordinate(latitude: 41.3817, longitude: 2.1716), 3, 5),
        // A traffic light.
        (Coordinate(latitude: 41.3830, longitude: 2.1745), 2, 1),
        (Coordinate(latitude: 41.3840, longitude: 2.1762), 1, 3),
        (Coordinate(latitude: 41.3875, longitude: 2.1753), 2.5, 0),
        (Coordinate(latitude: 41.4036, longitude: 2.1744), 8, 4),
    ]

    static var positions: [MeasuredCoordinate] {
        var positions: [Coordinate] = []
        var previous = legs[0].place
        for leg in legs {
            let steps = Int(leg.minutes * 2)
            for step in 0..<steps {
                let part = Double(step) / Double(steps)
                positions.append(
                    Coordinate(
                        latitude: previous.latitude + (leg.place.latitude - previous.latitude) * part,
                        longitude: previous.longitude + (leg.place.longitude - previous.longitude) * part
                    )
                )
            }
            positions += Array(repeating: leg.place, count: Int(leg.stop * 2))
            previous = leg.place
        }
        positions.append(previous)
        return positions.enumerated().map { number, position in
            // Up to 4 meters wrong, each time to another side, but always the same in each installation.
            let recorded = position.destination(meters: Double(number * 7 % 5), bearing: Double(number * 137 % 360))
            return MeasuredCoordinate(recorded, date: Delivery.start + Double(number) * 30)
        }
    }
}

@Table
struct RecordedPosition: Equatable {
    let number: Int
    let time: Double?
    let location: Geometry<Point>?
}

@Table
struct TrackPiece: Identifiable, Equatable {
    /// The number of its first position.
    let id: Int
    let start: Double?
    let end: Double?
    let location: Geometry<Point>?
    let metersPerSecond: Double?
}

@Table
struct SlowPiece: Equatable {
    let id: TrackPiece.ID
    /// The same for all the pieces that go together.
    let stop: Int
    let start: Double?
    let end: Double?
    let location: Geometry<Point>?
}

@Table
struct Pause: Identifiable, Equatable {
    let id: TrackPiece.ID?
    let start: Double?
    let end: Double?
    let location: Geometry<Point>?

    var minutes: Double { ((end ?? 0) - (start ?? 0)) / 60 }
}

@Selection
struct PauseAtPlace: Identifiable, Equatable {
    let pause: Pause
    /// The closest place, if there is one near.
    let place: String?

    var id: Pause.ID { pause.id }
}

private enum Next: AliasName {}

extension RecordedPosition {
    // The SQL, where `position` is ST_PointN("deliveries"."path", 1), and `next` is
    // ST_PointN("deliveries"."path", ("recordedPositions"."number") + (1)):
    //
    // SELECT 1 AS "number", ST_M(position) AS "time", CastToXY(position) AS "location"
    // FROM "deliveries"
    // WHERE (("deliveries"."id") = (1))
    // UNION ALL
    // SELECT ("recordedPositions"."number") + (1) AS "number", ST_M(next) AS "time",
    //   CastToXY(next) AS "location"
    // FROM "recordedPositions"
    // JOIN "deliveries" ON ("deliveries"."id") = (1)
    // WHERE (("recordedPositions"."number") < (ST_NPoints("deliveries"."path")))
    static func all(of id: Delivery.ID) -> some PartialSelectStatement<RecordedPosition> {
        Delivery
            .where { $0.id.eq(id) }
            .select { columns(of: $0, number: #sql("1")) }
            .union(
                all: true,
                RecordedPosition
                    .join(Delivery.all) { $1.id.eq(id) }
                    .where { $0.number < $1.path.positionCount() }
                    .select { columns(of: $1, number: $0.number + 1) }
            )
    }

    private static func columns(
        of delivery: Delivery.TableColumns, number: some QueryExpression<Int>
    ) -> RecordedPosition.Columns {
        let position = delivery.path.position(number: number)
        return RecordedPosition.Columns(
            number: number,
            time: position.measure(),
            location: position.withoutMeasures().asGeometry()
        )
    }
}

extension TrackPiece {
    // The SQL:
    //
    // SELECT "recordedPositions"."number" AS "id", "recordedPositions"."time" AS "start",
    //   "nexts"."time" AS "end", "recordedPositions"."location" AS "location",
    //   ST_Distance("recordedPositions"."location", "nexts"."location", 1)
    //     / nullif("nexts"."time" - "recordedPositions"."time", 0) AS "metersPerSecond"
    // FROM "recordedPositions"
    // JOIN "recordedPositions" AS "nexts" ON ("nexts"."number") = (("recordedPositions"."number") + (1))
    static var betweenPositions: some PartialSelectStatement<TrackPiece> {
        RecordedPosition
            .join(RecordedPosition.as(Next.self).all) { $1.number.eq($0.number + 1) }
            .select { positions, nexts in
                TrackPiece.Columns(
                    id: positions.number,
                    start: positions.time,
                    end: nexts.time,
                    location: positions.location,
                    metersPerSecond: #sql(
                        """
                        \(positions.location.distance(to: nexts.location)) \
                        / nullif(\(nexts.time) - \(positions.time), 0)
                        """
                    )
                )
            }
    }

    // WITH "recordedPositions" AS (…), "trackPieces" AS (…)
    // SELECT … FROM "trackPieces" ORDER BY "trackPieces"."id"
    static func all(of id: Delivery.ID) -> some Statement<TrackPiece> {
        With {
            RecordedPosition.all(of: id)
            TrackPiece.betweenPositions
        } query: {
            TrackPiece.order(by: \.id)
        }
    }
}

extension SlowPiece {
    /// The speed of somebody who looks at the shop windows, in meters per second.
    static let speed = 0.5

    // The SQL:
    //
    // SELECT "trackPieces"."id" AS "id",
    //   "trackPieces"."id" - row_number() OVER (ORDER BY "trackPieces"."id") AS "stop",
    //   "trackPieces"."start" AS "start", "trackPieces"."end" AS "end",
    //   "trackPieces"."location" AS "location"
    // FROM "trackPieces"
    // WHERE (("trackPieces"."metersPerSecond") < (0.5))
    static var numbered: some PartialSelectStatement<SlowPiece> {
        TrackPiece
            .where { $0.metersPerSecond.lt(Double?(speed)) }
            .select {
                SlowPiece.Columns(
                    id: $0.id,
                    stop: #sql("\($0.id) - row_number() OVER (ORDER BY \($0.id))"),
                    start: $0.start,
                    end: $0.end,
                    location: $0.location
                )
            }
    }
}

extension Pause {
    // The SQL for two minutes:
    //
    // SELECT min("slowPieces"."id") AS "id", min("slowPieces"."start") AS "start",
    //   max("slowPieces"."end") AS "end",
    //   ST_Centroid(CastToMultiPoint(ST_Collect("slowPieces"."location"))) AS "location"
    // FROM "slowPieces"
    // GROUP BY "slowPieces"."stop"
    // HAVING (max("slowPieces"."end") - min("slowPieces"."start") >= 120.0)
    static func atLeast(minutes: Double) -> some PartialSelectStatement<Pause> {
        SlowPiece
            .group(by: \.stop)
            .having { #sql("\($0.end.max()) - \($0.start.min()) >= \(minutes * 60)") }
            .select {
                Pause.Columns(
                    id: $0.id.min(),
                    start: $0.start.min(),
                    end: $0.end.max(),
                    location: $0.location.collect().centroid().asGeometry()
                )
            }
    }
}

extension PauseAtPlace {
    // An aggregate cannot be inside of the search for the closest place, so the pauses have their own
    // table. The SQL:
    //
    // WITH "recordedPositions" AS (…), "trackPieces" AS (…), "slowPieces" AS (…), "pauses" AS (…)
    // SELECT "pauses"."id" AS "id", … , (
    //   SELECT "places"."name" FROM "places"
    //   WHERE ((ST_Distance("places"."location", "pauses"."location", 1)) < (100.0))
    //   ORDER BY ST_Distance("places"."location", "pauses"."location", 1)
    //   LIMIT 1
    // ) AS "place"
    // FROM "pauses"
    // ORDER BY "pauses"."id"
    static func all(of id: Delivery.ID, minutes: Double) -> some Statement<PauseAtPlace> {
        With {
            RecordedPosition.all(of: id)
            TrackPiece.betweenPositions
            SlowPiece.numbered
            Pause.atLeast(minutes: minutes)
        } query: {
            Pause
                .order(by: \.id)
                .select { pauses in
                    let place = Place
                        .where { $0.location.distance(to: pauses.location).lt(Double?(100)) }
                        .order { $0.location.distance(to: pauses.location) }
                        .limit(1)
                        .select(\.name)
                    return PauseAtPlace.Columns(pause: pauses, place: #sql("(\(place))"))
                }
        }
    }
}

struct DeliveryPauses: FetchKeyRequest {
    var id: Delivery.ID = 1
    var minutes = 2.0

    struct Value: Equatable, Sendable {
        var delivery: Delivery?
        var pieces: [TrackPiece] = []
        var pauses: [PauseAtPlace] = []
    }

    func fetch(_ db: Database) throws -> Value {
        try Value(
            delivery: Delivery.find(id).fetchOne(db),
            pieces: TrackPiece.all(of: id).fetchAll(db),
            pauses: PauseAtPlace.all(of: id, minutes: minutes).fetchAll(db)
        )
    }
}

struct PausesView: View {
    @State private var request = DeliveryPauses()
    @Fetch(DeliveryPauses()) private var value = DeliveryPauses.Value()

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("A stop has at least", selection: $request.minutes) {
                    ForEach([1.0, 2, 4], id: \.self) { minutes in
                        Text(minutes, format: .minutes)
                    }
                }
                Map(initialPosition: .region(.barcelona), interactionModes: []) {
                    MapGeometry(value.delivery?.path)
                        .stroke(.blue, lineWidth: 3)
                    ForEach(value.pauses) { row in
                        if let location = row.pause.location {
                            Annotation(row.place ?? "", coordinate: location) {
                                Image(systemName: "pause.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(.white, .red)
                            }
                        }
                    }
                }
                .mapRow()
            }
            Section("Stops") {
                ForEach(value.pauses) { row in
                    LabeledContent {
                        Text(row.pause.minutes, format: .minutes)
                    } label: {
                        Text(row.place ?? "On the way")
                        Text(date(row.pause.start), format: .dateTime.hour().minute())
                    }
                }
            }
            Section("Kilometers per hour") {
                Chart(value.pieces) { piece in
                    LineMark(
                        x: .value("Time", date(piece.start)),
                        y: .value("km/h", (piece.metersPerSecond ?? 0) * 3.6)
                    )
                    .interpolationMethod(.stepEnd)
                }
                .frame(height: .mapHeight / 2)
                .padding(.vertical)
                .focusableOnTV()
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Where did it stop?")
        .task(id: request) { await requestChanged() }
    }

    private func date(_ seconds: Double?) -> Date {
        Date(timeIntervalSince1970: seconds ?? 0)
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
        PausesView()
    }
}
