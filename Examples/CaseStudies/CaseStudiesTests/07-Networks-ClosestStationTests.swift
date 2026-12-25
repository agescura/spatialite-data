import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct ClosestStationTests {
    @Test func everyCornerHasAStation() throws {
        let served = try served()
        #expect(served.stations.count == 5)
        #expect(served.corners.map(\.id) == Array(1...49))
        for station in served.stations {
            let corner = served.corners.first { $0.id == station.cornerID }
            #expect(corner?.stationID == station.id)
            #expect(corner?.minutes == 0)
            #expect(corner?.stationInAStraightLineID == station.id)
        }
    }

    @Test func theWalkIsNotAStraightLine() throws {
        #expect(try served().corners.contains { $0.stationID != $0.stationInAStraightLineID })
    }

    // The plain SQL looks for one route at a time.
    @Test func noOtherStationTakesLess() throws {
        try withDatabase { db in
            let served = try ServedCorners().fetch(db)
            for corner in served.corners {
                let minutes = try served.stations.map { station -> Double in
                    guard station.cornerID != corner.id else { return 0 }
                    let minutes = try #sql(
                        """
                        SELECT max(Cost) FROM routing_streets_network
                        WHERE NodeFrom = \(station.cornerID) AND NodeTo = \(corner.id)
                        """,
                        as: Double?.self
                    )
                    .fetchOne(db)
                    return try #require(minutes ?? nil)
                }
                #expect(corner.minutes == minutes.min())
                // If two of them take the same time, it is the first one.
                let best = try #require(minutes.firstIndex(of: corner.minutes))
                #expect(corner.stationID == served.stations[best].id)
            }
        }
    }

    @Test func theStraightLineIsTheOneOfThePlainSQL() throws {
        try withDatabase { db in
            let served = try ServedCorners().fetch(db)
            let plain = try #sql(
                """
                SELECT corner, station, min(meters) FROM (
                    SELECT corners.id AS corner, stations.id AS station,
                        ST_Distance(corners.location, entrances.location, 1) AS meters
                    FROM corners, stations, corners AS entrances
                    WHERE entrances.id = stations.cornerID
                ) GROUP BY corner ORDER BY corner
                """,
                as: (Int, Int, Double).self
            )
            .fetchAll(db)
            #expect(served.corners.map(\.stationInAStraightLineID) == plain.map(\.1))
        }
    }

    @Test func withoutStationsThereIsNothing() throws {
        try withDatabaseWriter { database in
            try database.write { try Station.delete().execute($0) }
            #expect(try database.read { try ServedCorners().fetch($0) } == ServedCorners.Value())
        }
    }

    @Test func generatesTheSQLInTheComment() {
        let stations = [
            Station(id: 1, name: "Passeig de Gràcia", cornerID: 22),
            Station(id: 2, name: "Diagonal", cornerID: 43),
        ]
        var query = oneLine(ServedCorner.all(for: stations).query)
        for station in stations {
            query = query.replacingOccurrences(
                of: oneLine(Street.minutes(from: station.cornerID)), with: "minutes"
            )
        }
        #expect(
            query == """
                WITH "walks" AS (SELECT 1 AS "stationID", * FROM (minutes) \
                UNION ALL SELECT 2 AS "stationID", * FROM (minutes)), "stationsOfEachCorner" AS ( \
                SELECT *, row_number() OVER ( \
                PARTITION BY "cornerID" ORDER BY "minutes", "stationID" ) AS "position" FROM "walks" ) \
                SELECT "corners"."id", "corners"."location", "stationID", "minutes", (\
                SELECT "stations"."id" FROM "stations" \
                JOIN "corners" AS "entrances" ON ("stations"."cornerID") = ("entrances"."id") \
                ORDER BY ST_Distance("entrances"."location", "corners"."location", 1), "stations"."id" \
                LIMIT 1) FROM "corners" \
                JOIN "stationsOfEachCorner" ON "cornerID" = "corners"."id" AND "position" = 1 \
                ORDER BY "corners"."id"
                """
        )
    }

    private func served() throws -> ServedCorners.Value {
        try withDatabase { try ServedCorners().fetch($0) }
    }

    private func oneLine(_ query: QueryFragment) -> String {
        query.debugDescription.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
