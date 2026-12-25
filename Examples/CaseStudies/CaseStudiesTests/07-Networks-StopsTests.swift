import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct StopsTests {
    @Test func theWholeWalkIsOneLine() throws {
        let trip = try trip(.casaBatllo, .conservatori, .tetuan)
        #expect(trip.legs.map(\.end) == [.conservatori, .tetuan])
        #expect(trip.line.minutes == trip.legs.map(\.minutes).reduce(0, +))
        let line = try #require(trip.line.path)
        #expect(line.parts.count == 1)

        // The new line can go the other way.
        let ends = try withDatabase { db in
            try [WalkPlace.casaBatllo, .tetuan].map { place in
                let corner = try Corner.nearest(to: place.coordinate).fetchOne(db)
                return try Corner.find(#require(corner)).select(\.location).fetchOne(db)?.coordinates
            }
        }
        let coordinates = try #require(line.coordinates.first)
        #expect(Set([coordinates.first, coordinates.last]) == Set(ends))
    }

    // The plain SQL has the two routes in variables of Swift.
    @Test(arguments: [
        [WalkPlace.casaBatllo, .conservatori, .tetuan], [.pedrera, .casaBatllo, .tetuan], [.tetuan, .pedrera, .conservatori],
    ])
    func isAsLongAsItsParts(stops: [WalkPlace]) throws {
        try withDatabase { db in
            let trip = try Trip(stops: stops).fetch(db)
            var minutes = 0.0
            for (start, end) in zip(stops, stops.dropFirst()) {
                let corners = try [start, end].map { try #require(try Corner.nearest(to: $0.coordinate).fetchOne(db)) }
                let cost = try #sql(
                    """
                    SELECT max(Cost) FROM routing_streets_network
                    WHERE NodeFrom = \(corners[0]) AND NodeTo = \(corners[1])
                    """,
                    as: Double.self
                )
                .fetchOne(db)
                minutes += cost ?? 0
            }
            #expect(trip.line.minutes == minutes)
        }
    }

    @Test func aStopThatIsNotOnTheWayTakesLonger() throws {
        let direct = try trip(.casaBatllo, .casaBatllo, .tetuan)
        let detour = try trip(.casaBatllo, .pedrera, .tetuan)
        #expect(direct.legs.count == 1)
        #expect(try #require(direct.line.minutes) < (try #require(detour.line.minutes)))
    }

    @Test func thereIsNoWalkInTheSamePlace() throws {
        let trip = try trip(.pedrera, .pedrera, .pedrera)
        #expect(trip.legs.isEmpty)
        #expect(trip.line == TripLine())
    }

    @Test func generatesTheSQLInTheComment() {
        let trip = Trip(stops: [.casaBatllo, .conservatori, .tetuan])
        var query = oneLine(TripLine.through(trip.pairs).query)
        for pair in trip.pairs {
            let route = Street.route(from: pair.start.coordinate, to: pair.end.coordinate)
            query = query.replacingOccurrences(of: oneLine(route.query), with: "route")
        }
        #expect(
            query == """
                WITH "legs"("minutes", "path") AS (SELECT * FROM (route) UNION ALL SELECT * FROM (route)) \
                SELECT sum("minutes"), ST_LineMerge(ST_Collect("path")) FROM "legs"
                """
        )
    }

    private func trip(_ stops: WalkPlace...) throws -> Trip.Value {
        try withDatabase { try Trip(stops: stops).fetch($0) }
    }

    private func oneLine(_ query: QueryFragment) -> String {
        query.debugDescription.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
