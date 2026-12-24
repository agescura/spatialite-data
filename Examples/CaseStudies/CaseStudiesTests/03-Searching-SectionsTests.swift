import SQLiteData
import Testing

@testable import CaseStudies

struct SectionsTests {
    @Test func byDistanceTheClosestSectionIsFirst() throws {
        let sections = try sections(by: .distance, from: .catalunya)
        #expect(sections.map(\.title) == ["Up to 500 m", "Up to 1000 m", "Up to 2000 m", "Farther"])
        #expect(
            sections.map { $0.places.map(\.name) } == [
                ["Plaça de Catalunya", "Palau de la Música"],
                ["La Boqueria", "Catedral", "Casa Batlló"],
                ["Sagrada Família"],
                ["Plaça de les Glòries", "Hospital de Sant Pau"],
            ]
        )
    }

    @Test func byDirectionTheNorthIsFirst() throws {
        let sections = try sections(by: .direction, from: .catalunya)
        #expect(sections.map(\.title) == ["Here", "North", "Northeast", "East", "Southeast", "South", "Northwest"])
        #expect(
            sections.map { $0.places.map(\.name) } == [
                ["Plaça de Catalunya"],
                ["Sagrada Família", "Hospital de Sant Pau"],
                ["Plaça de les Glòries"],
                ["Palau de la Música"],
                ["Catedral"],
                ["La Boqueria"],
                ["Casa Batlló"],
            ]
        )
    }

    @Test(arguments: PlaceSections.Grouping.allCases, Center.allCases)
    func everyPlaceIsInASection(grouping: PlaceSections.Grouping, center: Center) throws {
        let places = try sections(by: grouping, from: center).flatMap(\.places)
        #expect(Set(places.map(\.id)) == Set(1...8))
        #expect(places.count == (grouping == .district ? 9 : 8))
    }

    @Test func byDistrictAPlaceOnTheBorderIsInBoth() throws {
        let sections = try sections(by: .district, from: .catalunya)
        #expect(
            sections.map { [$0.title] + $0.places.map(\.name) } == [
                ["Ciutat Vella", "Plaça de Catalunya", "Palau de la Música", "La Boqueria", "Catedral"],
                [
                    "Eixample", "Plaça de Catalunya", "Casa Batlló", "Sagrada Família",
                    "Plaça de les Glòries", "Hospital de Sant Pau",
                ],
            ]
        )
    }

    @Test func byDistrictThePlacesOutsideAreLast() throws {
        let titles = try withDatabaseWriter { database in
            try database.write { db in
                try District.find(2).delete().execute(db)
                return try PlaceSections(grouping: .district, center: Center.catalunya.coordinate)
                    .fetch(db)
                    .map(\.title)
            }
        }
        #expect(titles == ["Ciutat Vella", "No district"])
    }

    @Test func generatesTheSQLInTheComments() throws {
        let distance = #"ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1)"#
        let limit = """
            (SELECT CASE WHEN "value" <= 500.0 THEN 500.0 WHEN "value" <= 1000.0 THEN 1000.0 \
            WHEN "value" <= 2000.0 THEN 2000.0 END FROM (SELECT \(distance) AS "value"))
            """
        let byDistance = try statement(by: .distance)
        #expect(
            byDistance == """
                SELECT "places"."id" AS "id", "places"."name" AS "name", \(distance) AS "distance", \(limit)
                FROM "places"
                ORDER BY \(limit) ASC NULLS LAST, \(distance)
                """
        )
        let byDistrict = try statement(by: .district)
        #expect(
            byDistrict == """
                SELECT "places"."id" AS "id", "places"."name" AS "name", \(distance) AS "distance", \
                "districts"."name"
                FROM "places"
                LEFT JOIN "districts" ON (("districts"."rowid" IN (\
                SELECT "pkid" FROM (SELECT "places"."location" AS "frame") \
                CROSS JOIN "idx_districts_boundary" \
                WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12 \
                AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12\
                ) AND "districts"."rowid" IS NOT NULL)) \
                AND (CASE ST_Intersects("districts"."boundary", "places"."location") \
                WHEN 1 THEN ST_Covers("districts"."boundary", "places"."location") = 1 ELSE 0 END)
                ORDER BY "districts"."name" ASC NULLS LAST, \(distance)
                """
        )
    }

    // The other statements are the ones of SpatiaLite and of its index.
    private func statement(by grouping: PlaceSections.Grouping) throws -> String? {
        try withDatabase { db in
            var statements: [String] = []
            db.trace { statements.append($0.expandedDescription) }
            defer { db.trace(options: []) }
            _ = try PlaceSections(grouping: grouping, center: Center.catalunya.coordinate).fetch(db)
            return statements.first { $0.hasPrefix(#"SELECT "places""#) }
        }
    }

    private func sections(by grouping: PlaceSections.Grouping, from center: Center) throws -> [PlaceSection] {
        try withDatabase { db in
            try PlaceSections(grouping: grouping, center: center.coordinate).fetch(db)
        }
    }
}
