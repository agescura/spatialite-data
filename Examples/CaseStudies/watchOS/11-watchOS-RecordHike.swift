import Dependencies
import Foundation
import IssueReporting
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to record a hike with its elevation, and to keep only the \
    points that matter.

    Tap Record and walk, or simulate a hike. The screen shows how high you are and how much you \
    have gone up. Tap Stop, and the hike appears in the list, with the points before and after \
    saving it. The watch keeps recording when you lower the wrist.

    To accomplish this, the column stores a `LineStringZ`, with an `ElevatedCoordinate` for each \
    position. The elevation comes from `CMAltimeter`, or from the location if there is no altimeter. \
    The two can differ by many meters. If the altimeter starts after the first positions, those \
    points move up or down to meet it, so the change does not count as a climb.

    The hike is simplified as it is saved, with a tolerance of 5 meters. That looks at the map and \
    not at the elevation, so a hill in the middle of a straight road disappears. This is why the \
    climb is added up before, and saved in its own column.
    """

@Table
struct RecordedHike: Identifiable, Equatable {
    let id: Int
    var ascent = 0.0
    var recordedPointsCount = 0
    var path: Geometry<LineStringZ>
}

extension RecordedHike {
    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "recordedHikes" (
                "id" INTEGER PRIMARY KEY NOT NULL,
                "ascent" REAL NOT NULL DEFAULT 0,
                "recordedPointsCount" INTEGER NOT NULL DEFAULT 0
            )
            """
        )
        .execute(db)
        _ = try RecordedHike.addGeometryColumn(\.path).fetchOne(db)
    }

    // The SQL, where `path` is the recorded line and the tolerance is 5 meters written in degrees:
    //
    // INSERT INTO "recordedHikes"
    // ("ascent", "recordedPointsCount", "path")
    // VALUES
    // (60.0, 4, ST_SimplifyPreserveTopology(path, 4.5e-05))
    static func save(_ points: [ElevatedCoordinate]) -> InsertOf<RecordedHike> {
        RecordedHike.insert {
            ($0.ascent, $0.recordedPointsCount, $0.path)
        } values: {
            (
                points.ascent,
                points.count,
                #sql(
                    "ST_SimplifyPreserveTopology(\(Geometry<LineStringZ>(points)), \(0.000_045))",
                    as: Geometry<LineStringZ>.self
                )
            )
        }
    }
}

@Selection
struct SavedHike: Identifiable, Equatable {
    let id: Int
    let ascent: Double
    let length: Double
    let recordedPointsCount: Int
    let savedPointsCount: Int
}

extension RecordedHike {
    // The SQL:
    //
    // SELECT "recordedHikes"."id" AS "id", "recordedHikes"."ascent" AS "ascent",
    //   ST_Length("recordedHikes"."path", 1) AS "length",
    //   "recordedHikes"."recordedPointsCount" AS "recordedPointsCount",
    //   ST_NPoints("recordedHikes"."path") AS "savedPointsCount"
    // FROM "recordedHikes"
    // ORDER BY "recordedHikes"."id" DESC
    static var saved: Select<SavedHike, RecordedHike, ()> {
        RecordedHike
            .order { $0.id.desc() }
            .select {
                SavedHike.Columns(
                    id: $0.id,
                    ascent: $0.ascent,
                    length: #sql("ST_Length(\($0.path), 1)"),
                    recordedPointsCount: $0.recordedPointsCount,
                    savedPointsCount: #sql("ST_NPoints(\($0.path))")
                )
            }
    }
}

extension [ElevatedCoordinate] {
    /// How many meters the hike goes up. What it goes down does not count.
    var ascent: Double {
        zip(self, dropFirst()).reduce(0) { ascent, points in
            ascent + Swift.max(points.1.elevation - points.0.elevation, 0)
        }
    }
}

@Observable
final class RecordHikeModel {
    private(set) var isRecording = false
    var isSimulated = false
    private(set) var points: [ElevatedCoordinate] = []
    private(set) var isDenied = false

