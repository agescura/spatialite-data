import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct RoutingTests {
    @Test func prefersTheStreetsWithoutCars() throws {
        try withDatabase { db in
            let directions = try WalkingDirections(start: .casaBatllo, end: .tetuan).fetch(db)
            #expect(directions.route?.cost == 19.5)
            #expect(directions.route?.path.coordinates.count == 10)
            #expect(directions.steps.count == 9)
            #expect(directions.reachable.count == 7)
            #expect(
                directions.steps.legs == [
                    WalkingLeg(street: "Passeig de Gràcia", minutes: 2.5),
                    WalkingLeg(street: "Consell de Cent", minutes: 12),
                    WalkingLeg(street: "Passeig de Sant Joan", minutes: 5),
                ]
            )
        }
    }

    @Test func theWayBackTakesTheSameTime() throws {
        try withDatabase { db in
            let directions = try WalkingDirections(start: .tetuan, end: .casaBatllo).fetch(db)
            #expect(directions.route?.cost == 19.5)
            #expect(directions.steps.legs.last?.street == "Passeig de Gràcia")
        }
    }

    @Test func thereIsNoRouteToTheSamePlace() throws {
        try withDatabase { db in
            let directions = try WalkingDirections(start: .pedrera, end: .pedrera).fetch(db)
            #expect(directions.route == nil)
            #expect(directions.steps.isEmpty)
        }
    }

    @Test(arguments: [(5.0, 7), (10, 21), (60, 48)])
    func findsTheCornersThatAreNotFarther(minutes: Double, count: Int) throws {
        try withDatabase { db in
            let corners = try Street
                .corners(within: minutes, of: WalkPlace.casaBatllo.coordinate)
                .fetchAll(db)
            #expect(corners.count == count)
            #expect(corners.allSatisfy { $0.cost <= minutes })

            let locations = try Corner.where { $0.id.in(corners.map(\.node)) }.fetchAll(db)
            #expect(Set(locations.map(\.id)) == Set(corners.map(\.node)))
            for corner in locations {
                #expect(corners.first { $0.node == corner.id }?.location == corner.location)
            }
        }
    }

    @Test func everyPlaceHasItsCorner() throws {
        try withDatabase { db in
            let corners = try WalkPlace.allCases.map { place in
                try Corner.nearest(to: place.coordinate).fetchAll(db)
            }
            #expect(corners == [[22], [43], [32], [7]])
        }
    }

    // If this fails, the routing table takes a LIMIT and its rows do not have to be read first.
    @Test func theRoutingTableDoesNotTakeALimit() throws {
        try withDatabase { db in
            let query: QueryFragment = """
                SELECT "Cost" FROM "routing_streets_network" WHERE "NodeFrom" = 1 AND "NodeTo" = 2
                """
            let rows = try #sql("\(query)", as: Double.self).fetchAll(db)
            let limitedRows = try #sql("\(query) LIMIT 1", as: Double.self).fetchAll(db)
            #expect(rows == [3, 3])
            #expect(limitedRows.isEmpty)
        }
    }

    // The app made this network before the package had them, and it can be in a database that is already on a device.
    @Test func theNetworkOfAnEarlierVersionIsReplaced() throws {
        try withDatabaseWriter { database in
            let tables = try database.write { db in
                _ = try #sql(
                    """
                    SELECT CreateRouting(\
                    'streets_data', 'streets_network', 'streets', 'startID', 'endID', \
                    'path', 'minutes', 'name', 1, 1)
                    """,
                    as: Bool.self
                )
                .fetchOne(db)
                try Street.createNetwork(db)
                return try #sql(
                    "SELECT name FROM sqlite_master WHERE name LIKE '%streets_%' AND type = 'table' ORDER BY name",
                    as: String.self
                )
                .fetchAll(db)
            }
            #expect(tables == ["routing_streets_network", "routing_streets_network_data"])
        }
    }

    @Test func generatesTheSQLInTheComment() {
        let place = WalkPlace.casaBatllo.coordinate
        let rows = """
            WITH "rows" AS MATERIALIZED (SELECT %@ FROM "routing_streets_network" WHERE "NodeFrom" = (…) AND %@)
            """
        #expect(
            sql(Street.route(from: place, to: place))
                == String(format: rows, #""Role", "Cost", "Geometry""#, #""NodeTo" = (…)"#)
                + #" SELECT "Cost", CastToXY("Geometry") FROM "rows" WHERE "Role" = 'Route'"#
        )
        #expect(
            sql(Street.steps(from: place, to: place))
                == String(
                    format: rows,
                    #""Role", "RouteRow", "LinkRowid", "NodeFrom", "NodeTo", "Cost", "Name" AS "name""#,
                    #""NodeTo" = (…)"#
                )
                + """
                 SELECT "LinkRowid", "NodeFrom", "NodeTo", "Cost", "name" FROM "rows" \
                WHERE "Role" = 'Link' ORDER BY "RouteRow"
                """
        )
        #expect(
            sql(Street.corners(within: 5, of: place))
                == String(format: rows, #""Role", "NodeTo", "Cost", "Geometry""#, #""Cost" <= 5.0"#)
                + """
                 SELECT "NodeTo", "Cost", "Geometry" FROM "rows" \
                WHERE "Role" = 'Solution' AND "NodeTo" IS NOT NULL ORDER BY "Cost", "NodeTo"
                """
        )
    }

    private func sql(_ statement: some Statement) -> String {
        let nearest = Corner.nearest(to: WalkPlace.casaBatllo.coordinate)
        return oneLine(statement).replacingOccurrences(of: "( \(oneLine(nearest)) )", with: "…")
    }

    private func oneLine(_ statement: some Statement) -> String {
        statement.query.debugDescription.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
