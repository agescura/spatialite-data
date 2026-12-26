import Foundation
import GRDB
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@DatabaseFunction private func movedNorth(_ geometry: Geometry<Point>) -> Geometry<Point> {
    Geometry(Coordinate(latitude: geometry.coordinates.latitude + 1, longitude: geometry.coordinates.longitude))
}

struct GeometryBindingTests {
    let database: any DatabaseWriter

    init() throws {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        configuration.prepareDatabase { db in
            db.add(function: $movedNorth)
        }
        database = try DatabaseQueue(configuration: configuration)
        try database.writeWithoutTransaction { db in
            try db.execute(sql: "SELECT InitSpatialMetaData(1)")
        }
    }

    @Test func theBindingIsTheBlobThatSpatiaLiteWrites() throws {
        let ring = [
            Coordinate(latitude: 41.38, longitude: 2.16),
            Coordinate(latitude: 41.38, longitude: 2.17),
            Coordinate(latitude: 41.39, longitude: 2.17),
            Coordinate(latitude: 41.38, longitude: 2.16),
        ]
        let hole = [
            Coordinate(latitude: 41.382, longitude: 2.166),
            Coordinate(latitude: 41.382, longitude: 2.168),
            Coordinate(latitude: 41.384, longitude: 2.168),
            Coordinate(latitude: 41.382, longitude: 2.166),
        ]
        let south = [Coordinate(latitude: -33.87, longitude: -151.21), Coordinate(latitude: 0, longitude: 0)]
        let highRing = ring.map { ElevatedCoordinate($0, elevation: 12) }

        try expectNativeBlob(Geometry<Point>(ring[0]))
        try expectNativeBlob(Geometry<LineString>(south))
        try expectNativeBlob(Geometry<Polygon>([ring, hole]))
        try expectNativeBlob(Geometry<MultiPoint>(ring))
        try expectNativeBlob(Geometry<MultiLineString>([ring, south]))
        try expectNativeBlob(Geometry<MultiPolygon>([[ring, hole], [ring]]))
        try expectNativeBlob(Geometry<Curves>([south]))
        try expectNativeBlob(Geometry<Surface>([[ring]]))
        try expectNativeBlob(Geometry<PointZ>(highRing[0]))
        try expectNativeBlob(Geometry<LineStringZ>(highRing))
        try expectNativeBlob(Geometry<MultiLineStringZ>([highRing, highRing]))
        try expectNativeBlob(Geometry<PolygonZ>([highRing]))
        try expectNativeBlob(Geometry<MultiPointZ>(highRing))
        try expectNativeBlob(Geometry<MultiPolygonZ>([[highRing], [highRing]]))
        try expectNativeBlob(Geometry<GeometryCollection>([.point(ring[0]), .lineString(south), .polygon([ring, hole])]))
        try expectNativeBlob(Geometry<GeometryCollection>([.pointZ(highRing[0]), .lineStringZ(highRing), .polygonZ([highRing])]))
        try expectNativeBlob(
            Geometry<GeometryCollection>([.point(ring[0]), .pointZ(highRing[0]), .lineString(south), .polygon([ring])])
        )
    }

    @Test func aCollectionWithSomeElevationsKeepsItsCoordinates() throws {
        let a = Coordinate(latitude: 41.38, longitude: 2.16)
        let b = Coordinate(latitude: 41.39, longitude: 2.17)
        let c = Coordinate(latitude: 41.38, longitude: 2.17)
        let top = ElevatedCoordinate(a, elevation: 12)
        let ground = [a, b, c, a].map { ElevatedCoordinate($0, elevation: 0) }
        // SpatiaLite saves the points first, then the lines and then the areas.
        let mixed = Geometry<GeometryCollection>([.pointZ(top), .lineString([a, b]), .polygon([[a, b, c, a]])])

        let saved = try database.read { db in
            try #sql("SELECT \(mixed)", as: Geometry<GeometryCollection>.self).fetchOne(db)
        }

        #expect(saved?.coordinates == [.pointZ(top), .lineStringZ(Array(ground.prefix(2))), .polygonZ([ground])])
    }

    @Test func aDatabaseFunctionReturnsAGeometry() throws {
        let point = Geometry<Point>(Coordinate(latitude: 41.387, longitude: 2.17))

        let text = try database.read { db in
            try #sql("SELECT AsText(\($movedNorth(point)))", as: String?.self).fetchOne(db) ?? nil
        }

        #expect(text == "POINT(2.17 42.387)")
    }

    private func expectNativeBlob<Shape>(
        _ geometry: Geometry<Shape>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let native = try database.read { db in
            try Data.fetchOne(db, sql: "SELECT GeomFromWKB(?, 4326)", arguments: [Data(geometry.wkb)])
        }
        let blob = try #require(native, sourceLocation: sourceLocation)
        #expect(geometry.queryBinding == .blob([UInt8](blob)), sourceLocation: sourceLocation)
    }
}