    @ObservationIgnored @FetchAll(RecordedHike.saved, animation: .default) var hikes
    @ObservationIgnored @Dependency(\.defaultDatabase) private var database
    @ObservationIgnored @Dependency(LocationClient.self) private var location
    @ObservationIgnored @Dependency(AltimeterClient.self) private var altimeter
    @ObservationIgnored private var elevation: Double?

    func recordButtonTapped() {
        if isRecording {
            stop()
        } else {
            points = []
            elevation = nil
            isDenied = false
            isRecording = true
        }
    }

    func recordingChanged() async {
        guard isRecording else { return }
        if isSimulated {
            await followPosition(with: .simulated(.hike))
        } else {
            async let elevations: Void = followElevation()
            async let positions: Void = followPosition(with: location)
            _ = await (elevations, positions)
        }
    }

    private func followElevation() async {
        // A hike that has stopped is already saved, and its points do not move any more.
        for await elevation in altimeter.elevations() where isRecording {
            if self.elevation == nil {
                movePoints(to: elevation)
            }
            self.elevation = elevation
        }
    }

    /// The points before the first reading of the altimeter have the elevation of the location. When
    /// they all move the same distance, they climb the same, and the change of source adds nothing.
    private func movePoints(to elevation: Double) {
        guard let last = points.last else { return }
        let distance = elevation - last.elevation
        points = points.map { ElevatedCoordinate($0.coordinate, elevation: $0.elevation + distance) }
    }

    private func followPosition(with location: LocationClient) async {
        do {
            for try await position in location.positions(true) where position.accuracy <= 30 {
                points.append(
                    ElevatedCoordinate(position.coordinate, elevation: elevation ?? position.altitude)
                )
            }
            try Task.checkCancellation()
        } catch is CancellationError {
            return
        } catch LocationError.denied {
            isDenied = true
        } catch {
            reportIssue(error)
        }
        stop()
    }

    private func stop() {
        guard isRecording else { return }
        isRecording = false
        // A line needs two points.
        guard points.count > 1 else { return }
        withErrorReporting {
            try database.write { db in
                try RecordedHike.save(points).execute(db)
            }
        }
    }
}

struct RecordHikeView: View {
    @State private var model = RecordHikeModel()

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Button(
                    model.isRecording ? "Stop" : "Record",
                    systemImage: model.isRecording ? "stop.fill" : "record.circle"
                ) {
                    model.recordButtonTapped()
                }
                Toggle("Simulate a hike", isOn: $model.isSimulated)
                    .disabled(model.isRecording)
                if model.isRecording {
                    LabeledContent("Elevation", value: meters(model.points.last?.elevation ?? 0))
                    LabeledContent("Up", value: meters(model.points.ascent))
                }
            } footer: {
                if model.isDenied {
                    Text("Allow the location in Settings, or simulate a hike.")
                }
            }
            ForEach(model.hikes) { hike in
                Section("Hike \(hike.id)") {
                    LabeledContent("Length", value: meters(hike.length))
                    LabeledContent("Up", value: meters(hike.ascent))
                    LabeledContent(
                        "Points",
                        value: "\(hike.recordedPointsCount) → \(hike.savedPointsCount)"
                    )
                }
            }
        }
        .navigationTitle("Record a hike")
        .task(id: model.isRecording) { await model.recordingChanged() }
    }

    private func meters(_ value: Double) -> String {
        "\(Int(value.rounded())) m"
    }
}

extension [Position] {
    /// From Park Güell to El Carmel, over a small hill.
    fileprivate static var hike: [Position] {
        let path = [
            Coordinate(latitude: 41.4136, longitude: 2.1527),
            Coordinate(latitude: 41.4150, longitude: 2.1500),
            Coordinate(latitude: 41.4180, longitude: 2.1560),
        ]
        let elevations = [120.0, 182, 150, 190, 262]
        let coordinates = path.divided(into: 20)
        return coordinates.enumerated().map { index, coordinate in
            let progress = Double(index) / Double(coordinates.count - 1) * Double(elevations.count - 1)
            let start = Swift.min(Int(progress), elevations.count - 2)
            let rise = elevations[start + 1] - elevations[start]
            return Position(
                coordinate: coordinate,
                altitude: elevations[start] + rise * (progress - Double(start))
            )
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        RecordHikeView()
    }
}
