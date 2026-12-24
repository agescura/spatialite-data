import SQLiteData
import Testing

@testable import CaseStudies

struct OnTheWayTests {
    @Test func thePlacesAreInTheOrderOfTheRoute() throws {
        let sections = try sections(routeID: 3, meters: 750)
        #expect(sections.map(\.name) == [0, 500])
        #expect(
            sections.map { Set($0.map(\.name)) } == [
                ["Plaça de Catalunya", "Casa Batlló", "Palau de la Música"],
                ["Catedral", "La Boqueria"],
            ]
        )
        let positions = sections.flatMap { $0.map(\.position) }.map { $0 ?? -1 }
        #expect(positions == positions.sorted())
        #expect(zip(positions, [0, 0, 117, 505, 595]).allSatisfy { abs($0 - $1) < 1 })
    }

    @Test(
        arguments: [
            (1, 750, ["La Boqueria"]),
            (1, 100, []),
            (2, 100, ["Plaça de les Glòries"]),
            (3, 101, ["Plaça de Catalunya", "La Boqueria"]),
        ] as [(Route.ID, Double, [String])]
    )
    func thePlacesAreNearTheRoute(routeID: Route.ID, meters: Double, names: [String]) throws {
        let places = try sections(routeID: routeID, meters: meters).flatMap(Array.init)
        #expect(places.map(\.name) == names)
        #expect(places.allSatisfy { $0.distance <= meters })
    }

    @Test func generatesTheSQLInTheComment() throws {
        let line = #"ST_Transform("routes"."path", 32631)"#
        let place = #"ST_Transform("places"."location", 32631)"#
        let position = """
            (ST_Length(\(line)) * CASE WHEN ST_Intersects(\(line), \(place)) IN (0, 1) \
            THEN Line_Locate_Point(\(line), \(place)) END)
            """
        let latitude = #"max(abs(MbrMinY("routes"."path")), abs(MbrMaxY("routes"."path")))"#
        let frame = """
            ST_Expand("routes"."path", \
            ifnull(CASE WHEN MbrMaxX("routes"."path") - MbrMinX("routes"."path") < 180 \
            THEN degrees(asin(0.000118381693557182 / cos(radians(\(latitude))))) END, 360))
            """
        // The other statements are the ones of SpatiaLite and of its index.
        let statement = try withDatabase { db in
            var statements: [String] = []
            db.trace { statements.append($0.expandedDescription) }
            defer { db.trace(options: []) }
            _ = try PlacesOnTheWay(routeID: 3, meters: 750).fetch(db)
            return statements.first { $0.hasPrefix(#"SELECT "places""#) }
        }
        #expect(
            statement == """
                SELECT "places"."id" AS "id", "places"."name" AS "name", "places"."location" AS "location", \
                \(position) AS "position", ST_Distance(\(line), \(place)) AS "distance", \
                (floor(\(position) / 500.0) * 500.0)
                FROM "places"
                JOIN "routes" ON (("places"."rowid" IN (\
                SELECT "pkid" FROM (SELECT \(frame) AS "frame" \
                UNION ALL SELECT ShiftCoords(\(frame), 360, 0) AS "frame" \
                UNION ALL SELECT ShiftCoords(\(frame), -360, 0) AS "frame") CROSS JOIN "idx_places_location" \
                WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12 \
                AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12\
                ) AND "places"."rowid" IS NOT NULL)) \
                AND (CASE WHEN MbrMaxX(\(place)) + MbrMaxX(\(line)) < 1e999 \
                THEN ST_Distance(\(place), \(line)) <= 750.0 ELSE 0 END)
                WHERE (("routes"."id") IN ((3)))
                ORDER BY (floor(\(position) / 500.0) * 500.0), \(position)
                """
        )
    }

    private func sections(routeID: Route.ID, meters: Double) throws -> PlacesOnTheWay.Value {
        try withDatabase { db in
            try PlacesOnTheWay(routeID: routeID, meters: meters).fetch(db)
        }
    }
}
