import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct FieldOfViewTests {
    // The formula of the direction and the distance of each place, without any area.
    @Test(arguments: Center.allCases, CompassPoint.allCases)
    func seesWhatThePlainSQLSays(center: Center, direction: CompassPoint) throws {
        try withDatabase { db in
            for width in [30.0, 60, 90, 180] {
                let request = Lookout(center: center, direction: direction, width: width)
                let (latitude, longitude) = (center.coordinate.latitude, center.coordinate.longitude)
                let all = try #sql(
                    """
                    SELECT id, degrees(atan2(
                        sin(radians(ST_X(location) - \(longitude))) * cos(radians(ST_Y(location))),
                        cos(radians(\(latitude))) * sin(radians(ST_Y(location)))
                            - sin(radians(\(latitude))) * cos(radians(ST_Y(location)))
                            * cos(radians(ST_X(location) - \(longitude)))
                    ))
                    FROM places
                    WHERE ST_Distance(location, MakePoint(\(longitude), \(latitude), 4326), 1) BETWEEN 1 AND 2500
                    ORDER BY ST_Distance(location, MakePoint(\(longitude), \(latitude), 4326), 1)
                    """,
                    as: (Place.ID, Double).self
                )
                .fetchAll(db)
                let expected = all.filter { _, bearing in
                    abs((bearing - direction.bearing).remainder(dividingBy: 360)) < width / 2
                }
                #expect(try request.fetch(db).places.map(\.id) == expected.map(\.0))
            }
        }
    }

    @Test func looksToTheNorthOnBothSidesOfZero() throws {
        try withDatabase { db in
            let request = Lookout(center: .catalunya, direction: .north, width: 90)
            let places = try request.fetch(db).places
            #expect(places.contains { ($0.bearing ?? 0) > 300 })
            #expect(places.contains { ($0.bearing ?? 360) < 60 })
            for place in places {
                let turn = try #require(request.turn(to: place))
                #expect(abs(turn) <= 45)
            }
        }
    }

    @Test func thePlaceWhereYouAreIsNotInFrontOfYou() throws {
        try withDatabase { db in
            for direction in CompassPoint.allCases {
                let places = try Lookout(center: .catalunya, direction: direction, width: 180).fetch(db).places
                #expect(!places.contains { $0.name == "Plaça de Catalunya" })
            }
        }
    }

    @Test func aWideViewHasMorePoints() {
        #expect(Lookout(width: 30).area.coordinates[0].count == 9)
        #expect(Lookout(width: 180).area.coordinates[0].count == 39)
        #expect(Lookout().area.coordinates[0].first == Lookout().area.coordinates[0].last)
    }

    @Test func generatesTheSQLInTheComment() {
        let request = Lookout()
        let here = request.center.coordinate.point
        let place = #""places"."location""#
        let point = here.queryFragment.debugDescription
        let area = request.area.queryFragment.debugDescription
        let index = Place.columns.location.spatialIndexIntersects(.bounds(of: request.area)).queryFragment
        let bearing = here.bearing(to: Place.columns.location).queryFragment
        let sql = """
            SELECT "places"."id" AS "id", "places"."name" AS "name", \(place) AS "location", \
            \(bearing.debugDescription) AS "bearing", ST_Distance(\(place), \(point), 1) AS "meters"
            FROM "places"
            WHERE ((\(index.debugDescription)) AND (ST_Within(\(place), \(area)) = 1))
            ORDER BY ST_Distance(\(place), \(point), 1)
            """
        #expect(request.query.query.debugDescription == sql)
    }
}
