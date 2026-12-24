import SQLiteData
import Testing

@testable import CaseStudies

struct SectionsTests {
    @Test func theSectionsGoFromTheClosestToTheFarthest() throws {
        let sections = try withDatabase { db in
            try PlacesByDistance(center: Center.catalunya.coordinate).fetch(db)
        }
        #expect(sections.map(\.name) == [500, 1_000, 2_000, nil])
        #expect(
            sections.map { $0.map(\.name) } == [
                ["Plaça de Catalunya", "Palau de la Música"],
                ["La Boqueria", "Catedral", "Casa Batlló"],
                ["Sagrada Família"],
                ["Plaça de les Glòries", "Hospital de Sant Pau"],
            ]
        )
    }

    @Test func aSectionWithoutPlacesIsNotShown() throws {
        let sections = try withDatabase { db in
            try PlacesByDistance(center: Center.sagradaFamilia.coordinate).fetch(db)
        }
        #expect(sections.map(\.name) == [500, 1_000, 2_000, nil])
    }

    @Test func generatesTheSQLInTheComment() throws {
        let distance = #"ST_Distance("places"."location", MakePoint(2.17, 41.387, 4326), 1)"#
        let limit = """
            (SELECT CASE WHEN "value" <= 500.0 THEN 500.0 WHEN "value" <= 1000.0 THEN 1000.0 \
            WHEN "value" <= 2000.0 THEN 2000.0 END FROM (SELECT \(distance) AS "value"))
            """
        // The other statements are the ones of SpatiaLite.
        let statements = try withDatabase { db in
            var statements: [String] = []
            db.trace { statements.append($0.expandedDescription) }
            defer { db.trace(options: []) }
            _ = try PlacesByDistance(center: Center.catalunya.coordinate).fetch(db)
            return statements
        }
        #expect(
            statements.first == """
                SELECT "places"."id" AS "id", "places"."name" AS "name", \(distance) AS "distance", \(limit)
                FROM "places"
                ORDER BY \(limit) ASC NULLS LAST, \(distance)
                """
        )
    }
}
