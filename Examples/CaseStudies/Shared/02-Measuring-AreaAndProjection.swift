import Dependencies
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to measure areas, and how to store geometries in another \
    coordinate system.

    Use the picker to choose a district. The list shows its area measured in four ways. The first \
    three are in square meters and almost equal. The last one is in square degrees, which do not \
    tell you how big something is.

    To accomplish this, `transform(to:)` projects the boundary to UTM, a flat map in meters, and \
    `area()` measures it there. A second table stores the boundaries in ETRS89 / UTM zone 31N, the \
    system of the official maps, which is already in meters: a `StoredReference` declares it. \
    `squareMeters` calculates the area in Swift, without the database.
    """

enum ETRS89UTM31N: StoredReference {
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
            District.select {
                (
                    $0.id,
                    #sql(
                        "ST_Transform(\($0.boundary), \(raw: ETRS89UTM31N.srid.rawValue))",
                        as: SpatialGeometry<SpatiaLiteQueries.Polygon, ETRS89UTM31N>.self
                    )
                )
            }
        }
    }
}

@Selection
struct DistrictArea: Identifiable, Equatable {
    let id: District.ID
    let name: String
    let boundary: Geometry<SpatiaLiteQueries.Polygon>
    let projected: Double?
    let stored: Double
    let degrees: Double
}

extension DistrictArea {
    var squareMeters: Double {
        Geometry<Surface>([boundary.coordinates]).squareMeters
    }
}

extension District {
    // The SQL, where 32631 is the UTM zone of Barcelona:
    //
    // SELECT "districts"."id" AS "id", "districts"."name" AS "name",
    //   "districts"."boundary" AS "boundary",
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
                    projected: districts.boundary.transform(to: SRID.utm(around: barcelona)).area(),
                    stored: #sql("ST_Area(\(projectedDistricts.boundary))"),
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
                    if let projected = district.projected {
                        LabeledContent("Projected to UTM", value: squareMeters(projected))
                    }
                    LabeledContent("Stored in ETRS89", value: squareMeters(district.stored))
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
