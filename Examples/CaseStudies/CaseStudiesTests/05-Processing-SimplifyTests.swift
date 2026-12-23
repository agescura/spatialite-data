import Dependencies
import SpatiaLiteQueries
import SQLiteData
import Testing

@testable import CaseStudies

struct SimplifyTests {
    @Test(arguments: [(1.0, 506), (5, 174), (10, 20), (25, 11)])
    func staysInsideTheTolerance(tolerance: Double, points: Int) throws {
        try withDatabase { db in
            let recording = try #require(try Recording.simplified(tolerance: tolerance).fetchOne(db))
            #expect(recording.recorded.coordinates.count == 601)
            #expect(recording.simplified?.coordinates.joined().count == points)
            let deviation = try #require(recording.deviation)
            #expect(deviation > 0 && deviation <= tolerance)
            #expect(try #require(recording.simplifiedLength) < recording.recordedLength)
        }
    }

    @Test func takesLessSpace() throws {
        try withDatabase { db in
            let recording = try #require(try Recording.simplified(tolerance: 10).fetchOne(db))
            #expect(recording.recordedBytes == 9664)
            #expect(recording.compressedBytes == 4872)
            #expect(recording.simplifiedBytes == 224)
            let blob = try Recording.select { $0.path.compressed().blob() }.fetchOne(db)
            #expect(blob?.bytes.count == recording.compressedBytes)
        }
    }

    @Test func compressingKeepsEveryPoint() throws {
        try withDatabase { db in
            let recorded = try #require(try Recording.select(\.path).fetchOne(db))
            let compressed = try #require(try Recording.select { $0.path.compressed() }.fetchOne(db))
            #expect(compressed.coordinates.count == recorded.coordinates.count)
            for (before, after) in zip(recorded.coordinates, compressed.coordinates) {
                #expect(abs(before.latitude - after.latitude) < 0.000_000_001)
                #expect(abs(before.longitude - after.longitude) < 0.000_000_001)
            }
        }
    }

    @Test func generatesTheSQLInTheComment() {
        #expect(
            Recording.simplified(tolerance: 10).query.debugDescription == """
                SELECT "recordings"."path" AS "recorded", \
                ST_Length("recordings"."path", 1) AS "recordedLength", \
                length("recordings"."path") AS "recordedBytes", \
                length(CompressGeometry("recordings"."path")) AS "compressedBytes", \
                ST_Transform(ST_SimplifyPreserveTopology(\
                ST_Transform("recordings"."path", 32631), 10.0), 4326) AS "simplified", \
                ST_Length(ST_Transform(ST_SimplifyPreserveTopology(\
                ST_Transform("recordings"."path", 32631), 10.0), 4326), 1) AS "simplifiedLength", \
                length(CompressGeometry(ST_Transform(ST_SimplifyPreserveTopology(\
                ST_Transform("recordings"."path", 32631), 10.0), 4326))) AS "simplifiedBytes", \
                ST_HausdorffDistance(ST_Transform("recordings"."path", 32631), \
                ST_SimplifyPreserveTopology(ST_Transform("recordings"."path", 32631), 10.0)) AS "deviation"
                FROM "recordings"
                """
        )
    }

    private func withDatabase(_ operation: (Database) throws -> Void) throws {
        try withDependencies {
            try $0.bootstrapDatabase()
        } operation: {
            @Dependency(\.defaultDatabase) var database
            try database.read(operation)
        }
    }
}
