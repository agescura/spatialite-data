import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct PausesTests {
    @Test(arguments: [
        (1.0, ["La Boqueria", nil, "Catedral", "Sagrada Família"], [5.0, 1, 3, 4]),
        (2, ["La Boqueria", "Catedral", "Sagrada Família"], [5, 3, 4]),
        (4, ["La Boqueria", "Sagrada Família"], [5, 4]),
    ])
    func findsTheStops(atLeast minutes: Double, places: [String?], lengths: [Double]) throws {
        let pauses = try value(minutes: minutes).pauses
        #expect(pauses.map(\.place) == places)
        #expect(pauses.map(\.pause.minutes) == lengths)
    }

    @Test func eachStopIsWhereTheBicycleWas() throws {
        for row in try value(minutes: 2).pauses {
            let place = try #require(row.place)
            let location = try #require(row.pause.location).coordinates
            let meters = try withDatabase { db in
                try Place.where { $0.name.eq(place) }.select { $0.location.distance(to: location.point) }.fetchOne(db)
            }
            // The telephone was up to 4 meters wrong.
            #expect(try #require(meters) < 4)
        }
    }

    // The same without SQL: position by position.
    @Test func theSpeedsAreTheOnesOfThePositions() throws {
        let pieces = try value(minutes: 2).pieces
        let positions = DeliveryTrack.positions
        #expect(pieces.count == positions.count - 1)
        #expect(pieces.map(\.id) == Array(1..<positions.count))
        try withDatabase { db in
            for (index, piece) in pieces.enumerated() {
                let (start, end) = (positions[index], positions[index + 1])
                #expect(piece.start == start.measure)
                #expect(piece.end == end.measure)
                #expect(piece.location?.coordinates == start.coordinate)
                let distance = start.coordinate.point.distance(to: end.coordinate.point)
                let meters = try #sql("SELECT \(distance)", as: Double.self).fetchOne(db) ?? 0
                #expect(abs((piece.metersPerSecond ?? -1) - meters / 30) < 0.000_001)
            }
        }
    }

    // With lag() and another way to put the pieces together: a stop starts where the piece before is fast.
    @Test(arguments: [1.0, 2, 4])
    func isWhatThePlainSQLSays(minutes: Double) throws {
        try withDatabase { db in
            let plain = try #sql(
                """
                WITH RECURSIVE numbers(n) AS (
                    SELECT 1 UNION ALL SELECT n + 1 FROM numbers
                    WHERE n < (SELECT ST_NumPoints(path) FROM deliveries WHERE id = 1)
                ), positions AS (
                    SELECT n, ST_PointN(path, n) AS p FROM numbers, deliveries WHERE id = 1
                ), pieces AS (
                    SELECT n, ST_M(p) AS seconds, lead(ST_M(p)) OVER (ORDER BY n) AS nextSeconds,
                        ST_Distance(CastToXY(p), CastToXY(lead(p) OVER (ORDER BY n)), 1) AS meters
                    FROM positions
                ), slow AS (
                    SELECT *, meters < 0.5 * (nextSeconds - seconds) AS isSlow FROM pieces WHERE nextSeconds IS NOT NULL
                ), marked AS (
                    SELECT *, isSlow AND NOT ifnull(lag(isSlow) OVER (ORDER BY n), 0) AS isFirst FROM slow
                ), stops AS (
                    SELECT *, sum(isFirst) OVER (ORDER BY n) AS stop FROM marked
                )
                SELECT min(n), min(seconds), max(nextSeconds) FROM stops WHERE isSlow
                GROUP BY stop HAVING max(nextSeconds) - min(seconds) >= 60 * \(minutes) ORDER BY 1
                """,
                as: (Int, Double, Double).self
            )
            .fetchAll(db)
            let pauses = try PauseAtPlace.all(of: 1, minutes: minutes).fetchAll(db).map(\.pause)
            #expect(pauses.map(\.id) == plain.map(\.0))
            #expect(pauses.map(\.start) == plain.map(\.1))
            #expect(pauses.map(\.end) == plain.map(\.2))
        }
    }

    @Test func aTrackThatDoesNotExistHasNoStops() throws {
        try withDatabase { db in
            let value = try DeliveryPauses(id: 7).fetch(db)
            #expect(value.delivery == nil)
            #expect(value.pieces.isEmpty)
            #expect(value.pauses.isEmpty)
        }
    }

    @Test func generatesTheSQLInTheComment() {
        let path = #""deliveries"."path""#
        let number = #""recordedPositions"."number""#
        func columns(_ number: String) -> String {
            """
            \(number) AS "number", ST_M(ST_PointN(\(path), \(number))) AS "time", \
            CastToXY(ST_PointN(\(path), \(number))) AS "location"
            """
        }
        #expect(
            RecordedPosition.all(of: 1).query.debugDescription == """
                SELECT \(columns("1"))
                FROM "deliveries"
                WHERE (("deliveries"."id") = (1))
                  UNION ALL
                SELECT \(columns("(\(number)) + (1)"))
                FROM "recordedPositions"
                JOIN "deliveries" ON ("deliveries"."id") = (1)
                WHERE ((\(number)) < (ST_NPoints(\(path))))
                """
        )
        #expect(
            TrackPiece.betweenPositions.query.debugDescription == """
                SELECT \(number) AS "id", "recordedPositions"."time" AS "start", "nexts"."time" AS "end", \
                "recordedPositions"."location" AS "location", \
                ST_Distance("recordedPositions"."location", "nexts"."location", 1) \
                / nullif("nexts"."time" - "recordedPositions"."time", 0) AS "metersPerSecond"
                FROM "recordedPositions"
                JOIN "recordedPositions" AS "nexts" ON ("nexts"."number") = ((\(number)) + (1))
                """
        )
        #expect(
            SlowPiece.numbered.query.debugDescription == """
                SELECT "trackPieces"."id" AS "id", \
                "trackPieces"."id" - row_number() OVER (ORDER BY "trackPieces"."id") AS "stop", \
                "trackPieces"."start" AS "start", "trackPieces"."end" AS "end", \
                "trackPieces"."location" AS "location"
                FROM "trackPieces"
                WHERE (("trackPieces"."metersPerSecond") < (0.5))
                """
        )
        #expect(
            Pause.atLeast(minutes: 2).query.debugDescription == """
                SELECT min("slowPieces"."id") AS "id", min("slowPieces"."start") AS "start", \
                max("slowPieces"."end") AS "end", \
                ST_Centroid(CastToMultiPoint(ST_Collect("slowPieces"."location"))) AS "location"
                FROM "slowPieces"
                GROUP BY "slowPieces"."stop"
                HAVING (max("slowPieces"."end") - min("slowPieces"."start") >= 120.0)
                """
        )
        let sql = PauseAtPlace.all(of: 1, minutes: 2).query.debugDescription
        #expect(sql.hasPrefix(#"WITH "recordedPositions" AS ("#))
        #expect(sql.contains(#"WHERE ((ST_Distance("places"."location", "pauses"."location", 1)) < (100.0))"#))
        #expect(sql.hasSuffix("FROM \"pauses\"\nORDER BY \"pauses\".\"id\""))
    }

    private func value(minutes: Double) throws -> DeliveryPauses.Value {
        try withDatabase { try DeliveryPauses(minutes: minutes).fetch($0) }
    }
}
