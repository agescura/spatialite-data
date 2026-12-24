import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

// The declarations of this file have no isolation of their own, as in an app that is main actor by default.

enum ETRS89UTM31N: StoredReference, MetricReference {
    static let srid: SRID = 25831
}

@Table("trees") struct Tree: Equatable {
    let id: Int
    var geometry: SpatialGeometry<Point, ETRS89UTM31N>
}

struct StoredReferenceTests {
    @Test func customReferenceInAsyncAccess() async throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        let database = try DatabaseQueue(configuration: configuration)
        try await database.writeWithoutTransaction { db in
            try db.execute(sql: "SELECT InitSpatialMetaData(1)")
        }
        let tree = Tree(id: 1, geometry: SpatialGeometry(Coordinate(latitude: 4_581_000, longitude: 430_000)))

        try await database.write { db in
            try #sql(#"CREATE TABLE "trees" ("id" INTEGER PRIMARY KEY NOT NULL)"#).execute(db)
            try #require(try Tree.addGeometryColumn(\.geometry).fetchOne(db) == true)
            try Tree.insert { tree }.execute(db)
        }
        let (trees, distances) = try await database.read { db in
            let other = SpatialGeometry<Point, ETRS89UTM31N>(Coordinate(latitude: 4_581_040, longitude: 430_030))
            return try (Tree.fetchAll(db), Tree.select { $0.geometry.distance(to: other) }.fetchAll(db))
        }

        #expect(trees == [tree])
        #expect(distances == [50])
    }
}
