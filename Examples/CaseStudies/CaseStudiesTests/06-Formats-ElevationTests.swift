import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct ElevationTests {
    @Test(arguments: [(1, 174.0, 10.0, 262.0), (2, 128, 158, 173)])
    func addsUpTheClimbs(id: Hike.ID, ascent: Double, descent: Double, highest: Double) throws {
        try withDatabase { db in
            let hike = try #require(try Hike.measured(id: id).fetchOne(db))
            #expect(abs(hike.ascent - ascent) < 0.001)
            #expect(abs(hike.descent - descent) < 0.001)
            #expect(abs(hike.highest - highest) < 0.001)
        }
    }

    @Test(arguments: [1, 2])
    func measuresAlmostTheSameAsTheEllipsoid(id: Hike.ID) throws {
        try withDatabase { db in
            let profile = ElevationProfile(try #require(try Hike.measured(id: id).fetchOne(db)).path)
            let geodesic = try #require(
                try Hike
                    .where { $0.id.eq(id) }
                    .select { #sql("ST_Length(\($0.path), 1)", as: Double.self) }
                    .fetchOne(db)
            )
            #expect(abs(profile.meters - geodesic) < geodesic / 1000)
        }
    }

    @Test func thePauseDoesNotCount() throws {
        try withDatabase { db in
            let profile = ElevationProfile(try #require(try Hike.measured(id: 1).fetchOne(db)).path)
            #expect(profile.samples.map(\.part) == [0, 0, 0, 1, 1, 1, 1])
            #expect(profile.samples[2].meters == profile.samples[3].meters)
        }
    }

    @Test func readsTheHikesAsTheyWereStored() throws {
        try withDatabase { db in
            let hike = try #require(try Hike.find(1).fetchOne(db))
            #expect(hike.path.coordinates.map(\.count) == [3, 4])
            #expect(hike.path.coordinates.first?.last?.elevation == 182)
        }
    }

    @Test func generatesTheSQLInTheComment() {
        func sum(_ height: String) -> String {
            """
            (WITH RECURSIVE "parts"("part") AS (\
            SELECT 1 UNION ALL SELECT "part" + 1 FROM "parts" WHERE "part" < ST_NumGeometries("hikes"."path")) \
            SELECT sum(\(height)(ST_GeometryN("hikes"."path", "part"))) FROM "parts")
            """
        }
        #expect(
            Hike.measured(id: 1).query.debugDescription == """
                SELECT ST_Transform("hikes"."path", 25831) AS "path", \(sum("UphillHeight")) AS "ascent", \
                \(sum("DownhillHeight")) AS "descent", ST_MaxZ("hikes"."path") AS "highest"
                FROM "hikes"
                WHERE (("hikes"."id") = (1))
                """
        )
    }
}
