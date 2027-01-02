import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct ChangesTests {
    @Test func theSameAreaFromAnotherCornerHasNoChanges() throws {
        try withDatabase { db in
            let value = try BorderReview(border: .same).fetch(db)
            let change = try #require(value.change)
            #expect(change.old != NewBorder.same.boundary)
            #expect(change.gained == nil)
            #expect(change.lost == nil)
            #expect(change.squareMetersChanged == nil)
            #expect(abs(change.similarity - 1) < 0.000_001)
            #expect(value.gainedPlaces.isEmpty && value.lostPlaces.isEmpty)
        }
    }

    @Test(arguments: [(NewBorder.gains, true, false), (.loses, false, true), (.both, true, true)])
    func gainsAndLoses(border: NewBorder, gains: Bool, loses: Bool) throws {
        try withDatabase { db in
            let value = try BorderReview(border: border).fetch(db)
            let change = try #require(value.change)
            #expect((change.gained != nil) == gains)
            #expect((change.lost != nil) == loses)
            #expect(value.gainedPlaces.isEmpty)
            #expect(value.lostPlaces.map(\.name) == (loses ? ["Plaça de les Glòries"] : []))
            #expect(change.similarity < 1)
        }
    }

    @Test(arguments: NewBorder.allCases)
    func whatChangesAddsUp(border: NewBorder) throws {
        try withDatabase { db in
            let change = try #require(try BorderReview(border: border).fetch(db).change)
            let gained = change.squareMetersGained ?? 0
            let lost = change.squareMetersLost ?? 0
            let changed = change.squareMetersChanged ?? 0
            #expect(abs(changed - gained - lost) < 1)
            let before = try #require(change.squareMetersBefore)
            let all = try #require(change.squareMetersInAnyOfThem)
            #expect(abs(all - before - gained) < 1)
            let after = try #sql("SELECT \(border.boundary.area())", as: Double.self).fetchOne(db) ?? 0
            #expect(abs(change.squareMetersAfter - after) < 1)
        }
    }

    @Test(arguments: NewBorder.allCases)
    func isWhatThePlainSQLSays(border: NewBorder) throws {
        try withDatabase { db in
            let change = try #require(try BorderReview(border: border).fetch(db).change)
            let new = border.boundary
            let (gained, lost, changed, all) = try #require(
                try #sql(
                    """
                    WITH borders AS (
                        SELECT ST_Transform(\(new), 25831) AS new,
                            ST_Transform(boundary, 25831) AS old
                        FROM districts WHERE id = 2
                    )
                    SELECT ST_Area(ST_Difference(new, old)), ST_Area(ST_Difference(old, new)),
                        ST_Area(ST_SymDifference(old, new)), ST_Area(ST_Union(old, new))
                    FROM borders
                    """,
                    as: (Double?, Double?, Double?, Double?).self
                )
                .fetchOne(db)
            )
            // The plain one measures in the UTM zone, which can be 0.3% wrong.
            func isClose(_ value: Double?, _ plain: Double?) -> Bool {
                let (value, plain): (Double, Double) = (value ?? 0, plain ?? 0)
                return abs(value - plain) <= plain * 0.003 + 1
            }
            #expect(isClose(change.squareMetersGained, gained))
            #expect(isClose(change.squareMetersLost, lost))
            #expect(isClose(change.squareMetersChanged, changed))
            #expect(isClose(change.squareMetersInAnyOfThem, all))
        }
    }

    @Test func generatesTheSQLInTheComment() {
        let border = NewBorder.both.boundary
        let new = border.queryFragment.debugDescription
        let old = #""districts"."boundary""#
        let gained = "ST_Difference(\(new), \(old))"
        let lost = "ST_Difference(\(old), \(new))"
        let changed = "ST_SymDifference(\(old), \(new))"
        let all = "ST_Union(\(old), \(new))"
        let columns: [String] = [
            old + #" AS "old""#,
            gained + #" AS "gained""#,
            lost + #" AS "lost""#,
            area(old) + #" AS "squareMetersBefore""#,
            area(gained) + #" AS "squareMetersGained""#,
            area(lost) + #" AS "squareMetersLost""#,
            area(changed) + #" AS "squareMetersChanged""#,
            area(all) + #" AS "squareMetersInAnyOfThem""#,
        ]
        let sql = """
            SELECT \(columns.joined(separator: ", "))
            FROM "districts"
            WHERE (("districts"."id") = (2))
            """
        #expect(District.change(id: 2, to: border).query.debugDescription == sql)
    }

    private func area(_ geometry: String) -> String {
        "ST_Area(ST_Transform(\(geometry), 4326, NULL, 'EPSG:4326', '+proj=cea +ellps=WGS84 +units=m'))"
    }
}
