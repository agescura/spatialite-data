import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct RoutingTests {
    @Test func prefersTheStreetsWithoutCars() throws {
        try withDatabase { db in
            let directions = try WalkingDirections(start: .casaBatllo, end: .tetuan).fetch(db)
            #expect(directions.route?.minutes == 19.5)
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
            #expect(directions.route?.minutes == 19.5)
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
            #expect(corners.allSatisfy { $0.minutes <= minutes })

            let locations = try Corner.where { $0.id.in(corners.map(\.id)) }.fetchAll(db)
            #expect(Set(locations.map(\.id)) == Set(corners.map(\.id)))
            for corner in locations {
                #expect(corners.first { $0.id == corner.id }?.location == corner.location)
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
                SELECT "Cost" FROM "streets_network" WHERE "NodeFrom" = 1 AND "NodeTo" = 2
                """
            let rows = try #sql("\(query)", as: Double.self).fetchAll(db)
            let limitedRows = try #sql("\(query) LIMIT 1", as: Double.self).fetchAll(db)
            #expect(rows == [3, 3])
            #expect(limitedRows.isEmpty)
        }
    }

    @Test func generatesTheSQLInTheComment() {
        let place = WalkPlace.casaBatllo.coordinate
        #expect(
            sql(Street.route(from: place, to: place)) == """
                WITH "route" AS MATERIALIZED (
                  SELECT * FROM "streets_network"
                  WHERE "NodeFrom" = (…) AND "NodeTo" = (…)
                )
                SELECT "Cost", CastToXY("Geometry") FROM "route" WHERE "Role" = 'Route'
                """
        )
        #expect(
            sql(Street.steps(from: place, to: place)) == """
                WITH "route" AS MATERIALIZED (
                  SELECT * FROM "streets_network"
                  WHERE "NodeFrom" = (…) AND "NodeTo" = (…)
                )
                SELECT "RouteRow", "Name", "Cost" FROM "route" WHERE "Role" = 'Link' ORDER BY "RouteRow"
                """
        )
        #expect(
            sql(Street.corners(within: 5, of: place)) == """
                SELECT "NodeTo", "Cost", "Geometry"
                FROM "streets_network"
                WHERE "NodeFrom" = (…) AND "Cost" <= 5.0
                """
        )
    }

    private func sql(_ statement: some Statement) -> String {
        let nearest = Corner.nearest(to: WalkPlace.casaBatllo.coordinate).query.debugDescription
        return statement.query.debugDescription.replacingOccurrences(of: nearest, with: "…")
    }
}
