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
    func everyPlaceIsInOneSection(grouping: PlaceSections.Grouping, center: Center) throws {
        let places = try sections(by: grouping, from: center).flatMap(\.places)
        #expect(places.map(\.id).sorted() == Array(1...8))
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
            _ = try PlaceSections(grouping: .distance, center: Center.catalunya.coordinate).fetch(db)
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

    private func sections(by grouping: PlaceSections.Grouping, from center: Center) throws -> [PlaceSection] {
        try withDatabase { db in
            try PlaceSections(grouping: grouping, center: center.coordinate).fetch(db)
        }
    }
}
