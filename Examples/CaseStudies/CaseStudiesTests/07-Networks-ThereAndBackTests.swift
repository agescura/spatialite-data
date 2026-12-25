import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct ThereAndBackTests {
    @Test func onFootBothWaysTakeTheSame() throws {
        for (start, end) in [(WalkPlace.casaBatllo, WalkPlace.tetuan), (.pedrera, .conservatori)] {
            let ways = try ways(from: start, to: end, by: .onFoot)
            #expect(ways.there != nil)
            #expect(ways.there?.minutes == ways.back?.minutes)
        }
    }

    // The two networks have the same streets, and the one on foot is the one of "Find a route".
    @Test func onFootItIsTheSameAsWithoutCars() throws {
        try withDatabase { db in
            let route = try WalkingDirections(start: .casaBatllo, end: .tetuan).fetch(db).route
            let ways = try ThereAndBack(start: .casaBatllo, end: .tetuan, transport: .onFoot).fetch(db)
            #expect(route != nil)
            #expect(ways.there?.minutes == route?.cost)
        }
    }

    @Test func aCarComesBackAnotherWay() throws {
        let ways = try ways(from: .casaBatllo, to: .conservatori, by: .car)
        #expect(ways.there != nil && ways.back != nil)
        #expect(ways.streetsThere.map(\.street) != ways.streetsBack.reversed().map(\.street))
    }

    // Every step of a car is a row of the table, from its start to its end.
    @Test func aCarNeverGoesAgainstTheTraffic() throws {
        try withDatabase { db in
            let roads = try Road.all.fetchAll(db)
            var steps = 0
            for start in WalkPlace.allCases {
                for end in WalkPlace.allCases where start != end {
                    let route = try Road.driving
                        .steps(
                            from: Corner.nearest(to: start.coordinate), to: Corner.nearest(to: end.coordinate)
                        )
                        .fetchAll(db)
                    #expect(!route.isEmpty)
                    steps += route.count
                    for step in route {
                        let road = try #require(roads.first { $0.id == step.rowID })
                        #expect(road.startID == step.start && road.endID == step.end)
                    }
                }
            }
            #expect(steps > 0)
        }
    }

    @Test func everyCornerCanBeReachedByCar() throws {
        try withDatabase { db in
            for corner in 1...49 {
                let places = try Road.driving.reachable(from: corner, within: 60).fetchAll(db)
                #expect(places.count == 48, "\(corner)")
            }
        }
    }

    @Test(arguments: Transport.allCases)
    func isWhatThePlainSQLSays(transport: Transport) throws {
        try withDatabase { db in
            let ways = try ThereAndBack(start: .pedrera, end: .tetuan, transport: transport).fetch(db)
            let network = transport == .car ? "routing_roads_driving" : "routing_roads_walking"
            for (way, (start, end)) in zip([ways.there, ways.back], [(43, 7), (7, 43)]) {
                let way = try #require(way)
                let path = try #require(way.path)
                let (minutes, apart) = try #require(
                    try #sql(
                        """
                        SELECT Cost, ST_HausdorffDistance(
                            ST_OffsetCurve(ST_Transform(CastToXY(Geometry), 32631), -12),
                            ST_Transform(\(path), 32631)
                        )
                        FROM \(raw: network)
                        WHERE NodeFrom = \(start) AND NodeTo = \(end) AND +Role = 'Route'
                        """,
                        as: (Double, Double).self
                    )
                    .fetchOne(db)
                )
                #expect(way.minutes == minutes)
                #expect(apart < 0.01)
            }
        }
    }

    // On the right of a street that goes to the northeast is the southeast.
    @Test func eachWayIsOnTheRight() throws {
        let start = StreetGrid.coordinate(0, 0)
        let end = StreetGrid.coordinate(1, 0)
        let zone = SRID.utm(around: Center.catalunya.coordinate)
        let (there, back) = try withDatabase { db in
            func firstPoint(of line: [Coordinate]) throws -> Coordinate {
                let side = Geometry<LineString>(line)
                    .transform(to: zone)
                    .offset(meters: -OneWay.metersFromTheMiddle)
                    .transformToWGS84()
                let line = try #sql("SELECT \(side)", as: Geometry<Curves>.self).fetchOne(db)
                return try #require(line?.coordinates.first?.first)
            }
            return try (firstPoint(of: [start, end]), firstPoint(of: [end, start]))
        }
        #expect(there.longitude > start.longitude && there.latitude < start.latitude)
        #expect(back.longitude < end.longitude && back.latitude > end.latitude)
    }

    @Test func thereIsNoWayToTheSamePlace() throws {
        let ways = try ways(from: .tetuan, to: .tetuan, by: .car)
        #expect(ways.there == nil && ways.back == nil)
        #expect(ways.streetsThere.isEmpty && ways.streetsBack.isEmpty)
    }

    @Test func generatesTheSQLInTheComment() {
        let start = WalkPlace.casaBatllo.coordinate
        let end = WalkPlace.tetuan.coordinate
        var query = oneLine(OneWay.thereAndBack(from: start, to: end, by: .car).query)
        for (start, end) in [(start, end), (end, start)] {
            let route = Road.driving.route(from: Corner.nearest(to: start), to: Corner.nearest(to: end))
            query = query.replacingOccurrences(of: oneLine(route.query), with: "route")
        }
        let line = """
            (SELECT CASE WHEN ST_Length("g1") < 1e999 THEN "g1" END \
            FROM (SELECT ST_Transform("path", 32631) AS "g1"))
            """
        #expect(
            query.replacingOccurrences(of: line, with: "line") == """
                WITH "ways"("id", "minutes", "path") AS ( \
                SELECT 1, * FROM (route) UNION ALL SELECT 2, * FROM (route) ) \
                SELECT "id", "minutes", ST_Transform(ST_OffsetCurve(line, -12.0), 4326) \
                FROM "ways" ORDER BY "id"
                """
        )
    }

    private func ways(
        from start: WalkPlace, to end: WalkPlace, by transport: Transport
    ) throws -> ThereAndBack.Value {
        try withDatabase { try ThereAndBack(start: start, end: end, transport: transport).fetch($0) }
    }

    private func oneLine(_ query: QueryFragment) -> String {
        query.debugDescription.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
