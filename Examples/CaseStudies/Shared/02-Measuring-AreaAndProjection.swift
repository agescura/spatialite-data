import Dependencies
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to measure areas, and how to store geometries in another \
    coordinate system.

    Use the picker to choose a district. The list shows its area measured in five ways. The first \
    four are in square meters and almost equal. The last one is in square degrees, which do not \
    tell you how big something is.

    To accomplish this, `area()` measures the boundary on the ellipsoid, the real shape of the Earth. \
    `transform(to:)` projects it to UTM, a flat map in meters, where the same area is a little \
    different. A second table stores the boundaries in ETRS89 / UTM zone 31N, the system of the \
    official maps: a `StoredReference` declares it, and `MetricReference` says that it is already in \
    meters, so `area()` can measure it as it is. `squareMeters` calculates the area in Swift, without \
    the database.
    """

enum ETRS89UTM31N: StoredReference, MetricReference {
    static let srid: SRID = 25831
}

@Table
struct ProjectedDistrict: Identifiable, Equatable {
    let id: District.ID
    var boundary: SpatialGeometry<SpatiaLiteQueries.Polygon, ETRS89UTM31N>
}

extension ProjectedDistrict {
    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "projectedDistricts" (
                "id" INTEGER PRIMARY KEY NOT NULL REFERENCES "districts"("id") ON DELETE CASCADE
            )
            """
        )
        .execute(db)
        _ = try ProjectedDistrict.addGeometryColumn(\.boundary).fetchOne(db)
        try ProjectedDistrict.copyDistricts.execute(db)
    }

    // The SQL:
    //
    // INSERT INTO "projectedDistricts" ("id", "boundary")
    // SELECT "districts"."id", ST_Transform("districts"."boundary", 25831)
    // FROM "districts"
    static var copyDistricts: InsertOf<ProjectedDistrict> {
        ProjectedDistrict.insert {
            ($0.id, $0.boundary)
        } select: {
            District.select { ($0.id, $0.boundary.transform(to: ETRS89UTM31N.self).asGeometry()) }
        }
    }
}

@Selection
struct DistrictArea: Identifiable, Equatable {
    let id: District.ID
    let name: String
    let boundary: Geometry<SpatiaLiteQueries.Polygon>
    let ellipsoid: Double?
    let projected: Double?
    let stored: Double?
    let degrees: Double
}

extension DistrictArea {
    var squareMeters: Double {
        Geometry<Surface>([boundary.coordinates]).squareMeters
    }
}

extension District {
    // The SQL, where 32631 is the UTM zone of Barcelona, and the text of the first area is a projection
    // that keeps the areas in the whole world:
    //
    // SELECT "districts"."id" AS "id", "districts"."name" AS "name",
    //   "districts"."boundary" AS "boundary",
    //   ST_Area(ST_Transform("districts"."boundary", 4326, NULL, 'EPSG:4326',
    //     '+proj=cea +ellps=WGS84 +units=m')) AS "ellipsoid",
    //   ST_Area(ST_Transform("districts"."boundary", 32631)) AS "projected",
    //   ST_Area("projectedDistricts"."boundary") AS "stored",
    //   ST_Area("districts"."boundary") AS "degrees"
    // FROM "districts"
    // JOIN "projectedDistricts" ON ("districts"."id") = ("projectedDistricts"."id")
    // ORDER BY "districts"."id"
    static var areas: some SelectStatement<DistrictArea, District, ProjectedDistrict> {
        let barcelona = Coordinate(latitude: 41.387, longitude: 2.17)
        return District
            .order(by: \.id)
            .join(ProjectedDistrict.all) { $0.id.eq($1.id) }
            .select { districts, projectedDistricts in
                DistrictArea.Columns(
                    id: districts.id,
                    name: districts.name,
                    boundary: districts.boundary,
                    ellipsoid: districts.boundary.area(),
                    projected: districts.boundary.transform(to: SRID.utm(around: barcelona)).area(),
                    stored: projectedDistricts.boundary.area(),
                    degrees: #sql("ST_Area(\(districts.boundary))")
                )
            }
    }
}

struct AreaAndProjectionView: View {
    @State private var districtID: District.ID = 1
    @FetchAll(District.areas) private var districts

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("District", selection: $districtID) {
                    ForEach(districts) { district in
                        Text(district.name)
                    }
                }
            }
            if let district = districts.first(where: { $0.id == districtID }) {
                Section("Area") {
                    if let ellipsoid = district.ellipsoid {
                        LabeledContent("On the ellipsoid", value: squareMeters(ellipsoid))
                    }
                    if let projected = district.projected {
                        LabeledContent("Projected to UTM", value: squareMeters(projected))
                    }
                    if let stored = district.stored {
                        LabeledContent("Stored in ETRS89", value: squareMeters(stored))
                    }
                    LabeledContent("In Swift", value: squareMeters(district.squareMeters))
                    LabeledContent("In degrees", value: squareDegrees(district.degrees))
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Areas")
    }

    private func squareMeters(_ area: Double) -> String {
        "\(area.formatted(.number.precision(.fractionLength(0)))) m²"
    }

    private func squareDegrees(_ area: Double) -> String {
        "\(area.formatted(.number.precision(.fractionLength(6)))) deg²"
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        AreaAndProjectionView()
    }
}
