import Charts
import Dependencies
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to store routes with elevation, and how to draw their \
    profile.

    Use the picker to choose a hike. The chart shows the elevation along the way, and the list \
    how much you go up and down. The hike to El Carmel has two parts, because the recording was \
    paused: what happens during the pause does not count.

    To accomplish this, the column stores a `MultiLineStringZ`, and each of its points is an \
    `ElevatedCoordinate`. A `LineStringZ` is the same with only one line. The query projects the \
    hike to a system in meters, which does not change the elevation. That way the distance \
    between two points is a subtraction, and Swift can add up the profile.
    """

@Table
struct Hike: Identifiable, Equatable {
    let id: Int
    var name = ""
    var path: Geometry<MultiLineStringZ>
}

extension Hike {
    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "hikes" (
                "id" INTEGER PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL DEFAULT ''
            )
            """
        )
        .execute(db)
        _ = try Hike.addGeometryColumn(\.path).fetchOne(db)
        try Hike.insert {
            Hike(
                id: 1,
                name: "El Carmel",
                path: Geometry([
                    [
                        point(41.4136, 2.1527, elevation: 120),
                        point(41.4141, 2.1520, elevation: 135),
                        point(41.4131, 2.1487, elevation: 182),
                    ],
                    [
                        point(41.4150, 2.1500, elevation: 160),
                        point(41.4162, 2.1530, elevation: 150),
                        point(41.4180, 2.1560, elevation: 190),
                        point(41.4192, 2.1620, elevation: 262),
                    ],
                ])
            )
            Hike(
                id: 2,
                name: "Montjuïc",
                path: Geometry([
                    [
                        point(41.3711, 2.1519, elevation: 45),
                        point(41.3685, 2.1535, elevation: 80),
                        point(41.3641, 2.1580, elevation: 120),
                        point(41.3636, 2.1662, elevation: 173),
                        point(41.3690, 2.1700, elevation: 90),
                        point(41.3737, 2.1735, elevation: 15),
                    ]
                ])
            )
        }
        .execute(db)
    }

    private static func point(
        _ latitude: Double,
        _ longitude: Double,
        elevation: Double
    ) -> ElevatedCoordinate {
        ElevatedCoordinate(Coordinate(latitude: latitude, longitude: longitude), elevation: elevation)
    }

    // The SQL for the first hike:
    //
    // SELECT ST_Transform("hikes"."path", 25831)
    // FROM "hikes"
    // WHERE (("hikes"."id") = (1))
    static func projectedPath(
        id: Hike.ID
    ) -> Select<SpatialGeometry<MultiLineStringZ, ETRS89UTM31N>, Hike, ()> {
        Hike
            .where { $0.id.eq(id) }
            .select {
                #sql(
                    "ST_Transform(\($0.path), \(raw: ETRS89UTM31N.srid.rawValue))",
                    as: SpatialGeometry<MultiLineStringZ, ETRS89UTM31N>.self
                )
            }
    }
}

struct ElevationProfile: Equatable {
    struct Sample: Equatable, Identifiable {
        let id: Int
        var part: Int
        var meters: Double
        var elevation: Double
    }

    var samples: [Sample] = []
    var ascent = 0.0
    var descent = 0.0

    var meters: Double { samples.last?.meters ?? 0 }
    var highest: Double { samples.map(\.elevation).max() ?? 0 }

    init(_ path: SpatialGeometry<MultiLineStringZ, ETRS89UTM31N>) {
        var meters = 0.0
        for (part, line) in path.coordinates.enumerated() {
            var previous: ElevatedCoordinate?
            for point in line {
                if let previous {
                    // In a system in meters, the longitude is the easting and the latitude the northing.
                    meters += hypot(
                        point.coordinate.longitude - previous.coordinate.longitude,
                        point.coordinate.latitude - previous.coordinate.latitude
                    )
                    let climb = point.elevation - previous.elevation
                    ascent += max(climb, 0)
                    descent += max(-climb, 0)
                }
                samples.append(
                    Sample(id: samples.count, part: part, meters: meters, elevation: point.elevation)
                )
                previous = point
            }
        }
    }
}

struct ElevationView: View {
    @State private var hikeID: Hike.ID = 1
    @FetchAll(Hike.order(by: \.id)) private var hikes
    @FetchOne private var path: SpatialGeometry<MultiLineStringZ, ETRS89UTM31N>?

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Hike", selection: $hikeID) {
                    ForEach(hikes) { hike in
                        Text(hike.name)
                    }
                }
            }
            if let path {
                let profile = ElevationProfile(path)
                Section("Profile") {
                    LabeledContent("Distance", value: meters(profile.meters))
                    LabeledContent("Up", value: meters(profile.ascent))
                    LabeledContent("Down", value: meters(profile.descent))
                    LabeledContent("Highest point", value: meters(profile.highest))
                    Chart(profile.samples) { sample in
                        LineMark(
                            x: .value("Distance", sample.meters),
                            y: .value("Elevation", sample.elevation),
                            series: .value("Part", sample.part)
                        )
                        PointMark(
                            x: .value("Distance", sample.meters),
                            y: .value("Elevation", sample.elevation)
                        )
                    }
                    .frame(height: .mapHeight)
                    .padding(.vertical)
                    #if os(tvOS)
                        .focusable()
                    #endif
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Elevation")
        .task(id: hikeID) { await hikeChanged() }
    }

    private func meters(_ length: Double) -> String {
        "\(length.formatted(.number.precision(.fractionLength(0)))) m"
    }

    private func hikeChanged() async {
        await withErrorReporting {
            _ = try await $path.load(Hike.projectedPath(id: hikeID), animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        ElevationView()
    }
}
