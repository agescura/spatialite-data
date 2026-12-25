import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct ArrivalTimesTests {
    @Test func leavesAtTheStartAndArrivesAtTheEnd() throws {
        let value = try times(departure: 9, pace: .walking)
        #expect(value.arrivals.map(\.id) == [1, 2, 3, 4, 6, 7])
        #expect(abs(try #require(value.arrivals.first?.time) - 9 * 3_600) < 1)
        let duration = value.meters / Pace.walking.metersPerSecond
        #expect(abs(try #require(value.arrivals.last?.time) - 9 * 3_600 - duration) < 1)
        #expect(value.arrivals.compactMap(\.time) == value.arrivals.compactMap(\.time).sorted())
    }

    @Test func twiceAsFastTakesHalfOfTheTime() throws {
        let walking = try times(departure: 9, pace: .walking).arrivals.compactMap(\.time)
        let running = try times(departure: 9, pace: .running).arrivals.compactMap(\.time)
        #expect(walking.count == 6 && running.count == 6)
        for (walk, run) in zip(walking, running) {
            #expect(abs((walk - 9 * 3_600) - 2 * (run - 9 * 3_600)) < 0.01)
        }
    }

    @Test func leavingLaterOnlyMovesTheTimes() throws {
        let early = try times(departure: 9, pace: .cycling).arrivals.compactMap(\.time)
        let late = try times(departure: 18, pace: .cycling).arrivals.compactMap(\.time)
        #expect(early.count == 6 && late.count == 6)
        for (early, late) in zip(early, late) {
            #expect(abs(late - early - 9 * 3_600) < 0.01)
        }
    }

    // The plain SQL does not use measures: it is the part of the way that is done at each place.
    @Test(arguments: Pace.allCases)
    func isWhatThePlainSQLSays(pace: Pace) throws {
        try withDatabase { db in
            let departure = 12.5 * 3_600
            let value = try ArrivalTimes(departure: departure, pace: pace).fetch(db)
            let plain = try #sql(
                """
                SELECT places.id, \(departure) + Line_Locate_Point(line, place) * ST_Length(line) / \(pace.metersPerSecond)
                FROM (
                    SELECT id, ST_Transform(location, 32631) AS place,
                        (SELECT ST_Transform(CastToXY(path), 32631) FROM rides WHERE id = 1) AS line
                    FROM places
                ) AS places
                WHERE ST_Distance(line, place) < 100 ORDER BY 2
                """,
                as: (Int, Double).self
            )
            .fetchAll(db)
            #expect(value.arrivals.map(\.id) == plain.map(\.0))
            for (arrival, row) in zip(value.arrivals, plain) {
                #expect(abs(try #require(arrival.time) - row.1) < 0.01)
            }
        }
    }

    @Test func generatesTheSQLInTheComment() {
        let path = Geometry<LineString>([
            Coordinate(latitude: 41, longitude: 2), Coordinate(latitude: 42, longitude: 2),
        ])
        let line = "ST_Transform(\(path.queryFragment.debugDescription), 32631)"
        let place = #"ST_Transform("places"."location", 32631)"#
        let timed = """
            CASE WHEN ST_Length(\(line)) > 0 AND ST_Length(\(line)) < 1e999 \
            THEN ST_AddMeasure(\(line), 32400.0, 36000.0) END
            """
        let time = """
            (SELECT CASE WHEN ST_Length(\(timed)) > 0 AND ST_Length(\(timed)) < 1e999 \
            THEN ST_InterpolatePoint(\(timed), "g2") END FROM (SELECT \(place) AS "g2"))
            """
        #expect(
            Arrival.all(along: path, from: 32_400, to: 36_000).query.debugDescription == """
                SELECT "places"."id" AS "id", "places"."name" AS "name", "places"."location" AS "location", \
                \(time) AS "time"
                FROM "places"
                WHERE ((ST_Distance(\(line), \(place))) < (100.0))
                ORDER BY \(time)
                """
        )
    }

    private func times(departure hour: Double, pace: Pace) throws -> ArrivalTimes.Value {
        try withDatabase { try ArrivalTimes(departure: hour * 3_600, pace: pace).fetch($0) }
    }
}
