// Makes the database of the tvOS case study "A database inside the app":
//
//     swift run --package-path Examples/CaseStudies/DatabaseGenerator

import Foundation
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData

@Table
struct Fountain {
    let id: Int
    var location: Geometry<Point>
}

/// Gives the same numbers every time, so the tests know which fountains there are.
struct FixedNumberGenerator: RandomNumberGenerator {
    var state: UInt64 = 1

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

/// Made-up places in the area of Barcelona between the sea and the hills.
func randomLocation(using generator: inout some RandomNumberGenerator) -> Coordinate {
    let alongTheSea = Double.random(in: 0...1, using: &generator)
    let toTheHills = Double.random(in: 0...1, using: &generator)
    return Coordinate(
        latitude: 41.362 + 0.050 * alongTheSea + 0.045 * toTheHills,
        longitude: 2.152 + 0.068 * alongTheSea - 0.045 * toTheHills
    )
}

let file = URL(filePath: #filePath).appending(path: "../../../tvOS/Fountains.db").standardized
try? FileManager.default.removeItem(at: file)

let database = try SpatialDatabase(path: file.path())
try database.write { db in
    // Without the 'WGS84', the table of reference systems takes 6 MB.
    _ = try #sql("SELECT InitSpatialMetaData('WGS84')", as: Bool.self).fetchOne(db)
    try #sql(
        """
        CREATE TABLE "fountains" (
            "id" INTEGER PRIMARY KEY NOT NULL
        )
        """
    )
    .execute(db)
    _ = try Fountain.addGeometryColumn(\.location).fetchOne(db)
    var generator = FixedNumberGenerator()
    for id in 1...1_600 {
        let location = Geometry<Point>(randomLocation(using: &generator))
        try Fountain.insert { Fountain(id: id, location: location) }.execute(db)
    }
    _ = try Fountain.createSpatialIndex(\.location).fetchOne(db)
}
try database.writer.vacuum()

print("\(file.path()): \(try Data(contentsOf: file).count / 1_000) KB")
