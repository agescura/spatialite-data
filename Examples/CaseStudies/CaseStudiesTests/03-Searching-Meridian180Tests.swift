import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct Meridian180Tests {
    @Test func aBoxHasTheTwoSides() throws {
        #expect(
            try names(.box) == ["Suva", "Levuka", "Savusavu", "Labasa", "Taveuni", "Vanua Balavu", "Lakeba"]
        )
    }

    @Test func findsWhatIsAroundALineThatCrosses() throws {
        #expect(try names(.ferry) == ["Suva", "Levuka", "Vanua Balavu"])
    }

    @Test func findsWhatIsAroundAPoint() throws {
        #expect(try names(.taveuni) == ["Savusavu", "Labasa", "Taveuni"])
    }

    // Without the two rectangles, the box is the rest of the world.
    @Test func aRectangleOfTheLongitudesFindsTheOthers() throws {
        try withDatabase { db in
            let wrong = try #sql(
                """
                SELECT name FROM ports
                WHERE MbrIntersects(location, BuildMbr(178, -18.5, -178.5, -16, 4326))
                ORDER BY id
                """,
                as: String.self
            )
            .fetchAll(db)
            #expect(wrong == ["Nadi", "Port Vila"])
        }
    }

    // A turn more for the longitudes of one side, and the whole search is at the same side.
    @Test(arguments: [
        (PortSearch.box, "x BETWEEN 178 AND 181.5 AND y BETWEEN -18.5 AND -16"),
        (.taveuni, "ST_Distance(location, MakePoint(-179.985, -16.78, 4326), 1) <= 100000"),
    ])
    func isWhatThePlainSQLSays(search: PortSearch, condition: String) throws {
        try withDatabase { db in
            let plain = try #sql(
                """
                SELECT name FROM (
                    SELECT id, name, location, ST_Y(location) AS y,
                        ST_X(location) + CASE WHEN ST_X(location) < 0 THEN 360 ELSE 0 END AS x
                    FROM ports
                )
                WHERE \(raw: condition)
                ORDER BY id
                """,
                as: String.self
            )
            .fetchAll(db)
            #expect(try Port.found(by: search).fetchAll(db).map(\.name) == plain)
        }
    }

    // The rectangles are bigger than what is really close, but nothing that is close is missing.
    @Test func nothingCloseToTheFerryIsMissing() throws {
        try withDatabase { db in
            let line = Port.ferry.coordinates
                .map { "\($0.longitude < 0 ? $0.longitude + 360 : $0.longitude) \($0.latitude)" }
                .joined(separator: ", ")
            let close = try #sql(
                """
                SELECT name FROM (
                    SELECT id, name, GeomFromText(\(bind: "LINESTRING(\(line))"), 4326) AS line,
                        ShiftCoords(location, CASE WHEN ST_X(location) < 0 THEN 360 ELSE 0 END, 0) AS place
                    FROM ports
                )
                WHERE ifnull(ST_Distance(ST_ClosestPoint(line, place), place, 1), 0) <= 20000
                ORDER BY id
                """,
                as: String.self
            )
            .fetchAll(db)
            #expect(close == ["Suva", "Levuka", "Vanua Balavu"])
            #expect(Set(try Port.found(by: .ferry).fetchAll(db).map(\.name)).isSuperset(of: close))
        }
    }

    @Test func generatesTheSQLInTheComment() {
        #expect(
            Port.found(by: .box).query.debugDescription == """
                SELECT "ports"."id", "ports"."name", "ports"."location"
                FROM "ports"
                WHERE (("ports"."rowid" IN (\
                SELECT "pkid" FROM (SELECT BuildMbr(178.0, -18.5, 180.0, -16.0, 4326) AS "frame" \
                UNION ALL SELECT BuildMbr(-180.0, -18.5, -178.5, -16.0, 4326) AS "frame") \
                CROSS JOIN "idx_ports_location" \
                WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12 \
                AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12\
                ) AND "ports"."rowid" IS NOT NULL))
                ORDER BY "ports"."id"
                """
        )
    }

    private func names(_ search: PortSearch) throws -> [String] {
        try withDatabase { try Port.found(by: search).fetchAll($0).map(\.name) }
    }
}
