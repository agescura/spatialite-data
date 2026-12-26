import Foundation
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct GPXTests {
    @Test func eachTrackIsARow() throws {
        try withDatabaseWriter { database in
            try database.write { db in
                try ImportedTrack.importing(try #require(TrackFile.watch.tracks)).execute(db)
                try ImportedTrack.importing(try #require(TrackFile.googleEarth.tracks)).execute(db)

                let tracks = try ImportedTrack.order(by: \.id).fetchAll(db)
                #expect(tracks.map(\.name) == ["Down to the port", "Up to the castle", "Down from the castle"])
                #expect(tracks.map { $0.path.coordinates.map(\.count) } == [[3], [2, 3], [3]])
                let start = try #require(tracks.first?.path.coordinates.first?.first)
                let time = try Date("2026-10-03T07:30:00Z", strategy: .iso8601)
                #expect(start.coordinate == Center.catalunya.coordinate)
                #expect(start.elevation == 18)
                #expect(start.measure == time.timeIntervalSince1970)
            }
        }
    }

    @Test func isWhatThePlainSQLSays() throws {
        try withDatabaseWriter { database in
            try database.write { db in
                try ImportedTrack.importing(try #require(TrackFile.watch.tracks)).execute(db)
                let castle = try #require(try ImportedTrack.summaries.fetchAll(db).first)
                #expect(castle.name == "Up to the castle")
                let (start, end, meters, text) = try #require(
                    try #sql(
                        """
                        WITH expected AS (
                            SELECT strftime('%s', '2026-10-04 16:00:00') + 0 AS t,
                            GeomFromText('LINESTRING(2.1519 41.3711, 2.1535 41.3685)', 4326) AS first,
                            GeomFromText('LINESTRING(2.156 41.367, 2.158 41.3641, 2.1662 41.3636)', 4326) AS second
                        )
                        SELECT t, t + 55 * 60, ST_Length(first, 1) + ST_Length(second, 1), AsText(GeomFromText(
                            'MULTILINESTRING ZM((2.1519 41.3711 45 ' || t || ', 2.1535 41.3685 80 ' || (t + 480)
                            || '), (2.156 41.367 72 ' || (t + 1800) || ', 2.158 41.3641 120 ' || (t + 2400)
                            || ', 2.1662 41.3636 173 ' || (t + 3300) || '))', 4326
                        ))
                        FROM expected
                        """,
                        as: (Int, Int, Double, String).self
                    )
                    .fetchOne(db)
                )
                #expect(castle.start == Double(start) && castle.end == Double(end))
                #expect(abs(castle.meters - meters) < 0.001)
                #expect(try ImportedTrack.find(castle.id).select { $0.path.wkt() }.fetchOne(db) == text)
                // From 45 to 80, and after the pause from 72 to 173.
                #expect(abs(castle.ascent - 136) < 0.001)
            }
        }
    }

    // The route for Sunday has no times, so it is not a track.
    @Test func theMapHasEveryLine() throws {
        #expect(try lines(of: .watch) == [3, 3, 2, 3])
        #expect(TrackFile.watch.tracks?.map(\.name) == ["Down to the port", "Up to the castle"])
        #expect(try lines(of: .googleEarth) == [3])
    }

    @Test func aFileThatIsCutHasNothing() throws {
        #expect(TrackFile.broken.tracks == nil)
        #expect(try lines(of: .broken) == nil)
    }

    @Test func generatesTheSQLInTheComments() throws {
        let tracks = try #require(TrackFile.googleEarth.tracks)
        let path = try #require(tracks.first).geometry.queryFragment.debugDescription
        #expect(path.hasPrefix("GeomFromWKB(") && path.hasSuffix(", 4326)"))
        #expect(
            ImportedTrack.importing(tracks).query.debugDescription == """
                INSERT INTO "importedTracks"
                ("id", "name", "path")
                VALUES
                (NULL, 'Down from the castle', \(path))
                """
        )

        let line = Geometry<MultiLineString>(tracks.flatMap { $0.geometry.coordinates.map { $0.map(\.coordinate) } })
        #expect(
            TrackFile.googleEarth.allLines.query.debugDescription
                == "SELECT \(line.queryFragment.debugDescription) AS \"lines\""
        )
        #expect(TrackFile.broken.allLines.query.debugDescription == #"SELECT NULL AS "lines""#)

        let column = #""importedTracks"."path""#
        #expect(
            ImportedTrack.summaries.query.debugDescription == """
                SELECT "importedTracks"."id" AS "id", "importedTracks"."name" AS "name", \
                ST_MinM(\(column)) AS "start", ST_MaxM(\(column)) AS "end", \
                ST_Length(\(column), 1) AS "meters", \
                (WITH RECURSIVE "parts"("part") AS (\
                SELECT 1 UNION ALL SELECT "part" + 1 FROM "parts" WHERE "part" < ST_NumGeometries(\(column))) \
                SELECT sum(UphillHeight(ST_GeometryN(\(column), "part"))) FROM "parts") AS "ascent"
                FROM "importedTracks"
                ORDER BY "importedTracks"."id" DESC
                """
        )
    }

    /// How many points each line has.
    private func lines(of file: TrackFile) throws -> [Int]? {
        let contents = try withDatabase { try #require(try file.allLines.fetchOne($0)) }
        return contents.lines?.coordinates.map(\.count)
    }
}
