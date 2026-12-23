import Dependencies
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct ElevationTests {
    @Test(arguments: [(1, 174.0, 10.0, 262.0), (2, 128, 158, 173)])
    func addsUpTheClimbs(id: Hike.ID, ascent: Double, descent: Double, highest: Double) throws {
        try withDatabase { db in
            let profile = ElevationProfile(try #require(try Hike.projectedPath(id: id).fetchOne(db)))
            #expect(abs(profile.ascent - ascent) < 0.001)
            #expect(abs(profile.descent - descent) < 0.001)
            #expect(abs(profile.highest - highest) < 0.001)
        }
    }

    @Test(arguments: [1, 2])
    func measuresAlmostTheSameAsTheEllipsoid(id: Hike.ID) throws {
        try withDatabase { db in
            let profile = ElevationProfile(try #require(try Hike.projectedPath(id: id).fetchOne(db)))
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
            let profile = ElevationProfile(try #require(try Hike.projectedPath(id: 1).fetchOne(db)))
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
        #expect(
            Hike.projectedPath(id: 1).query.debugDescription == """
                SELECT ST_Transform("hikes"."path", 25831)
                FROM "hikes"
                WHERE (("hikes"."id") = (1))
                """
        )
    }

    private func withDatabase(_ operation: (Database) throws -> Void) throws {
        try withDependencies {
            try $0.bootstrapDatabase()
        } operation: {
            @Dependency(\.defaultDatabase) var database
            try database.read(operation)
        }
    }
}
