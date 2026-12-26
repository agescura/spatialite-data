import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct PredicatesTests {
    @Test(
        arguments: [
            (Relationship.contains, ["La Boqueria", "Catedral", "Palau de la Música"], ["La Rambla and the port"]),
            (
                .covers,
                ["Plaça de Catalunya", "La Boqueria", "Catedral", "Palau de la Música"],
                ["La Rambla and the port"]
            ),
            (.touches, ["Plaça de Catalunya"], []),
            (
                .intersects,
                ["Plaça de Catalunya", "La Boqueria", "Catedral", "Palau de la Música"],
                ["Avinguda del Paral·lel", "La Rambla and the port"]
            ),
        ]
    )
    func ciutatVella(relationship: Relationship, places: [String], routes: [String]) throws {
        try withDatabase { db in
            let related = try RelatedShapes(districtID: 1, relationship: relationship).fetch(db)
            #expect(related.places.map(\.name) == places)
            #expect(related.routes.map(\.name) == routes)
        }
    }

    @Test func theBorderIsCoveredButNotContained() throws {
        try withDatabase { db in
            let contained = try RelatedShapes(districtID: 2, relationship: .contains).fetch(db)
            let covered = try RelatedShapes(districtID: 2, relationship: .covers).fetch(db)
            let touching = try RelatedShapes(districtID: 2, relationship: .touches).fetch(db)
            #expect(contained.places.map(\.name) == ["Casa Batlló", "Sagrada Família"])
            #expect(touching.places.map(\.name) == [
                "Plaça de Catalunya", "Hospital de Sant Pau", "Plaça de les Glòries",
            ])
            #expect(Set(covered.places.map(\.id)) == Set((contained.places + touching.places).map(\.id)))
        }
    }

    @Test func theOtherSideGivesTheSameAnswer() throws {
        try withDatabase { db in
            let pairs = try Place
                .join(District.all) { _, _ in true }
                .select { places, districts in
                    (
                        districts.boundary.contains(places.location),
                        places.location.isWithin(districts.boundary),
                        districts.boundary.covers(places.location),
                        places.location.isCovered(by: districts.boundary)
                    )
                }
                .fetchAll(db)
            #expect(pairs.count == 24)
            #expect(pairs.allSatisfy { $0.0 == $0.1 && $0.2 == $0.3 })
        }
    }

    @Test(
        arguments: [
            (1, [], ["Ciutat Vella", "Eixample"]),
            (2, ["Ciutat Vella"], ["Ciutat Vella"]),
            (6, ["Eixample"], ["Eixample"]),
            (8, [], ["Eixample"]),
        ]
    )
    func theDistrictsOfAPlace(placeID: Place.ID, within: [String], covered: [String]) throws {
        try withDatabase { db in
            let districts = try RelatedShapes(placeID: placeID).fetch(db).districts
            #expect(districts.filter(\.isWithin).map(\.name) == within)
            #expect(districts.filter(\.isCovered).map(\.name) == covered)
        }
    }

    @Test func theDistrictsAreTheOnesOfThePlainSQL() throws {
        try withDatabase { db in
            for place in try Place.order(by: \.id).fetchAll(db) {
                let plain = try #sql(
                    """
                    SELECT districts.name, ST_Within(location, boundary), ST_CoveredBy(location, boundary)
                    FROM places, districts
                    WHERE places.id = \(place.id)
                    ORDER BY districts.id
                    """,
                    as: (String, Bool, Bool).self
                )
                .fetchAll(db)
                let districts = try Place.districts(of: place.id).fetchAll(db)
                #expect(districts.filter(\.isWithin).map(\.name) == plain.filter(\.1).map(\.0))
                #expect(districts.filter(\.isCovered).map(\.name) == plain.filter(\.2).map(\.0))
            }
        }
    }

    @Test func generatesTheSQLInTheComment() {
        #expect(
            Place.districts(of: 1).query.debugDescription == """
                SELECT "districts"."name" AS "name", \
                ST_Within("places"."location", "districts"."boundary") = 1 AS "isWithin", \
                ST_Intersects("places"."location", "districts"."boundary") = 1 AS "isCovered"
                FROM "places"
                JOIN "districts" ON ("districts"."rowid" IN (\
                SELECT "pkid" FROM (SELECT "places"."location" AS "frame") \
                CROSS JOIN "idx_districts_boundary" \
                WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12 \
                AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12\
                ) AND "districts"."rowid" IS NOT NULL)
                WHERE (("places"."id") = (1))
                ORDER BY "districts"."id"
                """
        )
        #expect(
            Place.related(to: 1, by: .contains).query.debugDescription == """
                SELECT "places"."id", "places"."name", "places"."location"
                FROM "places"
                JOIN "districts" ON (("places"."rowid" IN (\
                SELECT "pkid" FROM (SELECT "districts"."boundary" AS "frame") \
                CROSS JOIN "idx_places_location" \
                WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12 \
                AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12\
                ) AND "places"."rowid" IS NOT NULL)) AND (ST_Contains("districts"."boundary", "places"."location") = 1)
                WHERE (("districts"."id") = (1))
                ORDER BY "places"."id"
                """
        )
    }
}
