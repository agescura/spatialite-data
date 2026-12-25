import Charts
import Dependencies
import Foundation
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to store the elevation and the time of each point of a hike in \
    the same line, and how to ask the database about both.

    Use the pickers to choose a hike and a time. The map shows where the person was, the chart how \
    high, and the list how much they had gone up and down until then.

    To accomplish this, the column stores a `LineStringZM`, and each of its points is an \
    `ElevatedMeasuredCoordinate`: a coordinate with its elevation, and a number that here is the \
    time in seconds. `point(atMeasure:)` calculates the position and the elevation between two \
    points. `portion(fromMeasure:toMeasure:)` gives the points that were recorded until then, and \
    `ascent()` and `descent()` add up what they go up and down.
    """

@Table
struct TimedHike: Identifiable, Equatable {
    let id: Int
    var name = ""
    var path: Geometry<LineStringZM>
}

extension TimedHike {
    static let start = 1_790_000_000.0

    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "timedHikes" (
                "id" INTEGER PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL DEFAULT ''
            )
            """
        )
        .execute(db)
        _ = try TimedHike.addGeometryColumn(\.path).fetchOne(db)
        try TimedHike.insert {
            TimedHike(
                id: 1,
                name: "Up to the castle",
                path: Geometry([
                    point(41.3711, 2.1519, elevation: 45, minutes: 0),
                    point(41.3685, 2.1535, elevation: 80, minutes: 8),
                    point(41.3670, 2.1560, elevation: 72, minutes: 13),
                    point(41.3641, 2.1580, elevation: 120, minutes: 22),
                    point(41.3636, 2.1662, elevation: 173, minutes: 38),
                ])
            )
            TimedHike(
                id: 2,
                name: "Down from the castle",
                path: Geometry([
                    point(41.3636, 2.1662, elevation: 173, minutes: 10),
                    // A telephone is never exactly on the way.
                    point(41.36415, 2.15805, elevation: 120, minutes: 20),
                    point(41.36705, 2.15605, elevation: 72, minutes: 26),
                    point(41.3685, 2.1535, elevation: 80, minutes: 30),
                    point(41.3711, 2.1519, elevation: 45, minutes: 35),
                ])
            )
        }
        .execute(db)
    }

    private static func point(
        _ latitude: Double, _ longitude: Double, elevation: Double, minutes: Double
    ) -> ElevatedMeasuredCoordinate {
        ElevatedMeasuredCoordinate(
            Coordinate(latitude: latitude, longitude: longitude),
            elevation: elevation,
            measure: start + minutes * 60
        )
    }
}

@Selection
struct HikeMoment: Equatable {
    let start: Geometry<PointZM>
    /// It is `nil` before the hike and after it.
    let position: Geometry<PointZM>?
    /// It is `nil` until the second point.
    let done: Geometry<CurvesZM>?
    let ascent: Double?
    let descent: Double?
}

extension HikeMoment {
    private var recorded: [ElevatedMeasuredCoordinate] {
        done?.coordinates.flatMap(\.self) ?? [start.coordinates]
    }

    /// The recorded points, and the last piece until the position.
    var line: [ElevatedMeasuredCoordinate] {
        recorded + [position?.coordinates].compactMap(\.self)
    }

    // The query adds up the recorded points, so the last piece is missing.
    private var lastClimb: Double {
        guard let last = recorded.last, let position else { return 0 }
        return position.coordinates.elevation - last.elevation
    }

    var metersUp: Double { (ascent ?? 0) + Swift.max(lastClimb, 0) }
    var metersDown: Double { (descent ?? 0) + Swift.max(-lastClimb, 0) }
}

extension TimedHike {
    // The SQL, where `start` and `time` are the number of seconds, `path` is "timedHikes"."path", and
    // `done` is ST_CollectionExtract(ST_LocateBetween(path, start, time), 2):
    //
    // SELECT ST_StartPoint(path) AS "start", CASE WHEN time BETWEEN ST_MinM(path) AND ST_MaxM(path)
    //     THEN ST_TrajectoryInterpolatePoint(path, time) END AS "position",
    //   done AS "done", ascent AS "ascent", descent AS "descent"
    // FROM "timedHikes"
    // WHERE (("timedHikes"."id") = (1))
    //
    // `ascent` and `descent` add up the UphillHeight and the DownhillHeight of each part of `done`.
    static func moment(id: TimedHike.ID, time: Double) -> Select<HikeMoment, TimedHike, ()> {
        TimedHike
            .where { $0.id.eq(id) }
            .select {
                let done = $0.path.portion(fromMeasure: start, toMeasure: time)
                return HikeMoment.Columns(
                    start: $0.path.startPoint().asGeometry(),
                    position: $0.path.point(atMeasure: time).asGeometry(),
                    done: done.asGeometry(),
                    ascent: done.ascent(),
                    descent: done.descent()
                )
            }
    }
}

