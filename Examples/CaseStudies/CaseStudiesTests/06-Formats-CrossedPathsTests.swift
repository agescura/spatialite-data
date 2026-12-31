import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct CrossedPathsTests {
    private let start = TimedHike.start.timeIntervalSince1970

    // On the piece where they meet, the first one takes 9 minutes from the minute 13, and the second one
    // 6 minutes from the minute 20: both are at the same place after 20.8 minutes.
    @Test func theyMeetOnTheWay() throws {
        let closest = try #require(try encounters(minutesLater: 0).closest)
        #expect(abs(closest.time - start - 20.8 * 60) <= Encounter.secondsInEachStep)
        #expect(try #require(closest.meters) < 15)
        let elevation = try #require(closest.place).coordinates.elevation
        #expect(elevation > 72 && elevation < 120)
    }

    // The first one takes 16 minutes for the last piece, from the minute 22. If the second one leaves 15
    // minutes later, it takes 10 for the same piece from the minute 25: they meet after 30 minutes.
    @Test func theyMeetSomewhereElseIfOneLeavesLater() throws {
        let closest = try #require(try encounters(minutesLater: 15).closest)
        #expect(abs(closest.time - start - 30 * 60) <= Encounter.secondsInEachStep)
        #expect(try #require(closest.meters) < 15)
    }

    @Test func theyDoNotMeetIfTheyAreNotThereAtTheSameTime() throws {
        #expect(try encounters(minutesLater: 60).isEmpty)
    }

    // The second hike goes from the minute 10 to the minute 35, and the first one is still on the way.
    @Test func theMomentsAreTheOnesWhenBothAreOnTheWay() throws {
        let encounters = try encounters(minutesLater: 0)
        #expect(encounters.count == 25 * 60 / 5 + 1)
        #expect(encounters.first?.time == start + 600)
        #expect(encounters.last?.time == start + 35 * 60)
        #expect(encounters.allSatisfy { $0.meters != nil && $0.place != nil })
    }

    // The plain SQL calculates one moment at a time.
    @Test(arguments: [0.0, 5, 15])
    func isWhatThePlainSQLSays(minutesLater: Double) throws {
        try withDatabase { db in
            let delay = minutesLater * 60
            let encounters = try Encounter.all(delay: delay).fetchAll(db)
            #expect(!encounters.isEmpty)
            for encounter in encounters.enumerated().filter({ $0.offset.isMultiple(of: 20) }).map(\.element) {
                let meters = try #sql(
                    """
                    SELECT ST_Distance(
                        ST_Transform(ST_TrajectoryInterpolatePoint(a.path, \(encounter.time)), 32631),
                        ST_Transform(ST_TrajectoryInterpolatePoint(b.path, \(encounter.time - delay)), 32631)
                    )
                    FROM timedHikes AS a, timedHikes AS b WHERE a.id = 1 AND b.id = 2
                    """,
                    as: Double.self
                )
                .fetchOne(db)
                #expect(abs(try #require(encounter.meters) - (try #require(meters))) < 0.001)
            }
        }
    }

    @Test func generatesTheSQLInTheComment() {
        func position(_ hike: String, _ time: String) -> String {
            """
            CASE WHEN \(time) BETWEEN ST_MinM("\(hike)"."path") AND ST_MaxM("\(hike)"."path") \
            THEN ST_TrajectoryInterpolatePoint("\(hike)"."path", \(time)) END
            """
        }
        let first = position("firsts", #""sharedMoments"."time""#)
        let second = """
            (SELECT \(position("seconds", #""g2""#)) FROM (SELECT ("sharedMoments"."time") - (60.0) AS "g2"))
            """
        #expect(
            oneLine(Encounter.all(delay: 60).query)
                .replacingOccurrences(of: second, with: "second")
                .replacingOccurrences(of: first, with: "first") == """
                    WITH "sharedMoments" AS ( \
                    SELECT max(ST_MinM("firsts"."path"), ST_MinM("seconds"."path") + 60.0) AS "time", \
                    min(ST_MaxM("firsts"."path"), ST_MaxM("seconds"."path") + 60.0) AS "end" \
                    FROM "timedHikes" AS "firsts" \
                    JOIN "timedHikes" AS "seconds" ON ("seconds"."id") = (2) \
                    WHERE (("firsts"."id") = (1)) \
                    UNION ALL \
                    SELECT ("sharedMoments"."time") + (5.0) AS "time", "sharedMoments"."end" AS "end" \
                    FROM "sharedMoments" \
                    WHERE ((("sharedMoments"."time") + (5.0)) <= ("sharedMoments"."end")) ) \
                    SELECT "sharedMoments"."time" AS "time", \
                    ST_Distance(ST_Transform(first, 32631), ST_Transform(second, 32631)) AS "meters", \
                    CastToXYZ(first) AS "place" \
                    FROM "sharedMoments" \
                    JOIN "timedHikes" AS "firsts" ON ("firsts"."id") = (1) \
                    JOIN "timedHikes" AS "seconds" ON ("seconds"."id") = (2) \
                    WHERE (("sharedMoments"."time") <= ("sharedMoments"."end")) \
                    ORDER BY "sharedMoments"."time"
                    """
        )
    }

    private func encounters(minutesLater: Double) throws -> [Encounter] {
        try withDatabase { try Encounter.all(delay: minutesLater * 60).fetchAll($0) }
    }

    private func oneLine(_ query: QueryFragment) -> String {
        query.debugDescription.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
