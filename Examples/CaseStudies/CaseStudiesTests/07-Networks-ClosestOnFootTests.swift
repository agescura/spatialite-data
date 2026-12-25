import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct ClosestOnFootTests {
    @Test func theClosestInAStraightLineIsNotTheClosestOnFoot() throws {
        try withDatabase { db in
            let here = WalkPlace.casaBatllo.coordinate
            let onFoot = try Pharmacy.sorted(by: .onFoot, from: here).fetchAll(db)
            let straight = try Pharmacy.sorted(by: .straightLine, from: here).fetchAll(db)
            #expect(onFoot.map(\.id) == [2, 1, 4, 3, 5])
            #expect(onFoot.map(\.minutes) == [5, 7, 7.5, 9.5, 19.5])
            #expect(straight.map(\.id) == [1, 2, 3, 4, 5])
            #expect(straight.map(\.meters) == straight.map(\.meters).sorted())
            #expect(Set(straight.map(\.minutes)) == Set(onFoot.map(\.minutes)))
        }
    }

    @Test func theCornerWhereYouAreIsZeroMinutesAway() throws {
        try withDatabase { db in
            let pharmacies = try Pharmacy
                .sorted(by: .onFoot, from: WalkPlace.tetuan.coordinate)
                .fetchAll(db)
            #expect(pharmacies.first?.name == "Tetuan")
            #expect(pharmacies.first?.minutes == 0)
        }
    }

    // The plain SQL searches for each pharmacy in a query of its own.
    @Test(arguments: WalkPlace.allCases)
    func takesTheMinutesOfThePlainSQL(place: WalkPlace) throws {
        try withDatabase { db in
            let start = try #require(try Corner.nearest(to: place.coordinate).fetchOne(db))
            let sorted = try Pharmacy.sorted(by: .onFoot, from: place.coordinate).fetchAll(db)
            #expect(sorted.count == 5)
            for pharmacy in try Pharmacy.all.fetchAll(db) {
                let minutes = try #sql(
                    """
                    SELECT max(Cost) FROM routing_streets_network
                    WHERE NodeFrom = \(start) AND NodeTo = \(pharmacy.cornerID)
                    """,
                    as: Double?.self
                )
                .fetchOne(db)
                // There is no route to the corner where the walk starts.
                let expected = start == pharmacy.cornerID ? 0 : minutes ?? nil
                #expect(expected != nil)
                #expect(sorted.first { $0.id == pharmacy.id }?.minutes == expected)
            }
        }
    }

    @Test func aPharmacyWithoutStreetsIsTheLast() throws {
        try withDatabaseWriter { database in
            try database.write { db in
                try Corner.insert {
                    Corner(id: 1_000, location: Geometry(Coordinate(latitude: 41.39, longitude: 2.165)))
                }
                .execute(db)
                try Pharmacy.insert {
                    Pharmacy(
                        id: 6, name: "Island", cornerID: 1_000,
                        location: Geometry(Coordinate(latitude: 41.39, longitude: 2.165))
                    )
                }
                .execute(db)
            }
            let last = try database.read { db in
                try Pharmacy.sorted(by: .onFoot, from: WalkPlace.casaBatllo.coordinate).fetchAll(db).last
            }
            #expect(last?.id == 6)
            #expect(last?.minutes == nil)
        }
    }

    @Test func eachPharmacyIsAtItsCorner() throws {
        try withDatabase { db in
            for pharmacy in try Pharmacy.all.fetchAll(db) {
                let nearest = try Corner.nearest(to: pharmacy.location.coordinates).fetchOne(db)
                #expect(nearest == pharmacy.cornerID)
            }
        }
    }

    @Test func generatesTheSQLInTheComment() {
        let here = WalkPlace.casaBatllo.coordinate
        let corner = Corner.nearest(to: here)
        let route = Street.network.route(from: corner, to: Pharmacy.columns.cornerID)
        let point = Geometry<Point>(here).queryFragment.debugDescription
        #expect(
            oneLine(Pharmacy.sorted(by: .onFoot, from: here))
                .replacingOccurrences(of: oneLine(route), with: "route")
                .replacingOccurrences(of: oneLine(corner), with: "corner")
                .replacingOccurrences(of: point, with: "here")
                .replacingOccurrences(of: "( ", with: "(")
                .replacingOccurrences(of: " )", with: ")") == """
                    SELECT "pharmacies"."id" AS "id", "pharmacies"."name" AS "name", \
                    "pharmacies"."location" AS "location", \
                    ST_Distance("pharmacies"."location", here, 1) AS "meters", \
                    CASE WHEN "pharmacies"."cornerID" = (corner) THEN 0.0 \
                    ELSE (SELECT "Cost" FROM (route)) END AS "minutes" \
                    FROM "pharmacies" ORDER BY "minutes" NULLS LAST, "meters"
                    """
        )
    }

    private func oneLine(_ statement: some Statement) -> String {
        statement.query.debugDescription.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
