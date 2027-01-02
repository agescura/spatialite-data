import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct SharingTests {
    @Test(arguments: [1, 2], [0.0, 200, 500])
    func hidesTheSameMetersOfEachEnd(id: TimedHike.ID, hidden: Double) throws {
        try withDatabase { db in
            let shared = try #require(try TimedHike.shared(id: id, hiding: hidden).fetchOne(db))
            let path = try #require(shared.path)
            let zone = SRID.utm(around: Center.catalunya.coordinate)
            let length = try TimedHike.find(id).select { $0.path.transform(to: zone).length() }.fetchOne(db)
            let total = try #require(length ?? nil)
            #expect(abs(try #require(shared.meters) - (total - 2 * hidden)) < 0.01)
            let hike = try #require(try TimedHike.find(id).fetchOne(db)).path.coordinates
            // The elevation and the time of the new ends are between the ones of the hike.
            let first = try #require(path.coordinates.first)
            let last = try #require(path.coordinates.last)
            #expect(first.measure >= hike[0].measure && last.measure <= hike[hike.count - 1].measure)
            #expect((first.measure == hike[0].measure) == (hidden == 0))
            #expect(first.elevation >= 45 && first.elevation <= 173)
        }
    }

    @Test func isWhatThePlainSQLSays() throws {
        try withDatabase { db in
            let path = try #require(try TimedHike.shared(id: 1, hiding: 200).fetchOne(db)?.path)
            let plain = try #sql(
                """
                SELECT AsEWKT(ST_Transform(Line_Substring(line, 200 / ST_Length(line), 1 - 200 / ST_Length(line)), 4326))
                FROM (SELECT ST_Transform(path, 32631) AS line FROM timedHikes WHERE id = 1)
                """,
                as: String.self
            )
            .fetchOne(db)
            let typed = try #sql("SELECT AsEWKT(\(path))", as: String.self).fetchOne(db)
            #expect(typed == plain)
            #expect(typed?.hasPrefix("SRID=4326;LINESTRING") == true)
        }
    }

    @Test func whatIsHiddenIsNotInTheTexts() throws {
        try withDatabase { db in
            let hike = try #require(try TimedHike.find(1).fetchOne(db))
            let whole = try #require(try TimedHike.shared(id: 1, hiding: 0).fetchOne(db))
            let shared = try #require(try TimedHike.shared(id: 1, hiding: 200).fetchOne(db))
            // The first point of the hike, as it is written in the file.
            #expect(whole.gpx?.contains(#"lat="41.3711""#) == true)
            #expect(shared.gpx?.contains(#"lat="41.3711""#) == false)
            let path = try #require(shared.path)
            let start = hike.path.coordinates[0].coordinate.point
            let closest = try #sql("SELECT \(path.distance(to: start))", as: Double.self).fetchOne(db)
            #expect((closest ?? 0) > 150)
        }
    }

    @Test func aHikeThatIsShorterThanWhatIsHiddenIsNotShared() throws {
        try withDatabase { db in
            let shared = try #require(try TimedHike.shared(id: 1, hiding: 1_000).fetchOne(db))
            #expect(shared.path == nil)
            #expect(shared.meters == nil)
            #expect(shared.gpx == nil)
            #expect(shared.encodedPolyline == nil)
        }
    }

    @Test func otherAppsReadTheTexts() throws {
        try withDatabase { db in
            let shared = try #require(try TimedHike.shared(id: 2, hiding: 200).fetchOne(db))
            let path = try #require(shared.path).coordinates
            let gpx = try #require(shared.gpx)
            let tracks = try #require(NamedGeometry<MultiLineStringZM>.fromGPX(gpx))
            #expect(tracks.map(\.name) == ["Down from the castle"])
            let track = try #require(tracks.first?.geometry.coordinates.first)
            #expect(track.count == path.count)
            let text = try #require(shared.encodedPolyline)
            let line = try #require(Geometry<LineString>(encodedPolyline: text))
            #expect(line.coordinates.count == path.count)
            for (index, position) in path.enumerated() {
                #expect(abs(track[index].coordinate.latitude - position.coordinate.latitude) < 0.000_001)
                #expect(abs(track[index].coordinate.longitude - position.coordinate.longitude) < 0.000_001)
                #expect(abs(track[index].elevation - position.elevation) < 0.1)
                #expect(abs(track[index].date.timeIntervalSince(position.date)) < 1)
                #expect(abs(line.coordinates[index].latitude - position.coordinate.latitude) < 0.000_01)
            }
        }
    }

    @Test func generatesTheSQLInTheComment() {
        let line = #"ST_Transform("timedHikes"."path", 32631)"#
        let whole = #"(SELECT CASE WHEN ST_Length("g1") < 1e999 THEN "g1" END FROM (SELECT \#(line) AS "g1"))"#
        let part = "Line_Substring(\(whole), 200.0 / ST_Length(\(line)), 1 - 200.0 / ST_Length(\(line)))"
        #expect(
            TimedHike.shared(id: 1, hiding: 200).query.debugDescription == """
                SELECT "timedHikes"."name" AS "name", \
                CASE WHEN ST_Length(\(line)) > 2 * 200.0 THEN ST_Transform(\(part), 4326) END AS "path", \
                CASE WHEN ST_Length(\(line)) > 2 * 200.0 THEN ST_Length(\(part)) END AS "meters"
                FROM "timedHikes"
                WHERE (("timedHikes"."id") = (1))
                """
        )
    }
}
