import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct GeometryColumnsTests {
    @Test(arguments: Landmark.allCases)
    func readsWhatItSaves(landmark: Landmark) throws {
        try withDatabaseWriter { database in
            try database.write { db in
                try SavedPlace.save(landmark).execute(db)
            }
            let places = try database.read { db in
                try SavedPlace.all.fetchAll(db)
            }
            #expect(
                places == [
                    SavedPlace(id: 1, name: landmark.rawValue, location: Geometry(landmark.coordinate))
                ]
            )
        }
    }

    // The limit is only for an update that never arrives. The time also counts while the test waits for
    // the main actor, which the other tests use too, so it can be the one of all of them.
    @Test(.timeLimit(.minutes(10)))
    func fetchAllUpdatesItself() async throws {
        try await withDatabaseWriter { database in
            @FetchAll(SavedPlace.order { $0.id.desc() }) var places
            try await $places.load()
            #expect(places.isEmpty)

            try await database.write { db in
                try SavedPlace.save(.parkGuell).execute(db)
                try SavedPlace.save(.tibidabo).execute(db)
            }
            while places.count < 2 {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(places.map(\.name) == ["Tibidabo", "Park Güell"])

            try await database.write { db in
                try SavedPlace.delete().execute(db)
            }
            while !places.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(places.isEmpty)
        }
    }

    @Test func searchesWithTheSpatialIndex() throws {
        try withDatabaseWriter { database in
            try database.write { db in
                for landmark in Landmark.allCases {
                    try SavedPlace.save(landmark).execute(db)
                }
            }
            let names = try database.read { db in
                try SavedPlace
                    .where { $0.location.isWithin(meters: 100, of: Landmark.tibidabo.coordinate) }
                    .select(\.name)
                    .fetchAll(db)
            }
            #expect(names == ["Tibidabo"])
        }
    }

    @Test func generatesTheSQLInTheComments() {
        #expect(
            SavedPlace.addGeometryColumn(\.location).query.debugDescription == """
                SELECT CASE WHEN EXISTS (\
                SELECT 1 FROM "geometry_columns" \
                WHERE "f_table_name" = lower('savedPlaces') AND "f_geometry_column" = lower('location') \
                AND "srid" = 4326 AND "geometry_type" = 1\
                ) THEN 0 \
                WHEN AddGeometryColumn('savedPlaces', 'location', 4326, 'POINT', 'XY') = 1 THEN 1 \
                END, 'AddGeometryColumn', 'savedPlaces', 'location'
                """
        )
        #expect(
            SavedPlace.createSpatialIndex(\.location).query.debugDescription == """
                SELECT CASE WHEN EXISTS (\
                SELECT 1 FROM "geometry_columns" \
                WHERE "f_table_name" = lower('savedPlaces') AND "f_geometry_column" = lower('location') \
                AND "spatial_index_enabled" = 1\
                ) THEN 0 \
                WHEN CreateSpatialIndex('savedPlaces', 'location') = 1 THEN 1 \
                END, 'CreateSpatialIndex', 'savedPlaces', 'location'
                """
        )
        #expect(
            SavedPlace.save(.parkGuell).query.debugDescription == """
                INSERT INTO "savedPlaces"
                ("id", "name", "location")
                VALUES
                (NULL, 'Park Güell', MakePoint(2.1527, 41.4145, 4326))
                """
        )
    }
}
