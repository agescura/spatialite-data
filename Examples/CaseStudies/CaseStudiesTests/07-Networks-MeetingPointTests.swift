import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct MeetingPointTests {
    @Test func theyMeetHalfWay() throws {
        try withDatabase { db in
            let meeting = try Meeting(first: .casaBatllo, second: .tetuan).fetch(db)
            let best = try #require(meeting.points.first)
            // The whole way takes 19.5 minutes, and nobody can meet in less than half of it.
            #expect(best.minutes >= 9.75)
            #expect(best.firstMinutes + best.secondMinutes == 19.5)
            #expect(meeting.points.count == 3)
            #expect(meeting.firstRoute?.cost == best.firstMinutes)
            #expect(meeting.secondRoute?.cost == best.secondMinutes)
            #expect(meeting.firstRoute?.path.coordinates.last == best.location.coordinates)
            #expect(meeting.secondRoute?.path.coordinates.last == best.location.coordinates)
        }
    }

    // The plain SQL looks for each corner on its own, from one person and from the other.
    @Test(arguments: [
        (WalkPlace.casaBatllo, WalkPlace.tetuan), (.pedrera, .tetuan), (.conservatori, .pedrera),
    ])
    func noOtherCornerIsBetter(first: WalkPlace, second: WalkPlace) throws {
        try withDatabase { db in
            let points = try MeetingPoint.best(for: first.coordinate, and: second.coordinate).fetchAll(db)
            let starts = try [first, second].map {
                try #require(try Corner.nearest(to: $0.coordinate).fetchOne(db))
            }
            func minutes(from start: Corner.ID, to end: Corner.ID) throws -> Double {
                guard start != end else { return 0 }
                let minutes = try #sql(
                    "SELECT max(Cost) FROM routing_streets_network WHERE NodeFrom = \(start) AND NodeTo = \(end)",
                    as: Double?.self
                )
                .fetchOne(db)
                return try #require(minutes ?? nil)
            }
            let all = try Corner.select(\.id).fetchAll(db).map { corner in
                try [minutes(from: starts[0], to: corner), minutes(from: starts[1], to: corner)]
            }
            #expect(all.count == 49)
            let best = all.map { ($0.max() ?? 0, $0[0] + $0[1]) }.sorted(by: <).prefix(3)
            #expect(points.map(\.minutes) == best.map(\.0))
            #expect(points.map { $0.firstMinutes + $0.secondMinutes } == best.map(\.1))
        }
    }

    @Test func twoPeopleInTheSamePlaceDoNotHaveToWalk() throws {
        try withDatabase { db in
            let meeting = try Meeting(first: .pedrera, second: .pedrera).fetch(db)
            #expect(meeting.points.first?.minutes == 0)
            #expect(meeting.points.first?.streets == "Provença / Passeig de Gràcia")
            #expect(meeting.firstRoute == nil)
            #expect(meeting.secondRoute == nil)
        }
    }

    // One of them waits where they already are if the other is only one block away.
    @Test func theyCanMeetWhereOneOfThemIs() throws {
        try withDatabase { db in
            let corner = StreetGrid.coordinate(2, 2)
            let next = StreetGrid.coordinate(3, 2)
            let best = try #require(try MeetingPoint.best(for: corner, and: next).fetchOne(db))
            #expect(best.minutes == 2)
            #expect([best.firstMinutes, best.secondMinutes].min() == 0)
        }
    }

    @Test func generatesTheSQLInTheComment() {
        let first = Corner.nearest(to: WalkPlace.casaBatllo.coordinate)
        let second = Corner.nearest(to: WalkPlace.tetuan.coordinate)
        let query = oneLine(
            MeetingPoint.best(for: WalkPlace.casaBatllo.coordinate, and: WalkPlace.tetuan.coordinate).query
        )
        #expect(
            query
                .replacingOccurrences(of: oneLine(Street.minutes(from: first)), with: "minutes")
                .replacingOccurrences(of: oneLine(Street.minutes(from: second)), with: "minutes") == """
                    WITH "first" AS (minutes), "second" AS (minutes) \
                    SELECT "corners"."id", ( \
                    SELECT group_concat("name", ' / ') FROM ( \
                    SELECT DISTINCT "name" FROM "streets" \
                    WHERE "corners"."id" IN ("startID", "endID") ORDER BY "id" ) \
                    ), "corners"."location", "first"."minutes", "second"."minutes" \
                    FROM "corners" \
                    JOIN "first" ON "first"."cornerID" = "corners"."id" \
                    JOIN "second" ON "second"."cornerID" = "corners"."id" \
                    ORDER BY max("first"."minutes", "second"."minutes"), \
                    "first"."minutes" + "second"."minutes", "corners"."id" \
                    LIMIT 3
                    """
        )
        #expect(
            oneLine(Street.minutes(from: first))
                .replacingOccurrences(of: oneLine(Street.network.reachable(from: first, within: 60).query), with: "reachable")
                .replacingOccurrences(of: oneLine(first.query), with: "corner") == """
                    SELECT "NodeTo" AS "cornerID", "Cost" AS "minutes" FROM (reachable) \
                    UNION ALL SELECT ( corner ), 0.0
                    """
        )
    }

    private func oneLine(_ query: QueryFragment) -> String {
        query.debugDescription.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
