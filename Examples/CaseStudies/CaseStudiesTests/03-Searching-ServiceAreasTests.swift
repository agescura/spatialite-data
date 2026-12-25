import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct ServiceAreasTests {
    @Test func eachPlaceHasItsArea() throws {
        try withDatabase { db in
            let divided = try ServiceAreas().fetch(db)
            #expect(divided.areas.map(\.id).sorted() == Array(1...8))
            #expect(divided.areas.map(\.squareMeters) == divided.areas.map(\.squareMeters).sorted(by: >))
        }
    }

    // The plain SQL looks for the closest place to each point of a grid, without the areas.
    @Test func thePlaceOfAnAreaIsTheClosestOne() throws {
        try withDatabase { db in
            let areas = try ServiceAreas().fetch(db).areas
            for row in 0..<6 {
                for column in 0..<6 {
                    let latitude = 41.3805 + Double(row) * 0.0061
                    let longitude = 2.1637 + Double(column) * 0.0047
                    let closest = try #sql(
                        """
                        SELECT id FROM places
                        ORDER BY ST_Distance(
                            ST_Transform(location, 32631),
                            ST_Transform(MakePoint(\(longitude), \(latitude), 4326), 32631)
                        )
                        LIMIT 1
                        """,
                        as: Int.self
                    )
                    .fetchOne(db)
                    let point = Geometry<Point>(Coordinate(latitude: latitude, longitude: longitude))
                    let owners = try areas.filter { area in
                        try #sql("SELECT \(area.boundary.contains(point))", as: Bool.self).fetchOne(db) == true
                    }
                    #expect(owners.map(\.id) == [closest])
                }
            }
        }
    }

    @Test func theTrianglesAreTheOnesOfThePlainSQL() throws {
        try withDatabase { db in
            let triangles = try ServiceAreas().fetch(db).triangles
            let count = try #sql(
                """
                SELECT ST_NumGeometries(DelaunayTriangulation(ST_Collect(ST_Transform(location, 32631))))
                FROM places
                """,
                as: Int.self
            )
            .fetchOne(db)
            #expect(triangles.count == count)
            #expect(triangles.allSatisfy { $0.coordinates.map(\.count) == [4] })
        }
    }

    @Test func generatesTheSQLInTheComment() {
        let points = #"CastToMultiPoint(ST_Collect(ST_Transform("places"."location", 32631)))"#
        let side = #"max(MbrMaxX("g1") - MbrMinX("g1"), MbrMaxY("g1") - MbrMinY("g1"))"#
        #expect(
            Place.dividedMap(margin: 1_000).query.debugDescription == """
                SELECT ST_Transform((SELECT CASE WHEN \(side) > 0 \
                THEN VoronojDiagram("g1", 0, 100000.0 / \(side)) END \
                FROM (SELECT \(points) AS "g1")), 4326) AS "cells", \
                ST_Transform(DelaunayTriangulation(\(points)), 4326) AS "triangles"
                FROM "places"
                """
        )
    }
}
