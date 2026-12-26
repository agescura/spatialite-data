import Dependencies
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to store geometries in a table and read them back.

    Use the picker to choose a place and the button to save it. The list shows the coordinates that \
    are in the table, the last saved first, and it updates itself every time the table changes.

    To accomplish this, `addGeometryColumn` adds the column to the table, and `createSpatialIndex` \
    prepares it for fast searches. Both throw an error if they cannot do it. A `Geometry` is then \
    inserted and fetched like any other value, so `@FetchAll` can observe it.
    """

@Table
struct SavedPlace: Identifiable, Equatable {
    let id: Int
    var name = ""
    var location: Geometry<SpatiaLiteQueries.Point>
}

extension SavedPlace {
    // The SQL that adds the column and its index. They give 0 if there is nothing to do:
    //
    // SELECT CASE WHEN EXISTS (
    //   SELECT 1 FROM "geometry_columns"
    //   WHERE "f_table_name" = lower('savedPlaces') AND "f_geometry_column" = lower('location')
    //   AND "srid" = 4326 AND "geometry_type" = 1
    // ) THEN 0
    // WHEN AddGeometryColumn('savedPlaces', 'location', 4326, 'POINT', 'XY') = 1 THEN 1
    // END, 'AddGeometryColumn', 'savedPlaces', 'location'
    //
    // SELECT CASE WHEN EXISTS (
    //   SELECT 1 FROM "geometry_columns"
    //   WHERE "f_table_name" = lower('savedPlaces') AND "f_geometry_column" = lower('location')
    //   AND "spatial_index_enabled" = 1
    // ) THEN 0
    // WHEN CreateSpatialIndex('savedPlaces', 'location') = 1 THEN 1
    // END, 'CreateSpatialIndex', 'savedPlaces', 'location'
    static func createTable(_ db: Database) throws {
        try #sql(
            """
            CREATE TABLE "savedPlaces" (
                "id" INTEGER PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL DEFAULT ''
            )
            """
        )
        .execute(db)
        _ = try SavedPlace.addGeometryColumn(\.location).fetchOne(db)
        _ = try SavedPlace.createSpatialIndex(\.location).fetchOne(db)
    }

    // The SQL for Park Güell:
    //
    // INSERT INTO "savedPlaces" ("id", "name", "location")
    // VALUES (NULL, 'Park Güell', MakePoint(2.1527, 41.4145, 4326))
    static func save(_ landmark: Landmark) -> InsertOf<SavedPlace> {
        SavedPlace.insert {
            SavedPlace.Draft(name: landmark.rawValue, location: Geometry(landmark.coordinate))
        }
    }
}

struct GeometryColumnsView: View {
    @Dependency(\.defaultDatabase) private var database
    @State private var landmark = Landmark.parkGuell
    @FetchAll(SavedPlace.order { $0.id.desc() }, animation: .default) private var places

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("Place", selection: $landmark) {
                    ForEach(Landmark.allCases, id: \.self) { landmark in
                        Text(landmark.rawValue)
                    }
                }
                Button("Save") { saveButtonTapped() }
            }
            if !places.isEmpty {
                Section("Saved places") {
                    ForEach(places) { place in
                        LabeledContent(place.name, value: place.location.coordinates.text)
                    }
                    Button("Delete all", role: .destructive) { deleteAllButtonTapped() }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Geometries")
    }

    private func saveButtonTapped() {
        withErrorReporting {
            try database.write { db in
                try SavedPlace.save(landmark).execute(db)
            }
        }
    }

    private func deleteAllButtonTapped() {
        withErrorReporting {
            try database.write { db in
                try SavedPlace.delete().execute(db)
            }
        }
    }
}

enum Landmark: String, CaseIterable {
    case parkGuell = "Park Güell"
    case tibidabo = "Tibidabo"
    case montjuic = "Montjuïc"

    var coordinate: Coordinate {
        switch self {
        case .parkGuell: Coordinate(latitude: 41.4145, longitude: 2.1527)
        case .tibidabo: Coordinate(latitude: 41.4225, longitude: 2.1187)
        case .montjuic: Coordinate(latitude: 41.3634, longitude: 2.1660)
        }
    }
}

extension Coordinate {
    fileprivate var text: String {
        "\(latitude), \(longitude)"
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        GeometryColumnsView()
    }
}
