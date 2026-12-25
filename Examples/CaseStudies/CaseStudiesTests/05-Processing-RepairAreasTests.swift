import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct RepairAreasTests {
    @Test func aBowTieHasAlmostNoAreaUntilItIsRepaired() throws {
        let checked = try check(.wrongOrder)
        #expect(!checked.isValid)
        #expect(checked.reason == "Self-intersection[2.17 41.3865]")
        #expect(!checked.isEdgeSimple)
        #expect(try #require(checked.squareMeters) < 10)
        #expect(checked.repaired?.parts.count == 2)
        #expect(abs(try #require(checked.repairedSquareMeters) - 1_392_457) < 1)
    }

    @Test func aLoopTakesSomeAreaAway() throws {
        let checked = try check(.tooFar)
        #expect(!checked.isValid)
        #expect(!checked.isEdgeSimple)
        #expect(checked.repaired?.parts.count == 2)
        #expect(abs(try #require(checked.squareMeters) - 2_186_156) < 1)
        #expect(abs(try #require(checked.repairedSquareMeters) - 2_229_939) < 1)
    }

    @Test func anAreaCanBeWrongWithAGoodEdge() throws {
        let checked = try check(.holeOutside)
        #expect(!checked.isValid)
        #expect(checked.reason == "Hole lies outside shell[2.183 41.4]")
        #expect(checked.isEdgeSimple)
        #expect(checked.repaired?.parts.count == 2)
    }

    @Test func nothingIsLeftOfALine() throws {
        let checked = try check(.flat)
        #expect(!checked.isValid)
        #expect(checked.repaired == nil)
        #expect(checked.repairedSquareMeters == nil)
    }

    @Test func aGoodAreaDoesNotChange() throws {
        let checked = try check(.good)
        #expect(checked.isValid)
        #expect(checked.reason == nil)
        #expect(checked.isEdgeSimple)
        #expect(checked.repaired?.parts.count == 1)
        let difference = try #require(checked.squareMeters) - #require(checked.repairedSquareMeters)
        #expect(abs(difference) < 0.01)
    }

    @Test(arguments: DrawnArea.allCases)
    func isWhatThePlainSQLSays(drawn: DrawnArea) throws {
        let text = text(of: drawn)
        try withDatabase { db in
            let checked = try #require(try drawn.checked.fetchOne(db))
            let plain = try #require(
                try #sql(
                    """
                    WITH drawn AS MATERIALIZED (SELECT GeomFromText(\(bind: text), 4326) AS area),
                    repaired AS MATERIALIZED (
                        SELECT ST_UnaryUnion(ST_CollectionExtract(GEOSMakeValid(area, 0), 3)) AS area FROM drawn
                    )
                    SELECT ST_IsValid(drawn.area), ST_IsValidReason(drawn.area), ST_IsSimple(ST_ExteriorRing(drawn.area)),
                        ST_Area(ST_Transform(drawn.area, 32631)), ST_Area(ST_Transform(repaired.area, 32631)),
                        ST_IsValid(repaired.area)
                    FROM drawn, repaired
                    """,
                    as: (Int, String, Int, Double, Double?, Int).self
                )
                .fetchOne(db)
            )
            #expect(checked.isValid == (plain.0 == 1))
            #expect(checked.reason ?? "Valid Geometry" == plain.1)
            #expect(checked.isEdgeSimple == (plain.2 == 1))
            #expect(abs(try #require(checked.squareMeters) - plain.3) < 0.01)
            #expect(abs((checked.repairedSquareMeters ?? 0) - (plain.4 ?? 0)) < 0.01)
            #expect(checked.repaired == nil || plain.5 == 1)
        }
    }

    @Test func generatesTheSQLInTheComment() {
        let area = DrawnArea.wrongOrder.area.queryFragment.debugDescription
        let repaired = """
            ST_UnaryUnion(ST_CollectionExtract(\
            CASE WHEN ST_IsValidReason(EnsureClosedRings(area)) NOT LIKE 'Invalid: %' \
            THEN GEOSMakeValid(EnsureClosedRings(area), 0) END, 3))
            """
        #expect(
            DrawnArea.wrongOrder.checked.query.debugDescription.replacingOccurrences(of: area, with: "area") == """
                SELECT ST_IsValid(area) = 1 AS "isValid", \
                CASE ST_IsValid(area) WHEN 0 THEN ST_IsValidReason(area) END AS "reason", \
                ST_IsSimple(ST_ExteriorRing(area)) = 1 AS "isEdgeSimple", \
                ST_Area(ST_Transform(area, 32631)) AS "squareMeters", \
                \(repaired) AS "repaired", \
                ST_Area(ST_Transform(\(repaired), 32631)) AS "repairedSquareMeters"
                """
        )
    }

    private func check(_ drawn: DrawnArea) throws -> CheckedArea {
        try withDatabase { try #require(try drawn.checked.fetchOne($0)) }
    }

    // A ring has its first point again at the end.
    private func text(of drawn: DrawnArea) -> String {
        let rings = drawn.area.coordinates.map { ring in
            "(\((ring + ring.prefix(1)).map { "\($0.longitude) \($0.latitude)" }.joined(separator: ", ")))"
        }
        return "POLYGON(\(rings.joined(separator: ", ")))"
    }
}
