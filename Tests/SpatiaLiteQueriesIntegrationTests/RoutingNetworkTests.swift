import Foundation
import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Street: Identifiable {
    let id: Int
    var name = ""
    var startID: Int
    var endID: Int
    var minutes: Double
    var path: Geometry<LineString>

    static let network = network(from: \.startID, to: \.endID, path: \.path, cost: \.minutes, name: \.name)
    static let meters = network("meters", from: \.startID, to: \.endID, path: \.path)
}

// 1 ─A─ 2 ─B─ 3      9 ─E─ 10
//       │C    │D
//       └─────4      C takes 5 minutes, and the others 1.
private func database(_ configuration: Configuration = Configuration(), at path: String? = nil) throws -> any DatabaseWriter {
    var configuration = configuration
    configuration.installSpatiaLite()
    let database: any DatabaseWriter = try path.map { try DatabasePool(path: $0, configuration: configuration) }
        ?? DatabaseQueue(configuration: configuration)
    try database.write { db in
        try db.initializeSpatialMetadata(.wgs84)
        try db.execute(
            sql: """
                CREATE TABLE streets (
                    id INTEGER PRIMARY KEY, name TEXT NOT NULL, startID INTEGER NOT NULL, endID INTEGER NOT NULL,
                    minutes REAL NOT NULL
                )
                """
        )
        _ = try Street.addGeometryColumn(\.path).fetchOne(db)
    }
    return database
}

private func addStreets(_ db: Database) throws {
    func path(_ start: (Double, Double), _ end: (Double, Double)) -> Geometry<LineString> {
        Geometry([start, end].map { Coordinate(latitude: 41 + $0.1 / 100, longitude: 2 + $0.0 / 100) })
    }
    try Street.insert {
        Street(id: 1, name: "A", startID: 1, endID: 2, minutes: 1, path: path((0, 0), (1, 0)))
        Street(id: 2, name: "B", startID: 2, endID: 3, minutes: 1, path: path((1, 0), (2, 0)))
        Street(id: 3, name: "C", startID: 2, endID: 4, minutes: 5, path: path((1, 0), (2, -1)))
        Street(id: 4, name: "D", startID: 4, endID: 3, minutes: 1, path: path((2, -1), (2, 0)))
        Street(id: 5, name: "E", startID: 9, endID: 10, minutes: 1, path: path((50, 50), (51, 50)))
    }
    .execute(db)
}

@Suite struct RoutingNetworkTests {
    private let database: any DatabaseWriter

    init() throws {
        database = try SpatiaLiteQueriesIntegrationTests.database()
        try database.write(addStreets)
    }

    private let cost = "SELECT Cost FROM routing_streets_network WHERE NodeFrom = 1 AND NodeTo = 4"

    @Test func aNetworkCanBeRemoved() throws {
        func names(_ db: Database) throws -> [String] {
            try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE name LIKE 'routing_%' ORDER BY name")
        }
        try database.write { db in
            #expect(try Street.network.drop().fetchOne(db) == false)
            _ = try Street.meters.create().fetchOne(db)
            let others = try names(db)
            for _ in 1...2 {
                _ = try Street.network.create().fetchOne(db)
                #expect(try names(db).count == others.count + 2)
                #expect(try Street.network.route(from: 1, to: 4).fetchOne(db) != nil)
                #expect(try Street.network.drop().fetchOne(db) == true)
                #expect(try names(db) == others)
            }
            #expect(try Street.fetchCount(db) == 5)
        }
    }

    @Test func createsTheSameNetworkAsThePlainSQL() throws {
        let isCreated = try database.write { db in
            try [
                Street.network.create().fetchOne(db),
                Street.meters.create().fetchOne(db),
                Bool.fetchOne(db, sql: """
                    SELECT CreateRouting('plain_data', 'plain', 'streets', 'startID', 'endID', 'path', 'minutes', 'name', 1, 1)
                    """)
            ]
        }
        let (typed, meters, plain) = try database.read { db in
            try (
                Data.fetchAll(db, sql: "SELECT NetworkData FROM routing_streets_network_data"),
                Double.fetchAll(db, sql: "SELECT Cost FROM routing_streets_meters WHERE NodeFrom = 1 AND NodeTo = 2").first,
                Data.fetchAll(db, sql: "SELECT NetworkData FROM plain_data")
            )
        }
        let length = try database.read { try Double.fetchOne($0, sql: "SELECT ST_Length(path, 1) FROM streets WHERE id = 1") }

        #expect(isCreated == [true, true, true])
        #expect(typed == plain)
        #expect(!typed.isEmpty)
        #expect(abs(try #require(meters) - #require(length)) < 1e-6)
    }

