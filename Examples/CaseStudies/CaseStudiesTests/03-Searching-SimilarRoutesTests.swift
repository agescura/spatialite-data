import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct SimilarRoutesTests {
    @Test(arguments: [
        (SampleTrack.down, 3), (.up, nil), (.detour, nil), (.elsewhere, nil),
    ] as [(SampleTrack, Route.ID?)])
    func findsTheRouteThatWasFollowed(track: SampleTrack, id: Route.ID?) throws {
        try withDatabase { db in
            let routes = try Route.similar(to: track.path).fetchAll(db)
            #expect(routes.count == 3)
            #expect(routes.first { $0.isTheSame }?.id == id)
        }
    }

    @Test func theDirectionOnlyMattersIfTheyWalkTogether() throws {
        try withDatabase { db in
            let rambla = try #require(
                try Route.similar(to: SampleTrack.up.path).fetchAll(db).first { $0.id == 3 }
            )
            #expect(try #require(rambla.apartInAnyDirection) < 50)
            #expect(try #require(rambla.apart) > 1_000)
        }
    }

    // GEOSDensify adds points to the lines, because ST_FrechetDistance only looks at them.
    @Test(arguments: SampleTrack.allCases)
    func measuresTheSameAsThePlainSQL(track: SampleTrack) throws {
        try withDatabase { db in
            let routes = try Route.similar(to: track.path).fetchAll(db)
            let plain = try #sql(
                """
                SELECT
                    id,
                    ST_FrechetDistance(GEOSDensify(ST_Transform(path, 32631), 10), GEOSDensify(track, 10)),
                    ST_HausdorffDistance(ST_Transform(path, 32631), track)
                FROM routes, (SELECT ST_Transform(GeomFromText(\(text(track.path)), 4326), 32631) AS track)
                ORDER BY 2
                """,
                as: (Int, Double, Double).self
            )
            .fetchAll(db)
            #expect(routes.map(\.id) == plain.map(\.0))
            for (route, row) in zip(routes, plain) {
                #expect(abs(try #require(route.apart) - row.1) < 0.01)
                #expect(abs(try #require(route.apartInAnyDirection) - row.2) < 0.01)
            }
        }
    }

    @Test func generatesTheSQLInTheComment() {
        let path = SampleTrack.elsewhere.path
        let track = "ST_Transform(\(path.queryFragment.debugDescription), 32631)"
        let line = #"ST_Transform("routes"."path", 32631)"#
        let apart = """
            (SELECT CASE WHEN ST_NumPoints("g1") + ST_Length("g1") / 10.0 < 1024 \
            AND ST_NumPoints(\(track)) + ST_Length(\(track)) / 10.0 < 1024 \
            THEN ST_FrechetDistance(GEOSDensify("g1", 10.0), GEOSDensify(\(track), 10.0)) END \
            FROM (SELECT \(line) AS "g1"))
            """
        #expect(
            Route.similar(to: path).query.debugDescription == """
                SELECT "routes"."id" AS "id", "routes"."name" AS "name", "routes"."path" AS "path", \
                \(apart) AS "apart", (SELECT CASE WHEN ST_Intersects("g1", \(track)) BETWEEN 0 AND 1 \
                THEN ST_HausdorffDistance("g1", \(track)) END \
                FROM (SELECT \(line) AS "g1")) AS "apartInAnyDirection"
                FROM "routes"
                ORDER BY \(apart) ASC NULLS LAST
                """
        )
    }

    private func text(_ line: Geometry<LineString>) -> String {
        "LINESTRING(\(line.coordinates.map { "\($0.longitude) \($0.latitude)" }.joined(separator: ", ")))"
    }
}
