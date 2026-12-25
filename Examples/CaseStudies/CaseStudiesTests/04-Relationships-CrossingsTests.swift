import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct CrossingsTests {
    @Test func aBusLineCrossesAndOverlaps() throws {
        let relations = try relations(with: .busLine)
        #expect(names(relations, \.crosses) == ["Ciutat Vella", "La Rambla and the port"])
        #expect(names(relations, \.overlaps) == ["Avinguda del Paral·lel"])
        #expect(names(relations, \.isEqual) == [])
        #expect(names(relations, \.isDisjoint) == ["Eixample", "Gràcia", "Avinguda Meridiana"])
        #expect(relations.crossings.count == 1)
    }

    @Test func twoAreasOverlapAndARouteCrossesThem() throws {
        let relations = try relations(with: .concert)
        #expect(names(relations, \.crosses) == ["La Rambla and the port"])
        #expect(names(relations, \.overlaps) == ["Ciutat Vella", "Eixample"])
        #expect(names(relations, \.isDisjoint) == ["Gràcia", "Avinguda del Paral·lel", "Avinguda Meridiana"])
        // The route starts inside, so there is only the point where it goes out.
        #expect(relations.crossings.count == 1)
        #expect(abs(try #require(relations.crossings.first).coordinates.latitude - 41.3840) < 0.000_001)
    }

    @Test func theSamePlaceIsEqualWithOtherCoordinates() throws {
        let relations = try relations(with: .gracia)
        #expect(names(relations, \.isEqual) == ["Gràcia"])
        #expect(names(relations, \.crosses) == [])
        #expect(names(relations, \.overlaps) == [])
        // The Eixample is next to it: they touch.
        #expect(!names(relations, \.isDisjoint).contains("Eixample"))
        #expect(names(relations, \.isDisjoint).contains("Ciutat Vella"))
    }

    @Test func whatIsFarAwayHasNothingInCommon() throws {
        let relations = try relations(with: .farAway)
        #expect(names(relations, \.isDisjoint).count == 6)
        #expect(relations.crossings.isEmpty)
    }

    @Test(arguments: SampleShape.allCases)
    func isWhatThePlainSQLSays(shape: SampleShape) throws {
        try withDatabase { db in
            let relations = try ShapeRelations(shape: shape).fetch(db)
            let text = text(of: shape)
            let plain = try #sql(
                """
                SELECT name, ST_Crosses(shape, other), ST_Overlaps(shape, other), ST_Equals(shape, other), ST_Disjoint(shape, other)
                FROM (
                    SELECT 1 AS kind, id, name, boundary AS other FROM districts
                    UNION ALL SELECT 2, id, name, path FROM routes
                ), (SELECT GeomFromText(\(bind: text), 4326) AS shape)
                ORDER BY kind, id
                """,
                as: (String, Int, Int, Int, Int).self
            )
            .fetchAll(db)
            #expect(plain.count == 6)
            for (relation, row) in zip(relations.districts + relations.routes, plain) {
                #expect(relation.name == row.0)
                #expect(relation.crosses == (row.1 == 1))
                #expect(relation.overlaps == (row.2 == 1))
                #expect(relation.isEqual == (row.3 == 1))
                #expect(relation.isDisjoint == (row.4 == 1))
            }
        }
    }

    @Test func theNameOfADistrictIsInsideIt() throws {
        try withDatabase { db in
            let districts = try District.named.fetchAll(db)
            #expect(districts.map(\.name) == ["Ciutat Vella", "Eixample", "Gràcia"])
            let plain = try #sql(
                """
                SELECT ST_X(position), ST_Y(position), ST_Contains(boundary, position)
                FROM (SELECT id, boundary, ST_PointOnSurface(boundary) AS position FROM districts)
                ORDER BY id
                """,
                as: (Double, Double, Bool).self
            )
            .fetchAll(db)
            #expect(plain.count == 3)
            for (district, row) in zip(districts, plain) {
                #expect(district.namePosition?.coordinates == Coordinate(latitude: row.1, longitude: row.0))
                #expect(row.2)
            }
        }
    }

    @Test func generatesTheSQLInTheComment() {
        #expect(
            District.named.query.debugDescription == """
                SELECT "districts"."id" AS "id", "districts"."name" AS "name", \
                "districts"."boundary" AS "boundary", \
                ST_PointOnSurface("districts"."boundary") AS "namePosition"
                FROM "districts"
                ORDER BY "districts"."id"
                """
        )
        let shape = Geometry<LineString>([
            Coordinate(latitude: 41, longitude: 2), Coordinate(latitude: 42, longitude: 2),
        ])
        #expect(
            District.relations(with: shape).query.debugDescription
                .replacingOccurrences(of: shape.queryFragment.debugDescription, with: "shape") == """
                    SELECT "districts"."name" AS "name", \
                    ST_Crosses(shape, "districts"."boundary") = 1 AS "crosses", \
                    ST_Overlaps(shape, "districts"."boundary") = 1 AS "overlaps", \
                    ST_Equals(shape, "districts"."boundary") = 1 AS "isEqual", \
                    ST_Disjoint(shape, "districts"."boundary") = 1 AS "isDisjoint"
                    FROM "districts"
                    ORDER BY "districts"."id"
                    """
        )
        #expect(
            Route.crossings(with: shape).query.debugDescription
                .replacingOccurrences(of: shape.queryFragment.debugDescription, with: "line") == """
                    SELECT CastToMultiPoint(ST_CollectionExtract(ST_Intersection("routes"."path", line), 1))
                    FROM "routes"
                    ORDER BY "routes"."id"
                    """
        )
    }

    private func relations(with shape: SampleShape) throws -> ShapeRelations.Value {
        try withDatabase { try ShapeRelations(shape: shape).fetch($0) }
    }

    private func names(_ relations: ShapeRelations.Value, _ relation: KeyPath<ShapeRelation, Bool>) -> [String] {
        (relations.districts + relations.routes).filter { $0[keyPath: relation] }.map(\.name)
    }

    private func text(of shape: SampleShape) -> String {
        func positions(_ coordinates: [Coordinate]) -> String {
            coordinates.map { "\($0.longitude) \($0.latitude)" }.joined(separator: ", ")
        }
        return switch shape.outline {
        case .line(let line): "LINESTRING(\(positions(line.coordinates)))"
        case .area(let area): "POLYGON((\(positions(area.coordinates[0]))))"
        }
    }
}
