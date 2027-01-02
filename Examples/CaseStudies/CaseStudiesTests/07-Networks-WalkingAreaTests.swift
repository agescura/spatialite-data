import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct WalkingAreaTests {
    @Test(arguments: WalkPlace.allCases)
    func moreMinutesGoFarther(start: WalkPlace) throws {
        try withDatabase { db in
            let rows = try WalkingAreas(start: start).fetch(db).rows
            #expect(rows.map(\.id) == [5, 10, 15])
            for (small, big) in zip(rows, rows.dropFirst()) {
                #expect((small.area.squareMeters ?? 0) < (big.area.squareMeters ?? 0))
                #expect((small.area.metersOfStreets ?? 0) < (big.area.metersOfStreets ?? 0))
                #expect(Set(small.pharmacies.map(\.id)).isSubset(of: big.pharmacies.map(\.id)))
            }
        }
    }

    // Street by street: from each end, the minutes that are left.
    @Test(arguments: [5.0, 10, 15])
    func addsUpTheStreetsUntilWhereSomebodyGets(minutes: Double) throws {
        try withDatabase { db in
            let start = WalkPlace.pedrera.coordinate
            let corner = try #require(try Corner.nearest(to: start).fetchOne(db))
            var reached = [corner: 0.0]
            for place in try Street.corners(within: 60, of: start).fetchAll(db) { reached[place.node] = place.cost }
            let lengths = try #sql(
                "SELECT id, ST_Length(ST_Transform(path, 32631)) FROM streets", as: (Street.ID, Double).self
            )
            .fetchAll(db)
            let meters = Dictionary(uniqueKeysWithValues: lengths)
            var expected = 0.0
            for street in try Street.all.fetchAll(db) {
                let ends = try [street.startID, street.endID].map { end -> Double in
                    let left = minutes - (try #require(reached[end]))
                    return min(max(left / street.minutes, 0), 1)
                }
                expected += try #require(meters[street.id]) * min(ends[0] + ends[1], 1)
            }
            let area = try #require(try WalkingArea.within(minutes, of: start).fetchOne(db))
            #expect(abs(try #require(area.metersOfStreets) - expected) < 0.01)
        }
    }

    @Test func everyCornerThatIsReachedIsInTheArea() throws {
        try withDatabase { db in
            for minutes in [5.0, 10, 15] {
                let start = WalkPlace.conservatori.coordinate
                let area = try #require(try WalkingArea.within(minutes, of: start).fetchOne(db)?.area)
                let inside = try Corner.where { $0.location.isWithin(area) }.select(\.id).fetchAll(db)
                let reached = try Street.corners(within: minutes, of: start).fetchAll(db).map(\.node)
                #expect(Set(reached).isSubset(of: inside))
                // The area goes 75 meters farther, which is 1.6 minutes in the slowest street.
                let corner = try #require(try Corner.nearest(to: start).fetchOne(db))
                let near = try Street.corners(within: minutes + 1.7, of: start).fetchAll(db).map(\.node) + [corner]
                #expect(Set(inside).isSubset(of: near))
            }
        }
    }

    @Test func isWhatThePlainSQLSays() throws {
        try withDatabase { db in
            // From the corner 1, with 1.5 minutes: half of a block of Gran Via, and 60% of one of Passeig de Gràcia.
            let area = try #require(try WalkingArea.within(1.5, of: StreetGrid.coordinate(0, 0)).fetchOne(db))
            let (meters, squareMeters) = try #require(
                try #sql(
                    """
                    SELECT sum(ST_Length(part)), ST_Area(ST_Union(ST_Buffer(part, 75))) FROM (
                        SELECT Line_Substring(ST_Transform(path, 32631), 0, 1.5 / minutes) AS part
                        FROM streets WHERE startID = 1
                    )
                    """,
                    as: (Double, Double).self
                )
                .fetchOne(db)
            )
            #expect(abs(try #require(area.metersOfStreets) - meters) < 0.01)
            #expect(abs(try #require(area.squareMeters) - squareMeters) < 1)
        }
    }

    @Test func withoutMinutesThereIsNoArea() throws {
        try withDatabase { db in
            let area = try #require(try WalkingArea.within(0, of: WalkPlace.pedrera.coordinate).fetchOne(db))
            #expect(area.area == nil)
            #expect(area.streets == nil)
        }
    }

    @Test func usesTheQueriesInTheComment() {
        let start = WalkPlace.casaBatllo.coordinate
        let sql = WalkingArea.within(5, of: start).query.debugDescription
        let minutes = Street.minutes(from: Corner.nearest(to: start)).debugDescription
        #expect(sql.hasPrefix(#"WITH "reached" AS (\#(minutes)), "parts" AS ("#))
        #expect(sql.contains(#"max(0, min(1, (5.0 - "starts"."minutes") / "streets"."minutes")) AS "fromStart""#))
        #expect(sql.contains(#"max(0, min(1, (5.0 - "ends"."minutes") / "streets"."minutes")) AS "fromEnd""#))
        #expect(sql.contains(#"0.0, "parts"."fromStart"), 4326) AS "path""#))
        #expect(sql.contains(#"(1.0) - ("parts"."fromEnd"), 1.0), 4326)"#))
        let line = #"SELECT ST_Transform("walkedPieces"."path", 32631) AS "g1""#
        let buffer = #"CASE WHEN MbrMaxX("g1") < 1e999 THEN ST_Buffer("g1", 75.0) END"#
        #expect(sql.contains("ST_Union((SELECT \(buffer) FROM (\(line))))"))
    }
}
