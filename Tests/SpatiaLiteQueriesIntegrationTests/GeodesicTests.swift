import Foundation
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

private func place(_ latitude: Double, _ longitude: Double) -> Coordinate {
    Coordinate(latitude: latitude, longitude: longitude)
}

private func box(south: Double, west: Double, north: Double, east: Double) -> [Coordinate] {
    [place(south, west), place(south, east), place(north, east), place(north, west), place(south, west)]
}

extension Double {
    fileprivate func isApproximately(_ other: Double) -> Bool { (self - other).magnitude < 1e-9 }
}

struct GeodesicTests {
    private func database(_ systems: ReferenceSystems = .wgs84) throws -> DatabaseQueue {
        var configuration = Configuration()
        configuration.installSpatiaLite()
        let database = try DatabaseQueue(configuration: configuration)
        try database.write { try $0.initializeSpatialMetadata(systems) }
        return database
    }

    // The distance back is the one of SpatiaLite, and the direction is on a sphere, so it can be some tenths of a degree
    // different.
    @Test(arguments: [place(41.387, 2.17), place(-33.86, 151.2), place(0, 179.99), place(69.6, -179.9)])
    func aDestinationIsAtItsDistance(start: Coordinate) throws {
        try database().read { db in
            for (index, meters) in [0.5, 100, 12_345, 1_000_000, 9_000_000].enumerated() {
                for bearing in stride(from: 0.0, to: 360, by: 22.5) {
                    let end = start.destination(meters: meters, bearing: bearing)
                    #expect(abs(end.latitude) <= 90 && abs(end.longitude) <= 180)
                    let (distance, direction) = try #require(
                        try Select(
                            Geometry<Point>(start).distance(to: Geometry<Point>(end)),
                            Geometry<Point>(start).bearing(to: Geometry<Point>(end))
                        )
                        .fetchOne(db)
                    )
                    #expect(abs(distance - meters) < 0.001, "\(meters) m to \(bearing)")
                    // The far ones go around the ellipsoid.
                    guard index < 4, let direction else { continue }
                    let turn = abs(direction - bearing)
                    #expect(min(turn, 360 - turn) < 0.25, "\(meters) m to \(bearing)")
                }
            }
        }
    }

    @Test func aDestinationCanBeAnywhere() {
        let start = place(41.387, 2.17)
        #expect(start.destination(meters: 0, bearing: 45).latitude.isApproximately(41.387))
        #expect(start.destination(meters: -100, bearing: 90).longitude < 2.17)
        let (forward, turned) = (start.destination(meters: 500, bearing: -90), start.destination(meters: 500, bearing: 270))
        #expect(forward.longitude.isApproximately(turned.longitude))
        // Beyond the pole, and from it.
        let beyond = place(89, 10).destination(meters: 200_000, bearing: 0)
        #expect(beyond.latitude < 90 && beyond.longitude.isApproximately(-170))
        #expect(place(90, 0).destination(meters: 1_000, bearing: 180).latitude < 90)
        // The 180° meridian keeps its side.
        for side in [180.0, -180] { #expect(place(0, side).destination(meters: 1_000, bearing: 0).longitude == side) }
        // A distance that has no sense gives a number that has none, and does not stop the app.
        for meters in [Double.nan, .infinity, 1e300] { _ = start.destination(meters: meters, bearing: 0) }
        #expect(place(.nan, 2).destination(meters: 1, bearing: 0).latitude.isNaN)
    }

    // Between two parallels and two meridians, the area on the ellipsoid has a formula.
    @Test(arguments: [(41.0, 2.0, 42.0, 3.0), (60, 2, 60.1, 2.2), (-85, 100, -84, 110), (-1, -180, 1, -179), (-90, -180, 90, 180)])
    func theAreaIsTheOneOfTheEllipsoid(south: Double, west: Double, north: Double, east: Double) throws {
        func height(_ latitude: Double) -> Double {
            let squaredEccentricity = 0.0066943799901413165
            let eccentricity = squaredEccentricity.squareRoot()
            let sine = sin(latitude * .pi / 180)
            return (1 - squaredEccentricity) * (
                sine / (1 - squaredEccentricity * sine * sine)
                    - log((1 - eccentricity * sine) / (1 + eccentricity * sine)) / (2 * eccentricity)
            )
        }
        let expected = 6_378_137 * 6_378_137 * (east - west) * .pi / 360 * (height(north) - height(south))
        let area = Geometry<Polygon>([box(south: south, west: west, north: north, east: east)])
        for systems in [ReferenceSystems.wgs84, .all] {
            let measured: Double? = try database(systems).read {
                try Select<Double?, _, _>(area.area()).fetchOne($0) ?? nil
            }
            #expect(abs(try #require(measured) / expected - 1) < 1e-9)
        }
    }

    // The EPSG code of the same projection.
    @Test func theAreaIsTheOneOfThePlainSQL() throws {
        let area = Geometry<MultiPolygon>([
            [box(south: 41.3, west: 2.1, north: 41.4, east: 2.2), box(south: 41.32, west: 2.12, north: 41.34, east: 2.15)],
            [[place(-17, 179), place(-16, 180), place(-16.5, 180), place(-17, 179)]],
        ])
        let missing: Geometry<Polygon>? = nil
        let database = try database(.all)
        let (measured, nothing) = try #require(try database.read { try Select(area.area(), missing.area()).fetchOne($0) })
        let plain = try database.read { db in
            try #sql("SELECT ST_Area(ST_Transform(\(area), 6933))", as: Double.self).fetchOne(db)
        }
        #expect(abs(try #require(measured) / #require(plain) - 1) < 1e-9)
        #expect(nothing == nil)
    }

    private static let lines: [Geometry<LineString>] = [
        Geometry([place(41.38, 2.1), place(41.4, 2.15), place(41.36, 2.2)]),
        Geometry([place(41.5, 2.05), place(41.42, 2.16), place(41.6, 2.3)]),
        Geometry([place(41.3, 2.6), place(41.45, 2.4)]),
        Geometry([place(59.9, 10.6), place(60, 10.9)]),
        Geometry([place(59.95, 11.2), place(60.2, 11)]),
        Geometry([place(-33.9, 151.2), place(-33.7, 151.3)]),
    ]

    // It compares many points of one line, and its vertices, with the ones of the other.
    @Test(arguments: [(0, 1), (0, 2), (1, 2), (3, 4)])
    func measuresBetweenTwoLines(first: Int, second: Int) throws {
        let (line, other) = (Self.lines[first], Self.lines[second])
        let points = 300
        let (distance, back, closest) = try database().read { db in
            let distances = try #require(
                try Select<Double, _, _>(line.distance(to: other)).fetchOne(db)
            )
            return (
                distances, try Select<Double, _, _>(other.distance(to: line)).fetchOne(db),
                try #sql(
                    """
                    WITH RECURSIVE "points"("n") AS (
                        SELECT 0 UNION ALL SELECT "n" + 1 FROM "points" WHERE "n" < \(raw: points)
                    )
                    SELECT min(ST_Distance("a", "b", 1)) FROM
                    (SELECT ST_Line_Interpolate_Point(\(line), "n" * 1.0 / \(raw: points)) AS "a" FROM "points"
                    UNION ALL SELECT ST_PointN(\(line), "n") FROM "points" WHERE "n" BETWEEN 1 AND ST_NumPoints(\(line))),
                    (SELECT ST_Line_Interpolate_Point(\(other), "n" * 1.0 / \(raw: points)) AS "b" FROM "points"
                    UNION ALL SELECT ST_PointN(\(other), "n") FROM "points" WHERE "n" BETWEEN 1 AND ST_NumPoints(\(other)))
                    """,
                    as: Double.self
                )
                .fetchOne(db)
            )
        }
        #expect(abs(distance / (try #require(closest)) - 1) < 0.001)
        #expect(distance <= closest! * 1.00001)
        #expect(abs(distance - back!) < 1e-6)
    }

    @Test func whatTouchesIsAtNoDistance() throws {
        let district = Geometry<Polygon>([box(south: 41.3, west: 2.1, north: 41.4, east: 2.2)])
        let neighbour = Geometry<Polygon>([box(south: 41.3, west: 2.2, north: 41.4, east: 2.3)])
        let apart = Geometry<Polygon>([box(south: 41.3, west: 2.3, north: 41.4, east: 2.4)])
        let missing: Geometry<Polygon>? = nil

        let (inside, touching, away, nothing) = try #require(
            try database().read { db in
                try Select(
                    district.distance(to: Self.lines[0]), district.distance(to: neighbour), district.distance(to: apart),
                    district.distance(to: missing)
                )
                .fetchOne(db)
            }
        )
        #expect(inside == 0)
        #expect(touching == 0)
        // Between two meridians, the closest places are in the north, but any other is as good for the function.
        let expected = try database().read { db in
            try Double.fetchOne(db, sql: "SELECT ST_Distance(MakePoint(2.2, 41.4, 4326), MakePoint(2.3, 41.4, 4326), 1)")
        }
        #expect(0..<0.002 ~= away / (try #require(expected)) - 1)
        #expect(nothing == nil)
    }

    // The meters do not change if everything turns around the world together.
    @Test(arguments: [(-0.5, 0.4), (0.5, -0.4), (-0.2, -0.9), (0.3, 60), (-0.3, -70)])
    func measuresBetweenTwoLinesAcrossTheMeridian(first: Double, second: Double) throws {
        func line(_ longitude: Double, around center: Double) -> Geometry<LineString> {
            Geometry([place(-17, longitude), place(-16.8, longitude + 0.1)].map {
                Coordinate(latitude: $0.latitude, longitude: ($0.longitude + center).remainder(dividingBy: 360))
            })
        }
        let (there, here) = try #require(
            try database().read { db in
                try Select(
                    line(first, around: 180).distance(to: line(second, around: 180)),
                    line(first, around: 0).distance(to: line(second, around: 0))
                )
                .fetchOne(db)
            }
        )
        #expect(abs(there - here) < 1e-6)
    }
}