    @Test func aNewNetworkHasTheNewLines() throws {
        let costs = try database.write { db in
            _ = try Street.network.create().fetchOne(db)
            let first = try Double.fetchAll(db, sql: cost).first
            try Street.find(3).update { $0.minutes = 0.5 }.execute(db)
            let copy = try Double.fetchAll(db, sql: cost).first
            _ = try Street.network.create().fetchOne(db)
            return try [first, copy, Double.fetchAll(db, sql: cost).first]
        }
        #expect(costs == [3, 3, 1.5])
    }

    // CreateRouting drops the network before it reads the lines.
    @Test(arguments: [
        ("UPDATE streets SET minutes = 0 WHERE id = 2", "negative or zero"),
        ("UPDATE streets SET startID = 3 WHERE id = 1", "topology error"),
    ])
    func theNetworkStaysIfANewOneCannotBeCreated(change: String, reason: String) throws {
        _ = try database.write { try Street.network.create().fetchOne($0) }

        let error = #expect(throws: DatabaseError.self) {
            try database.write { db in
                try db.execute(sql: change)
                _ = try Street.network.create().fetchOne(db)
            }
        }

        #expect(error?.message?.contains(reason) == true)
        #expect(try database.read { try Double.fetchAll($0, sql: cost).first } == 3)
        // The database can go on, without a transaction that nobody closed.
        #expect(try database.write { try Street.network.create().fetchOne($0) } == true)
    }

    // SpatiaLite crashes with a table without rows.
    @Test func anEmptyTableHasNoNetwork() throws {
        _ = try database.write { try Street.network.create().fetchOne($0) }

        let error = #expect(throws: RoutingNetworkError.self) {
            try database.write { db in
                try Street.delete().execute(db)
                _ = try Street.network.create().fetchOne(db)
            }
        }

        #expect(error == RoutingNetworkError(table: "streets"))
        #expect(try database.read { try Double.fetchAll($0, sql: cost).first } == 3)
    }

    // To replace a network, SpatiaLite drops any table with its name, even if it is not a network.
    @Test func theTablesOfTheAppAreNotReplaced() throws {
        try database.write { db in
            for name in ["streets_network", "streets_network_data"] {
                try db.execute(sql: "CREATE TABLE \(name) (mine); INSERT INTO \(name) VALUES (7)")
            }
            _ = try Street.network.create().fetchOne(db)
            _ = try Street.network.create().fetchOne(db)
        }

        #expect(Street.network.tableName == "routing_streets_network")
        #expect(try database.read { try Int.fetchAll($0, sql: "SELECT mine FROM streets_network") } == [7])
        #expect(try database.read { try Int.fetchAll($0, sql: "SELECT mine FROM streets_network_data") } == [7])
    }

    @Test func aTableThatDoesNotExistHasNoNetwork() throws {
        #expect(throws: RoutingNetworkError(table: "streets")) {
            try database.write { db in
                try db.execute(sql: "DROP TABLE streets")
                _ = try Street.network.create().fetchOne(db)
            }
        }
    }

    @Test func theOtherConnectionsSeeTheNewNetwork() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "spatialite-data-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let pool = try SpatiaLiteQueriesIntegrationTests.database(at: directory.appending(path: "streets.sqlite").path())
        try pool.write { db in
            try addStreets(db)
            _ = try Street.network.create().fetchOne(db)
        }
        let first = try pool.read { try Double.fetchAll($0, sql: cost).first }
        try pool.write { db in
            try Street.find(3).update { $0.minutes = 0.5 }.execute(db)
            _ = try Street.network.create().fetchOne(db)
        }

        #expect(first == 3)
        #expect(try pool.read { try Double.fetchAll($0, sql: cost).first } == 1.5)
    }
}
