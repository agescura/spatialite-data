import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct TimedHikeTests {
    // The first two points are 8 minutes apart, and the second one is 35 meters higher.
    @Test func calculatesThePositionAndTheElevation() throws {
        let position = try #require(try moment(hike: 1, minutes: 4).position).coordinates
        #expect(abs(position.coordinate.latitude - 41.3698) < 0.000_001)
        #expect(abs(position.coordinate.longitude - 2.1527) < 0.000_001)
        #expect(abs(position.elevation - 62.5) < 0.001)
        #expect(position.date == TimedHike.start + 240)
    }

    @Test(arguments: [(1, 0.0), (1, 4), (1, 18), (1, 25), (1, 35), (1, 38), (2, 10), (2, 18), (2, 25), (2, 35)])
    func isWhatThePlainSQLSays(id: TimedHike.ID, minutes: Double) throws {
        try withDatabase { db in
            let time = TimedHike.start + minutes * 60
            let position = try #require(
                try TimedHike.moment(id: id, time: time).fetchOne(db)?.position
            )
            .coordinates
            let (longitude, latitude, elevation) = try #require(
                try #sql(
                    """
                    SELECT ST_X(position), ST_Y(position), ST_Z(position) FROM (
                        SELECT ST_TrajectoryInterpolatePoint(path, \(time.timeIntervalSince1970)) AS position
                        FROM timedHikes WHERE id = \(id)
                    )
                    """,
                    as: (Double, Double, Double).self
                )
                .fetchOne(db)
            )
            #expect(abs(position.coordinate.longitude - longitude) < 0.000_000_1)
            #expect(abs(position.coordinate.latitude - latitude) < 0.000_000_1)
            #expect(abs(position.elevation - elevation) < 0.001)
        }
    }

    // It goes from 45 up to 80, down to 72, and up to 120 and 173.
    @Test(arguments: [
        (0.0, 0.0, 0.0), (4, 17.5, 0), (8, 35, 0), (10.5, 35, 4), (13, 35, 8), (17.5, 59, 8), (22, 83, 8), (38, 136, 8),
    ])
    func addsUpWhatItGoesUpAndDown(minutes: Double, up: Double, down: Double) throws {
        let moment = try moment(hike: 1, minutes: minutes)
        #expect(abs(moment.metersUp - up) < 0.001)
        #expect(abs(moment.metersDown - down) < 0.001)
    }

    @Test func theLineGrowsWithTheTime() throws {
        let points = try [0.0, 4, 10, 18, 25, 35].map { try moment(hike: 1, minutes: $0).line.coordinates.count }
        #expect(points == [2, 2, 3, 4, 5, 5])
    }

    @Test(arguments: [(1, 39.0), (2, 4), (2, 36)])
    func beforeAndAfterTheHikeThereIsNobody(id: TimedHike.ID, minutes: Double) throws {
        #expect(try moment(hike: id, minutes: minutes).position == nil)
    }

    @Test func theHikesAreTrajectories() throws {
        try withDatabase { db in
            let areTrajectories = try TimedHike.select { $0.path.isTrajectory() }.fetchAll(db)
            #expect(areTrajectories == [true, true])
        }
    }

    @Test func generatesTheSQLInTheComment() {
        let path = #""timedHikes"."path""#
        let start = TimedHike.start.timeIntervalSince1970
        let time = start + 60
        let done = "ST_CollectionExtract(ST_LocateBetween(\(path), \(start), \(time)), 2)"
        func sum(_ height: String) -> String {
            """
            (SELECT (WITH RECURSIVE "parts"("part") AS (\
            SELECT 1 UNION ALL SELECT "part" + 1 FROM "parts" WHERE "part" < ST_NumGeometries("g1")) \
            SELECT sum(\(height)(ST_GeometryN("g1", "part"))) FROM "parts") FROM (SELECT \(done) AS "g1"))
            """
        }
        #expect(
            TimedHike.moment(id: 1, time: TimedHike.start + 60).query.debugDescription == """
                SELECT ST_StartPoint(\(path)) AS "start", \
                CASE WHEN \(time) BETWEEN ST_MinM(\(path)) AND ST_MaxM(\(path)) \
                THEN ST_TrajectoryInterpolatePoint(\(path), \(time)) END AS "position", \
                \(done) AS "done", \(sum("UphillHeight")) AS "ascent", \(sum("DownhillHeight")) AS "descent"
                FROM "timedHikes"
                WHERE (("timedHikes"."id") = (1))
                """
        )
    }

    private func moment(hike id: TimedHike.ID, minutes: Double) throws -> HikeMoment {
        try withDatabase { db in
            try #require(try HikeAtATime(hikeID: id, minutes: minutes).fetch(db).moment)
        }
    }
}