struct HikeAtATime: FetchKeyRequest {
    struct Value: Equatable, Sendable {
        var hike: TimedHike?
        var moment: HikeMoment?
    }

    var hikeID: TimedHike.ID = 1
    var minutes = 18.0

    func fetch(_ db: Database) throws -> Value {
        try Value(
            hike: TimedHike.find(hikeID).fetchOne(db),
            moment: TimedHike.moment(id: hikeID, time: TimedHike.start + minutes * 60).fetchOne(db)
        )
    }
}

struct TimedHikeView: View {
    @State private var request = HikeAtATime()
    @FetchAll(TimedHike.order(by: \.id)) private var hikes
    @Fetch private var value = HikeAtATime.Value()

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Hike", selection: $request.hikeID) {
                    ForEach(hikes) { hike in
                        Text(hike.name)
                    }
                }
                Picker("Time", selection: $request.minutes) {
                    ForEach([0.0, 4, 10, 18, 25, 35], id: \.self) { minutes in
                        Text(time(TimedHike.start + minutes * 60))
                    }
                }
                map
            }
            if let moment = value.moment, let position = moment.position?.coordinates {
                Section("At \(time(position.measure))") {
                    LabeledContent("Elevation", value: meters(position.elevation))
                    LabeledContent("Up until then", value: meters(moment.metersUp))
                    LabeledContent("Down until then", value: meters(moment.metersDown))
                }
            } else {
                Section {
                    Text("Nobody was on the way")
                        .foregroundStyle(.secondary)
                }
            }
            if let hike = value.hike {
                Section("Elevation") {
                    chart(of: hike)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Where and how high")
        .task(id: request) { await requestChanged() }
    }

    private var map: some View {
        Map(initialPosition: .region(.montjuic), interactionModes: []) {
            if let path = value.hike?.path {
                MapPolyline(path)
                    .stroke(.gray.opacity(0.6), lineWidth: 5)
            }
            if let moment = value.moment, let position = moment.position?.coordinates {
                MapPolyline(coordinates: moment.line.map { CLLocationCoordinate2D($0.coordinate) })
                    .stroke(.blue, lineWidth: 5)
                Annotation("", coordinate: CLLocationCoordinate2D(position.coordinate)) {
                    Image(systemName: "figure.hiking.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.white, .blue)
                }
            }
        }
        .frame(height: .mapHeight)
        .listRowInsets(EdgeInsets())
    }

    private func chart(of hike: TimedHike) -> some View {
        Chart {
            ForEach(hike.path.coordinates, id: \.measure) { point in
                LineMark(
                    x: .value("Time", Date(timeIntervalSince1970: point.measure)),
                    y: .value("Elevation", point.elevation)
                )
                .foregroundStyle(.gray)
            }
            if let position = value.moment?.position?.coordinates {
                PointMark(
                    x: .value("Time", Date(timeIntervalSince1970: position.measure)),
                    y: .value("Elevation", position.elevation)
                )
                .symbolSize(120)
                .foregroundStyle(.blue)
            }
        }
        .frame(height: .mapHeight / 2)
        .padding(.vertical)
        #if os(tvOS)
            .focusable()
        #endif
    }

    private func time(_ seconds: Double) -> String {
        Date(timeIntervalSince1970: seconds).formatted(date: .omitted, time: .shortened)
    }

    private func meters(_ length: Double) -> String {
        "\(length.formatted(.number.precision(.fractionLength(0)))) m"
    }

    private func requestChanged() async {
        await withErrorReporting {
            _ = try await $value.load(request, animation: .default)
        }
    }
}

extension MKCoordinateRegion {
    static let montjuic = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 41.3674, longitude: 2.1590),
        span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.018)
    )
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        TimedHikeView()
    }
}
