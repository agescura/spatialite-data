import Foundation
import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@Table private struct Corner: Identifiable {
    let id: Int
    var location: Geometry<Point>
}

@Table private struct Street: Identifiable {
    let id: Int
    var name = ""
    var startID: Int
    var endID: Int
    var minutes: Double
    var path: Geometry<LineString>

    static let network = network(from: \.startID, to: \.endID, path: \.path, cost: \.minutes, name: \.name)
    static let oneWay = network(
        "oneWay", from: \.startID, to: \.endID, path: \.path, cost: \.minutes, name: \.name, isTwoWay: false
    )
    static let meters = network("meters", from: \.startID, to: \.endID, path: \.path)
}

private enum UTM31N: StoredReference, MetricReference {
    static let srid: SRID = 32631
}

// The places have a text, as the UUID of a table that syncs with iCloud, and the lines have elevation.
@Table private struct Trail: Identifiable {
    let id: String
    var start: String
    var end: String
    var path: SpatialGeometry<LineStringZ, UTM31N>

    static let network = network(from: \.start, to: \.end, path: \.path)
}

// 1 ─A─ 2 ─B─ 3      9 ─E─ 10
//       │C    │D
//       └─────4      C takes 5 minutes, and the others 1.
@Suite struct RoutingQueriesTests {
    private let database: any DatabaseWriter
    private let plainRoute = "SELECT * FROM routing_streets_network WHERE NodeFrom = 1 AND NodeTo = 4"

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        database = try DatabaseQueue(configuration: configuration)
        try database.write { db in
            try db.initializeSpatialMetadata(.wgs84)
            try db.execute(
                sql: """
                    CREATE TABLE corners (id INTEGER PRIMARY KEY);
                    CREATE TABLE streets (
                        id INTEGER PRIMARY KEY, name TEXT NOT NULL, startID INTEGER NOT NULL, endID INTEGER NOT NULL,
                        minutes REAL NOT NULL
                    );
                    CREATE TABLE trails (id TEXT PRIMARY KEY, start TEXT NOT NULL, end TEXT NOT NULL);
                    """
            )
            _ = try Corner.addGeometryColumn(\.location).fetchOne(db)
            _ = try Corner.createSpatialIndex(\.location).fetchOne(db)
            _ = try Street.addGeometryColumn(\.path).fetchOne(db)
            _ = try Trail.addGeometryColumn(\.path).fetchOne(db)
            let corners = [1: (0, 0), 2: (1, 0), 3: (2, 0), 4: (2, -1), 9: (50, 50), 10: (51, 50)].mapValues {
                Coordinate(latitude: 41 + Double($0.1) / 100, longitude: 2 + Double($0.0) / 100)
            }
            try Corner.insert { for (id, corner) in corners { Corner(id: id, location: Geometry(corner)) } }.execute(db)
            try Street.insert {
                for (id, name, start, end, minutes) in [
                    (1, "A", 1, 2, 1.0), (2, "B", 2, 3, 1), (3, "C", 2, 4, 5), (4, "D", 4, 3, 1), (5, "E", 9, 10, 1),
                ] {
                    Street(
                        id: id, name: name, startID: start, endID: end, minutes: minutes,
                        path: Geometry([corners[start]!, corners[end]!])
                    )
                }
            }
            .execute(db)
            try db.execute(
                sql: """
                    INSERT INTO trails VALUES
                        ('4c7f', 'refuge', 'lake', GeomFromText('LINESTRING Z(0 0 5, 30 40 6)', 32631)),
                        ('9a1b', 'summit', 'lake', GeomFromText('LINESTRING Z(30 90 9, 30 40 6)', 32631))
                    """
            )
            for network in [Street.network, Street.oneWay, Street.meters] {
                _ = try network.create().fetchOne(db)
            }
            _ = try Trail.network.create().fetchOne(db)
        }
    }

    @Test func givesTheSameRouteAsThePlainSQL() throws {
        let (route, steps, plain) = try database.read { db in
            try (
                Street.network.route(from: 1, to: 4).fetchOne(db),
                Street.network.steps(from: 1, to: 4).fetchAll(db),
                Row.fetchAll(db, sql: plainRoute)
            )
        }
        let path = try database.read { db in
            try String.fetchOne(db, sql: "SELECT AsText(CastToXY(?))", arguments: [plain[0]["Geometry"] as Data])
        }

        #expect(route?.cost == 3)
        #expect(route?.cost == plain[0]["Cost"])
        #expect(route?.path.coordinates.map(\.longitude) == [2, 2.01, 2.02, 2.02])
        #expect(try route.map { try text($0.path) } == path)
        #expect(
            steps == [
                NetworkStep(rowID: 1, start: 1, end: 2, cost: 1, name: "A"),
                NetworkStep(rowID: 2, start: 2, end: 3, cost: 1, name: "B"),
                NetworkStep(rowID: 4, start: 3, end: 4, cost: 1, name: "D"),
            ]
        )
        #expect(steps.map(\.rowID) == plain.dropFirst().map { $0["LinkRowid"] })
        #expect(steps.map(\.name) == plain.dropFirst().map { $0["Name"] })
    }

    @Test func theWayBackGoesThroughTheSameStreets() throws {
        let (there, back, steps) = try database.read { db in
            try (
                Street.network.route(from: 1, to: 4).fetchOne(db),
                Street.network.route(from: 4, to: 1).fetchOne(db),
                Street.network.steps(from: 4, to: 1).fetchAll(db)
            )
        }
        #expect(there?.cost == back?.cost)
        #expect(there?.path.coordinates == back?.path.coordinates.reversed())
        #expect(steps.map { [$0.start, $0.end] } == [[4, 3], [3, 2], [2, 1]])
    }

    @Test func aStreetCanHaveOnlyOneDirection() throws {
        let (there, back, longer) = try database.read { db in
            try (
                Street.oneWay.route(from: 1, to: 3).fetchOne(db),
                Street.oneWay.route(from: 3, to: 1).fetchOne(db),
                // D goes from 4 to 3, so C is the only way.
                Street.oneWay.route(from: 1, to: 4).fetchOne(db)
            )
        }
        #expect(there?.cost == 2)
        #expect(back == nil)
        #expect(longer?.cost == 6)
    }

    @Test func withoutACostItIsTheLength() throws {
        let (route, steps, meters) = try database.read { db in
            try (
                Street.meters.route(from: 1, to: 4).fetchOne(db),
                Street.meters.steps(from: 1, to: 4).fetchAll(db),
                Double.fetchOne(db, sql: "SELECT sum(ST_Length(path, 1)) FROM streets WHERE id IN (1, 3)")
            )
        }
        #expect(abs(try #require(route).cost - #require(meters)) < 1e-6)
        #expect(steps.map(\.rowID) == [1, 3])
        #expect(steps.allSatisfy { $0.name == nil })
    }

    @Test func findsWhatIsNotFarther() throws {
        let (places, plain) = try database.read { db in
            try (
                Street.network.reachable(from: 1, within: 2).fetchAll(db),
                Row.fetchAll(db, sql: "SELECT * FROM routing_streets_network WHERE NodeFrom = 1 AND Cost <= 2")
            )
        }
        let corners = try database.read { try Corner.where { $0.id.in([2, 3]) }.order(by: \.id).fetchAll($0) }

        #expect(places.map(\.node) == [2, 3])
        #expect(places.map(\.cost) == [1, 2])
        #expect(places.map(\.location) == corners.map(\.location))
        #expect(places.map(\.node).sorted() == plain.map { $0["NodeTo"] as Int }.sorted())

        for (cost, nodes) in [(-1.0, []), (0.5, []), (1, [2]), (3, [2, 3, 4]), (.infinity, [2, 3, 4])] as [(Double, [Int])] {
            #expect(try database.read { try Street.network.reachable(from: 1, within: cost).fetchAll($0) }.map(\.node) == nodes)
        }
    }

    @Test(arguments: [(1, 9), (1, 77), (77, 1), (77, 78), (1, 1)])
    func thereIsNoRoute(start: Int, end: Int) throws {
        let (route, steps) = try database.read { db in
            try (
                Street.network.route(from: start, to: end).fetchAll(db),
                Street.network.steps(from: start, to: end).fetchAll(db)
            )
        }
        #expect(route.isEmpty)
        #expect(steps.isEmpty)
        #expect(try database.read { try Street.network.reachable(from: 77, within: 9).fetchAll($0) }.isEmpty)
    }

    @Test func aPlaceCanBeTheClosestToACoordinate() throws {
        func corner(_ latitude: Double, _ longitude: Double) -> Select<Int, Corner, ()> {
            Corner
                .nearest(1, to: Coordinate(latitude: latitude, longitude: longitude), within: 200, by: \.location)
                .select(\.id)
        }
        let (route, steps, places, nowhere, missing) = try database.read { db in
            try (
                Street.network.route(from: corner(41.0005, 2), to: corner(40.99, 2.0205)).fetchOne(db),
                Street.network.steps(from: corner(41.0005, 2), to: 4).fetchAll(db),
                Street.network.reachable(from: corner(41.0005, 2), within: 1).fetchAll(db),
                Street.network.route(from: corner(45, 2), to: 4).fetchOne(db),
                Street.network.route(from: Int?.none, to: 4).fetchOne(db)
            )
        }
        #expect(route?.cost == 3)
        #expect(steps.map(\.name) == ["A", "B", "D"])
        #expect(places.map(\.node) == [2])
        #expect(nowhere == nil)
        #expect(missing == nil)
    }

    @Test func aPlaceCanHaveATextAndALineCanHaveElevation() throws {
        let (route, steps, places) = try database.read { db in
            try (
                Trail.network.route(from: "refuge", to: "summit").fetchOne(db),
                Trail.network.steps(from: "refuge", to: "summit").fetchAll(db),
                Trail.network.reachable(from: "summit", within: 60).fetchAll(db)
            )
        }
        #expect(route?.cost == 100)
        #expect(try route.map { try text($0.path) } == "LINESTRING(0 0, 30 40, 30 90)")
        #expect(steps.map { [$0.start, $0.end] } == [["refuge", "lake"], ["lake", "summit"]])
        #expect(steps.map(\.rowID) == [1, 2])
        #expect(places.map(\.node) == ["lake"])
        #expect(places.map(\.cost) == [50])
    }

    // The table with the network gives no rows if a statement has a LIMIT.
    @Test func manyQueriesGoOneAfterTheOther() throws {
        let costs = try database.read { db in
            try (0..<200).map { index in
                _ = try Street.network.reachable(from: 1 + index % 12, within: Double(index % 5)).fetchOne(db)
                _ = try Street.network.steps(from: 1 + index % 4, to: 1 + index % 12).fetchOne(db)
                return try Street.network.route(from: 1, to: 2 + index % 3).fetchOne(db)?.cost
            }
        }
        #expect(costs == (0..<200).map { [1, 2, 3][$0 % 3] })
    }

    @Test func twoNetworksCanBeInTheSameStatement() throws {
        let costs = try database.read { db in
            try [Street.network, Street.oneWay].map { try $0.route(from: 1, to: 4).fetchOne(db)?.cost }
        }
        let together = try database.read { db in
            try Double.fetchAll(
                db,
                sql: """
                    SELECT max(Cost) FROM routing_streets_network WHERE NodeFrom = 1 AND NodeTo = 4
                    UNION ALL
                    SELECT max(Cost) FROM routing_streets_oneWay WHERE NodeFrom = 1 AND NodeTo = 4
                    """
            )
        }
        #expect(together == costs)
    }

    // SpatiaLite 5.1.0 crashes with any of these statements, and Scripts/spatialite-routing-cursors.patch repairs it.
    @Test func aStatementCanHaveTwoRoutes() throws {
        let there = Street.network.route(from: 1, to: 4)
        let back = Street.network.route(from: 3, to: 1)
        let both = #sql("SELECT * FROM (\(there)) UNION ALL SELECT * FROM (\(back))", as: NetworkRoute<WGS84>.self)

        for _ in 0..<200 {
            let (together, first, second) = try database.read { db in
                try (both.fetchAll(db), there.fetchAll(db), back.fetchAll(db))
            }
            #expect(together == first + second)
            #expect(together.map(\.cost) == [3, 2])
        }
        try expectSameRows(
            #sql(
                """
                WITH "both"("cost", "path") AS (\(both)) SELECT "cost", AsText("path") FROM "both"
                """,
                as: (Double, String).self
            ),
            """
            SELECT Cost, AsText(CastToXY(Geometry)) FROM routing_streets_network
            WHERE NodeFrom = 1 AND NodeTo = 4 AND +Role = 'Route'
            UNION ALL
            SELECT Cost, AsText(CastToXY(Geometry)) FROM routing_streets_network
            WHERE NodeFrom = 3 AND NodeTo = 1 AND +Role = 'Route'
            """,
            in: database
        )
    }

    @Test func aRowCanHaveTwoRoutes() throws {
        try expectSameRows(
            #sql(
                """
                SELECT
                    (SELECT "Cost" FROM (\(Street.network.route(from: 1, to: 4)))),
                    (SELECT "Cost" FROM (\(Street.network.route(from: 3, to: 1)))),
                    (SELECT count(*) FROM (\(Street.network.reachable(from: 1, within: 2))))
                """,
                as: (Double, Double, Int).self
            ),
            """
            SELECT
                (SELECT max(Cost) FROM routing_streets_network WHERE NodeFrom = 1 AND NodeTo = 4),
                (SELECT max(Cost) FROM routing_streets_network WHERE NodeFrom = 3 AND NodeTo = 1),
                (SELECT count(*) FROM routing_streets_network WHERE NodeFrom = 1 AND Cost <= 2)
            """,
            in: database
        )
    }

    // The plain SQL goes through the two routes in turns.
    @Test func theStepsOfTwoRoutesCanBeJoined() throws {
        try expectSameRows(
            #sql(
                """
                SELECT "there"."name", "back"."name", "there"."Cost" + "back"."Cost"
                FROM (\(Street.network.steps(from: 1, to: 4))) AS "there"
                JOIN (\(Street.network.steps(from: 3, to: 1))) AS "back"
                ORDER BY 1, 2
                """,
                as: (String, String, Double).self
            ),
            """
            SELECT there.Name, back.Name, there.Cost + back.Cost
            FROM routing_streets_network AS there, routing_streets_network AS back
            WHERE there.NodeFrom = 1 AND there.NodeTo = 4 AND +there.Role = 'Link'
                AND back.NodeFrom = 3 AND back.NodeTo = 1 AND +back.Role = 'Link'
            ORDER BY 1, 2
            """,
            in: database
        )
    }

    @Test func aRouteCanGoToTheFarthestPlaceWithinACost() throws {
        let places = Street.network.reachable(from: 1, within: 4)
        let farthest = #sql("SELECT \"NodeTo\" FROM (\(places)) ORDER BY \"Cost\" DESC LIMIT 1", as: Int.self)
        let steps = Street.network.steps(from: 1, to: farthest)

        #expect(try database.read { try steps.fetchAll($0) }.map(\.name) == ["A", "B", "D"])
        try expectSameRows(
            #sql("SELECT \"name\", \"Cost\" FROM (\(steps))", as: (String, Double).self),
            """
            SELECT route.Name, route.Cost
            FROM routing_streets_network AS places, routing_streets_network AS route
            WHERE places.NodeFrom = 1 AND places.Cost <= 4 AND +places.Cost = 3
                AND route.NodeFrom = 1 AND route.NodeTo = places.NodeTo AND +route.Role = 'Link'
            ORDER BY route.RouteRow
            """,
            in: database
        )
    }

    // Without the patch, the second search gives the places of the first one again.
    @Test func aSearchWithoutACostFindsNothing() throws {
        try expectSameRows(
            #sql(
                "SELECT 2, \"NodeTo\", \"Cost\" FROM (\(Street.network.reachable(from: 1, within: 2)))",
                as: (Int, Int, Double).self
            ),
            """
            SELECT costs.cost, places.NodeTo, places.Cost
            FROM (SELECT 2 AS cost UNION ALL SELECT NULL) AS costs CROSS JOIN routing_streets_network AS places
            WHERE places.NodeFrom = 1 AND places.Cost <= costs.cost AND +places.NodeTo IS NOT NULL
            """,
            in: database
        )
    }

    private func text(_ geometry: some QueryExpression) throws -> String? {
        try database.read { try #sql("SELECT AsText(\(geometry))", as: String?.self).fetchOne($0) ?? nil }
    }
}
