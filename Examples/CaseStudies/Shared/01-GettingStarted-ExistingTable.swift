import Dependencies
import MapKit
import SpatiaLiteData
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to add geometries to a table that already has the latitude and \
    the longitude in two columns.

    Use the picker to choose a center, and the last list shows the cafés that are less than one \
    kilometer away. Nobody knows where two of the cafés are: their latitude and longitude are 0, \
    which is a place in the ocean near Africa. The map shows them in their district, with a question \
    mark, and the search does not find them.

    To accomplish this, a migration adds the geometry column, `make(latitude:longitude:)` fills it \
    from the two numbers of each row, and `createSpatialIndex(_:)` prepares it for the searches. The \
    cafés with zeros have no geometry, so `isInSpatialIndex()` is false. `ifNull(_:)` shows them at \
    the `pointOnSurface()` of their district, which is always inside it.
    """

@Table
struct Cafe: Identifiable, Equatable {
    let id: Int
    var name = ""
    var districtID: District.ID
    var latitude = 0.0
    var longitude = 0.0
    var location: Geometry<SpatiaLiteQueries.Point>?
}

extension Cafe {
    /// The table of an app that did not use SpatiaLite.
    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "cafes" (
                "id" INTEGER PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL DEFAULT '',
                "districtID" INTEGER NOT NULL REFERENCES "districts"("id") ON DELETE CASCADE,
                "latitude" REAL NOT NULL DEFAULT 0,
                "longitude" REAL NOT NULL DEFAULT 0
            )
            """
        )
        .execute(db)
        try Cafe.insert {
            ($0.id, $0.name, $0.districtID, $0.latitude, $0.longitude)
        } values: {
            (1, "Cafè de la Plaça", 1, 41.3862, 2.1722)
            (2, "Cafè del Mercat", 1, 41.3822, 2.1709)
            (3, "Cafè de la Universitat", 2, 41.3866, 2.1645)
            (4, "Cafè del Passeig", 2, 41.3900, 2.1600)
            (5, "Cafè de la Vila", 3, 0, 0)
            (6, "Cafè dels Jardins", 2, 0, 0)
        }
        .execute(db)
    }

    /// The migration that adds the geometries.
    static func addLocations(_ db: Database) throws {
        _ = try Cafe.addGeometryColumn(\.location).fetchOne(db)
        try Cafe.makeLocations.execute(db)
        _ = try Cafe.createSpatialIndex(\.location).fetchOne(db)
    }

    // The SQL:
    //
    // UPDATE "cafes"
    // SET "location" = MakePoint("cafes"."longitude", "cafes"."latitude", 4326)
    // WHERE ((("cafes"."latitude") <> (0.0)) OR (("cafes"."longitude") <> (0.0)))
    static var makeLocations: UpdateOf<Cafe> {
        Cafe
            .where { $0.latitude.neq(0) || $0.longitude.neq(0) }
            .update {
                let point = Geometry<SpatiaLiteQueries.Point>.make(latitude: $0.latitude, longitude: $0.longitude)
                // The column can be empty, and a point that is made never is.
                $0.location = #sql("\(point)")
            }
    }
}

@Selection
struct CafeOnTheMap: Identifiable, Equatable {
    let id: Cafe.ID
    let name: String
    let district: String
    let position: Geometry<SpatiaLiteQueries.Point>?
    let isInTheIndex: Bool
}

extension Cafe {
    // The SQL:
    //
    // SELECT "cafes"."id" AS "id", "cafes"."name" AS "name", "districts"."name" AS "district",
    //   COALESCE("cafes"."location", ST_PointOnSurface("districts"."boundary")) AS "position",
    //   ("cafes"."rowid" IN (SELECT "pkid" FROM "idx_cafes_location")
    //     AND "cafes"."rowid" IS NOT NULL) AS "isInTheIndex"
    // FROM "cafes"
    // JOIN "districts" ON ("cafes"."districtID") = ("districts"."id")
    // ORDER BY "cafes"."id"
    static var onTheMap: some SelectStatement<CafeOnTheMap, Cafe, District> {
        Cafe
            .order(by: \.id)
            .join(District.all) { $0.districtID.eq($1.id) }
            .select { cafes, districts in
                CafeOnTheMap.Columns(
                    id: cafes.id,
                    name: cafes.name,
                    district: districts.name,
                    position: cafes.location.ifNull(districts.boundary.pointOnSurface()).asGeometry(),
                    isInTheIndex: cafes.location.isInSpatialIndex()
                )
            }
    }

    static func near(_ center: Coordinate) -> SelectOf<Cafe> {
        Cafe
            .where { $0.location.isWithin(meters: 1_000, of: center) }
            .order(by: \.name)
    }
}

struct ExistingTableView: View {
    @State private var center = Center.catalunya
    @FetchAll(Cafe.onTheMap) private var cafes
    @FetchAll(Cafe.none) private var found: [Cafe]

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Map(initialPosition: .region(.barcelona), interactionModes: []) {
                    ForEach(cafes) { cafe in
                        if let position = cafe.position {
                            Annotation("", coordinate: CLLocationCoordinate2D(position.coordinates)) {
                                Image(systemName: cafe.isInTheIndex ? "cup.and.saucer.fill" : "questionmark")
                                    .font(.caption)
                                    .foregroundStyle(.white)
                                    .frame(width: 24, height: 24)
                                    .background(cafe.isInTheIndex ? .brown : .gray, in: .circle)
                            }
                        }
                    }
                }
                .frame(height: .mapHeight)
                .listRowInsets(EdgeInsets())
            }
            Section("Cafés") {
                ForEach(cafes) { cafe in
                    LabeledContent(
                        cafe.name,
                        value: cafe.isInTheIndex ? cafe.district : "Somewhere in \(cafe.district)"
                    )
                }
            }
            Section("Less than 1 km away") {
                Picker("Center", selection: $center) {
                    ForEach(Center.allCases, id: \.self) { center in
                        Text(center.rawValue)
                    }
                }
                if found.isEmpty {
                    Text("None")
                        .foregroundStyle(.secondary)
                }
                ForEach(found) { cafe in
                    Text(cafe.name)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Latitude and longitude")
        .task(id: center) { await centerChanged() }
    }

    private func centerChanged() async {
        await withErrorReporting {
            _ = try await $found.load(Cafe.near(center.coordinate), animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        ExistingTableView()
    }
}
