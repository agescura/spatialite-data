import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct TimedTrackTests {
    // The first two points are 4 minutes apart.
    @Test func calculatesWhereItWasBetweenTwoPoints() throws {
        let position = try #require(try ride(minutes: 1).moment?.position).coordinates
        #expect(abs(position.coordinate.latitude - 41.385675) < 0.000_001)
        #expect(abs(position.coordinate.longitude - 2.1704) < 0.000_001)
        #expect(position.date == Ride.start + 60)
    }

    @Test(arguments: [0.0, 2, 8, 15, 22, 32])
    func isWhereThePlainSQLSays(minutes: Double) throws {
        try withDatabase { db in
            let position = try #require(try RideAtATime(minutes: minutes).fetch(db).moment?.position)
            let time = (Ride.start + minutes * 60).timeIntervalSince1970
            let (longitude, latitude) = try #require(
                try #sql(
                    """
                    SELECT ST_X(position), ST_Y(position)
                    FROM (SELECT ST_TrajectoryInterpolatePoint(path, \(time)) AS position FROM rides WHERE id = 1)
                    """,
                    as: (Double, Double).self
                )
                .fetchOne(db)
            )
            #expect(abs(position.coordinates.coordinate.longitude - longitude) < 0.000_000_1)
            #expect(abs(position.coordinates.coordinate.latitude - latitude) < 0.000_000_1)
        }
    }

    @Test(arguments: [(0.0, 0), (2, 0), (8, 2), (15, 3), (22, 5), (32, 7)])
    func thePointsThatWereRecordedUntilThen(minutes: Double, count: Int) throws {
        let done = try ride(minutes: minutes).moment?.done?.coordinates ?? []
        #expect(done.joined().count == count)
        #expect(done.joined().allSatisfy { $0.date <= Ride.start + minutes * 60 })
    }

    @Test(arguments: [-1.0, 33])
    func beforeAndAfterTheRideThereIsNoPosition(minutes: Double) throws {
        #expect(try ride(minutes: minutes).moment?.position == nil)
    }

    @Test func thePlacesAreInTheOrderOfTheRide() throws {
        let places = try ride(minutes: 0).places
        #expect(places.map(\.id) == [1, 2, 3, 4, 6, 7])
        let minutes = places.map { (($0.time ?? 0) - Ride.start.timeIntervalSince1970) / 60 }
        for (minute, expected) in zip(minutes, [0.0, 4, 16, 19, 27, 32]) {
            #expect(abs(minute - expected) < 0.1)
        }
    }

    @Test func nobodyKnowsWhereItWasWithAWrongClock() throws {
        try withDatabase { db in
            for minutes in [0.0, 2, 8, 15] {
                let good = try #require(try RideAtATime(id: 1, minutes: minutes).fetch(db).moment)
                #expect(good.isInOrder)
                #expect(good.position != nil)
                let wrong = try #require(try RideAtATime(id: 2, minutes: minutes).fetch(db).moment)
                #expect(!wrong.isInOrder)
                #expect(wrong.position == nil)
                #expect(wrong.line == nil)
            }
            // La Boqueria was before the Catedral.
            #expect(try RideAtATime(id: 2).fetch(db).places.map(\.id) == [1, 3, 2, 4, 6, 7])
            let plain = try #sql(
                """
                SELECT ST_IsValidTrajectory(path), ST_TrajectoryInterpolatePoint(path, ST_MinM(path) + 120) IS NULL
                FROM rides ORDER BY id
                """,
                as: (Bool, Bool).self
            )
            .fetchAll(db)
            #expect(plain.map(\.0) == [true, false])
            #expect(plain.map(\.1) == [false, true])
        }
    }

    @Test func generatesTheSQLInTheComment() {
        #expect(
            Ride.moment(id: 1, time: Date(timeIntervalSince1970: 60)).query.debugDescription == """
                SELECT ST_IsValidTrajectory("rides"."path") = 1 AS "isInOrder", \
                CASE WHEN 60.0 BETWEEN ST_MinM("rides"."path") AND ST_MaxM("rides"."path") \
                THEN ST_TrajectoryInterpolatePoint("rides"."path", 60.0) END AS "position", \
                ST_CollectionExtract(ST_LocateBetween("rides"."path", 1790000000.0, 60.0), 2) AS "done"
                FROM "rides"
                WHERE (("rides"."id") = (1))
                """
        )
        let path = Geometry<LineStringM>([
            MeasuredCoordinate(Coordinate(latitude: 41, longitude: 2), measure: 1),
            MeasuredCoordinate(Coordinate(latitude: 42, longitude: 2), measure: 2),
        ])
        let line = "ST_Transform(\(path.queryFragment.debugDescription), 32631)"
        let place = #"ST_Transform("places"."location", 32631)"#
        let time = """
            (SELECT CASE WHEN ST_Length(\(line)) > 0 AND ST_Length(\(line)) < 1e999 \
            THEN ST_InterpolatePoint(\(line), "g2") END FROM (SELECT \(place) AS "g2"))
            """
        #expect(
            Place.passed(by: path).query.debugDescription == """
                SELECT "places"."id" AS "id", "places"."name" AS "name", \(time) AS "time"
                FROM "places"
                WHERE ((ST_Distance(\(line), \(place))) < (100.0))
                ORDER BY \(time)
                """
        )
    }

    private func ride(minutes: Double) throws -> RideAtATime.Value {
        try withDatabase { try RideAtATime(minutes: minutes).fetch($0) }
    }
}
