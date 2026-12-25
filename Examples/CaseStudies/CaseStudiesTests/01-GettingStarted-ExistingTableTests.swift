import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct ExistingTableTests {
    @Test func makesAPointOfTheTwoNumbers() throws {
        try withDatabase { db in
            let cafes = try Cafe.order(by: \.id).fetchAll(db)
            #expect(cafes.count == 6)
            for cafe in cafes where cafe.id <= 4 {
                #expect(cafe.location?.coordinates == Coordinate(latitude: cafe.latitude, longitude: cafe.longitude))
            }
            // Not the place at 0, 0.
            #expect(cafes.suffix(2).allSatisfy { $0.location == nil })
        }
    }

    @Test func showsTheOthersInTheirDistrict() throws {
        try withDatabase { db in
            let cafes = try Cafe.onTheMap.fetchAll(db)
            #expect(cafes.map(\.isInTheIndex) == [true, true, true, true, false, false])
            #expect(cafes.map(\.district).suffix(2) == ["Gràcia", "Eixample"])
            for cafe in cafes {
                let position = try #require(cafe.position)
                let district = try District.where { $0.boundary.contains(position) }.fetchAll(db).map(\.name)
                #expect(district == [cafe.district])
            }
        }
    }

    @Test func isWhatThePlainSQLSays() throws {
        try withDatabase { db in
            let cafes = try Cafe.onTheMap.fetchAll(db)
            let plain = try #sql(
                """
                SELECT ST_X(position), ST_Y(position), indexed FROM (
                    SELECT cafes.id AS id, cafes.id IN (SELECT pkid FROM idx_cafes_location) AS indexed,
                        CASE WHEN latitude = 0 AND longitude = 0 THEN ST_PointOnSurface(boundary)
                        ELSE MakePoint(longitude, latitude, 4326) END AS position
                    FROM cafes JOIN districts ON districts.id = districtID
                )
                ORDER BY id
                """,
                as: (Double, Double, Bool).self
            )
            .fetchAll(db)
            #expect(plain.count == 6)
            for (cafe, row) in zip(cafes, plain) {
                #expect(cafe.position?.coordinates == Coordinate(latitude: row.1, longitude: row.0))
                #expect(cafe.isInTheIndex == row.2)
            }
        }
    }

    @Test(arguments: [(Center.catalunya, [1, 3, 2, 4]), (.sagradaFamilia, [])])
    func theSearchFindsTheOnesWithALocation(center: Center, ids: [Cafe.ID]) throws {
        try withDatabase { db in
            #expect(Set(try Cafe.near(center.coordinate).fetchAll(db).map(\.id)) == Set(ids))
            let plain = try #sql(
                """
                SELECT id FROM cafes
                WHERE ST_Distance(
                    location, MakePoint(\(center.coordinate.longitude), \(center.coordinate.latitude), 4326), 1
                ) <= 1000
                """,
                as: Int.self
            )
            .fetchAll(db)
            #expect(Set(plain) == Set(ids))
        }
    }

    @Test func aCafeWithANewLocationIsInTheIndex() throws {
        try withDatabaseWriter { database in
            try database.write { db in
                try Cafe.find(5)
                    .update {
                        $0.latitude = 41.4030
                        $0.longitude = 2.1570
                    }
                    .execute(db)
                try Cafe.makeLocations.execute(db)
                let cafe = try #require(try Cafe.onTheMap.fetchAll(db).first { $0.id == 5 })
                #expect(cafe.isInTheIndex)
                #expect(cafe.position?.coordinates == Coordinate(latitude: 41.4030, longitude: 2.1570))
            }
        }
    }

    @Test func generatesTheSQLInTheComment() {
        #expect(
            Cafe.makeLocations.query.debugDescription == """
                UPDATE "cafes"
                SET "location" = MakePoint("cafes"."longitude", "cafes"."latitude", 4326)
                WHERE ((("cafes"."latitude") <> (0.0)) OR (("cafes"."longitude") <> (0.0)))
                """
        )
        #expect(
            Cafe.onTheMap.query.debugDescription == """
                SELECT "cafes"."id" AS "id", "cafes"."name" AS "name", "districts"."name" AS "district", \
                COALESCE("cafes"."location", ST_PointOnSurface("districts"."boundary")) AS "position", \
                ("cafes"."rowid" IN (SELECT "pkid" FROM "idx_cafes_location") \
                AND "cafes"."rowid" IS NOT NULL) AS "isInTheIndex"
                FROM "cafes"
                JOIN "districts" ON ("cafes"."districtID") = ("districts"."id")
                ORDER BY "cafes"."id"
                """
        )
    }
}
