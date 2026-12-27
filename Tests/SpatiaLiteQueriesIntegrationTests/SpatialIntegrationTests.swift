import Dependencies
import DependenciesTestSupport
import SpatiaLiteData
import SpatiaLiteQueries
import SQLiteData
import Testing

@MainActor
@Suite(
    .dependencies {
        $0.defaultDatabase = try spatialDatabase()
    }
)
struct SpatialIntegrationTests {
    @Dependency(\.defaultDatabase) var database

    let gracia = Track(
        id: 1,
        name: "Por Gràcia",
        geometry: Geometry([[
            Coordinate(latitude: 41.3870, longitude: 2.1650),
            Coordinate(latitude: 41.3900, longitude: 2.1650),
            Coordinate(latitude: 41.3930, longitude: 2.1650),
        ]])
    )
    let seafront = Track(
        id: 2,
        name: "Al mar",
        geometry: Geometry([[
            Coordinate(latitude: 41.3870, longitude: 2.1700),
            Coordinate(latitude: 41.3800, longitude: 2.1700),
        ]])
    )

    static func tracks(passingWithin meters: Double, of center: Coordinate) -> some SelectStatementOf<Track> {
        Track
            .where { $0.geometry.isWithin(meters: meters, of: center) }
            .order(by: \.id)
    }

    @Test func insertsAndReadsBackGeometries() throws {
        try database.write { db in
            try Track.insert { gracia }.execute(db)
        }

        let tracks = try database.read { try Track.all.fetchAll($0) }

        #expect(tracks == [gracia])
    }

    @Test func findsTheTracksThatPassThroughAPlace() throws {
        try database.write { db in
            try Track.insert {
                gracia
                seafront
            }
            .execute(db)
        }

        let nearGracia = try database.read {
            try Self.tracks(passingWithin: 100, of: Coordinate(latitude: 41.3900, longitude: 2.1660)).fetchAll($0)
        }
        let nearBoth = try database.read {
            try Self.tracks(passingWithin: 500, of: Coordinate(latitude: 41.3870, longitude: 2.1675)).fetchAll($0)
        }
        let nowhere = try database.read {
            try Self.tracks(passingWithin: 100, of: Coordinate(latitude: 41.4000, longitude: 2.2000)).fetchAll($0)
        }

        #expect(nearGracia.map(\.id) == [1])
        #expect(nearBoth.map(\.id) == [1, 2])
        #expect(nowhere.isEmpty)
    }

    @Test func aggregatesTheTracksIntoOneWalkedArea() async throws {
        try await database.write { db in
            try Track.insert {
                gracia
                seafront
            }
            .execute(db)
        }
        let srid = SRID.utm(around: Coordinate(latitude: 41.39, longitude: 2.17))

        @FetchOne(
            Track.select {
                $0.geometry.transform(to: srid).union().buffer(meters: 15).transformToWGS84().asGeometry()
            }
        )
        var area: Geometry<Surface>? = nil
        try await $area.load()
        @FetchAll(Track.select { $0.geometry.points().asGeometry() })
        var points: [Geometry<MultiPoint>?]
        try await $points.load()

        let polygons = try #require(area?.coordinates)
        #expect(polygons.count == 2)
        #expect(points.map { $0?.coordinates.count } == [3, 2])
    }

    @Test func anEmptyAggregateIsNil() async throws {
        let srid = SRID.utm(around: Coordinate(latitude: 41.39, longitude: 2.17))

        @FetchOne(Track.select { $0.geometry.transform(to: srid).union().transformToWGS84().wkt() })
        var area: String? = "unset"
        try await $area.load()

        #expect(area == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func fetchAllObservesASpatialQuery() async throws {
        try await database.write { db in
            try Track.insert { gracia }.execute(db)
        }
        @FetchAll(Self.tracks(passingWithin: 500, of: Coordinate(latitude: 41.3870, longitude: 2.1675)))
        var nearby: [Track]
        try await $nearby.load()
        #expect(nearby.map(\.id) == [1])

        try await database.write { db in
            try Track.insert { seafront }.execute(db)
        }

        while nearby.count < 2 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(nearby.map(\.id) == [1, 2])
    }

    @Test func fetchOneReadsAProjectedValue() async throws {
        try await database.write { db in
            try Track.insert { gracia }.execute(db)
        }

        @FetchOne(Track.select { $0.geometry.length() }.where { $0.id.eq(1) })
        var length = 0.0
        try await $length.load()

        #expect(abs(length - 666) < 5)
    }

    @Test func selectsGeoJSONForTheMap() async throws {
        try await database.write { db in
            try Track.insert { seafront }.execute(db)
        }

        @FetchAll(Track.select { TrackShape.Columns(id: $0.id, geoJSON: $0.geometry.geoJSON(precision: 4)) })
        var shapes: [TrackShape]
        try await $shapes.load()

        #expect(shapes == [
            TrackShape(id: 2, geoJSON: #"{"type":"MultiLineString","coordinates":[[[2.17,41.387],[2.17,41.38]]]}"#)
        ])
        #expect(seafront.geometry.geoJSONString(precision: 4) == shapes.first?.geoJSON)
    }

    @Test func readsTheStartOfATrack() async throws {
        try await database.write { db in
            try Track.insert { gracia }.execute(db)
        }

        @FetchOne(Track.select { $0.geometry.startPoint().asGeometry() })
        var start: Geometry<Point>?? = nil
        try await $start.load()

        #expect(start == .some(Geometry(Coordinate(latitude: 41.3870, longitude: 2.1650))))
    }
}

extension SpatialIntegrationTests {
    @Test func spatiaLiteReadsAndWritesLinesWithElevation() throws {
        let lines = Geometry<MultiLineStringZ>([[
            ElevatedCoordinate(Coordinate(latitude: 41.387, longitude: 2.17), elevation: 12),
            ElevatedCoordinate(Coordinate(latitude: 41.39, longitude: 2.171), elevation: 14.5),
        ]])

        let roundTrip = try database.read { db in
            try #sql("SELECT \(lines)", as: Geometry<MultiLineStringZ>.self).fetchOne(db)
        }
        let geoJSON = try database.read { db in
            try #sql("SELECT \(lines.geoJSON(precision: 7))", as: String.self).fetchOne(db)
        }

        #expect(roundTrip == lines)
        #expect(geoJSON == lines.geoJSONString(precision: 7))
    }

    @Test func readsCompressedGeometries() throws {
        let a = Coordinate(latitude: 41.3870, longitude: 2.1650)
        let b = Coordinate(latitude: 41.3901, longitude: 2.1652)
        let c = Coordinate(latitude: 41.3933, longitude: 2.1680)
        let d = Coordinate(latitude: 41.3950, longitude: 2.1710)

        let (line, lines, polygon) = try database.read { db in
            (
                try #sql("SELECT CompressGeometry(\(Geometry<LineString>([a, b, c, d])))", as: Geometry<LineString>.self).fetchOne(db),
                try #sql("SELECT CompressGeometry(\(Geometry<MultiLineString>([[a, b, c], [c, d]])))", as: Geometry<Curves>.self).fetchOne(db),
                try #sql("SELECT CompressGeometry(\(Geometry<Polygon>([[a, b, c, d, a]])))", as: Geometry<Polygon>.self).fetchOne(db)
            )
        }

        let blob = try database.read { db in
            try #sql("SELECT CompressGeometry(\(Geometry<LineString>([a, b, c, d])))", as: [UInt8].self).fetchOne(db)
        }
        #expect(blob.map { Array($0[39..<43]) } == [0x42, 0x42, 0x0F, 0x00])
        #expect(line.map { isClose($0.coordinates, [a, b, c, d]) } == true)
        #expect(lines.map { zip($0.coordinates, [[a, b, c], [c, d]]).allSatisfy { isClose($0, $1) } } == true)
        #expect(polygon.map { isClose($0.coordinates[0], [a, b, c, d, a]) } == true)
    }

    @Test func readsCompressedGeometriesWithElevation() throws {
        let line = [
            ElevatedCoordinate(Coordinate(latitude: 41.3870, longitude: 2.1650), elevation: 12.5),
            ElevatedCoordinate(Coordinate(latitude: 41.3901, longitude: 2.1652), elevation: 18.25),
            ElevatedCoordinate(Coordinate(latitude: 41.3933, longitude: 2.1680), elevation: 31),
            ElevatedCoordinate(Coordinate(latitude: 41.3950, longitude: 2.1710), elevation: 27.75),
        ]
        let lines = Geometry<MultiLineStringZ>([line, Array(line.prefix(2))])

        let (plain, blob, compressed) = try database.read { db in
            (
                try #sql("SELECT \(lines)", as: [UInt8].self).fetchOne(db),
                try #sql("SELECT \(lines.compressed())", as: [UInt8].self).fetchOne(db),
                try #sql("SELECT \(lines.compressed())", as: Geometry<MultiLineStringZ>.self).fetchOne(db)
            )
        }

        #expect(blob.map { Array($0[48..<52]) } == [0x2A, 0x46, 0x0F, 0x00])
        #expect(blob.map(\.count) ?? .max < plain.map(\.count) ?? 0)
        let read = try #require(compressed?.coordinates)
        #expect(read.map(\.count) == [4, 2])
        for (got, expected) in zip(read.joined(), lines.coordinates.joined()) {
            #expect(abs(got.coordinate.latitude - expected.coordinate.latitude) < 1e-6)
            #expect(abs(got.coordinate.longitude - expected.coordinate.longitude) < 1e-6)
            #expect(abs(got.elevation - expected.elevation) < 1e-3)
        }
    }

    @Test func pointsKeepTheirAltitude() throws {
        let top = ElevatedCoordinate(Coordinate(latitude: 41.4137, longitude: 2.153), elevation: 152.5)

        let (made, bound, geoJSON) = try database.read { db in
            (
                try #sql("SELECT MakePointZ(2.153, 41.4137, 152.5, 4326)", as: Geometry<PointZ>.self).fetchOne(db),
                try #sql("SELECT \(Geometry<PointZ>(top))", as: Geometry<PointZ>.self).fetchOne(db),
                try #sql("SELECT AsGeoJSON(\(Geometry<PointZ>(top)))", as: String.self).fetchOne(db)
            )
        }

        #expect(made?.coordinates == top)
        #expect(bound?.coordinates == top)
        #expect(Array(Geometry<PointZ>(top).wkb.prefix(5)) == [0x01, 0xE9, 0x03, 0x00, 0x00])
        #expect(geoJSON == Geometry<PointZ>(top).geoJSONString(precision: 4))
    }

    @Test func readsEveryPieceOfAGeoJSONGeometry() throws {
        let mixed = #"{"type":"GeometryCollection","geometries":[{"type":"Point","coordinates":[2.17,41.387]},{"type":"LineString","coordinates":[[2.17,41.387],[2.17,41.39]]},{"type":"Polygon","coordinates":[[[2.17,41.38],[2.18,41.38],[2.18,41.39],[2.17,41.38]]]}]}"#
        let elevated = #"{"type":"MultiLineString","coordinates":[[[2.17,41.387,12],[2.17,41.39,20]],[[2.18,41.387,30],[2.18,41.39,25]]]}"#
        let point = #"{"type":"Point","coordinates":[2.17,41.387,15]}"#

        let (pieces, lines, single) = try database.read { db in
            (
                try Select<Geometry<GeometryCollection>?, _, _>(Geometry.fromGeoJSON(mixed)).fetchOne(db) ?? nil,
                try Select<Geometry<GeometryCollection>?, _, _>(Geometry.fromGeoJSON(elevated)).fetchOne(db) ?? nil,
                try Select<Geometry<GeometryCollection>?, _, _>(Geometry.fromGeoJSON(point)).fetchOne(db) ?? nil
            )
        }

        let a = Coordinate(latitude: 41.387, longitude: 2.17)
        let b = Coordinate(latitude: 41.39, longitude: 2.17)
        #expect(pieces?.coordinates.count == 3)
        #expect(pieces?.coordinates.first == .point(a))
        #expect(pieces?.coordinates.dropFirst().first == .lineString([a, b]))
        #expect(lines?.coordinates == [
            .lineStringZ([ElevatedCoordinate(a, elevation: 12), ElevatedCoordinate(b, elevation: 20)]),
            .lineStringZ([
                ElevatedCoordinate(Coordinate(latitude: 41.387, longitude: 2.18), elevation: 30),
                ElevatedCoordinate(Coordinate(latitude: 41.39, longitude: 2.18), elevation: 25),
            ]),
        ])
        #expect(single?.coordinates == [.pointZ(ElevatedCoordinate(a, elevation: 15))])
    }

    @Test func aGeometryCollectionSurvivesTheDatabaseAndWritesItsGeoJSON() throws {
        let a = Coordinate(latitude: 41.387, longitude: 2.17)
        let b = Coordinate(latitude: 41.39, longitude: 2.17)
        let walk = Geometry<GeometryCollection>([
            .pointZ(ElevatedCoordinate(b, elevation: 20)),
            .lineStringZ([ElevatedCoordinate(a, elevation: 12), ElevatedCoordinate(b, elevation: 20)]),
        ])
        let flat = Geometry<GeometryCollection>([.lineString([a, b]), .point(a)])

        let (elevated, plain, text, type) = try database.read { db in
            (
                try #sql("SELECT \(walk)", as: Geometry<GeometryCollection>.self).fetchOne(db),
                try #sql("SELECT \(flat)", as: Geometry<GeometryCollection>.self).fetchOne(db),
                try #sql("SELECT AsGeoJSON(\(walk))", as: String.self).fetchOne(db),
                try #sql("SELECT GeometryType(\(walk))", as: String.self).fetchOne(db)
            )
        }

        #expect(elevated == walk)
        #expect(plain?.coordinates == [.point(a), .lineString([a, b])])
        #expect(type == "GEOMETRYCOLLECTION Z")
        #expect(text == walk.geoJSONString(precision: 3))
        #expect(walk.geoJSONString(precision: 3) == #"{"type":"GeometryCollection","geometries":[{"type":"Point","coordinates":[2.17,41.39,20]},{"type":"LineString","coordinates":[[2.17,41.387,12],[2.17,41.39,20]]}]}"#)
    }

    @Test func readsTheLinesOfAnyGeoJSONGeometry() throws {
        let lines = try database.read { db in
            try [
                #"{"type":"LineString","coordinates":[[2.17,41.387,10],[2.17,41.39,20]]}"#,
                #"{"type":"MultiLineString","coordinates":[[[2.17,41.387],[2.17,41.39]],[[2.18,41.387],[2.18,41.39]]]}"#,
                #"{"type":"Point","coordinates":[2.17,41.387]}"#,
            ]
            .map { try Select<Geometry<MultiLineString>?, _, _>(Geometry.fromGeoJSON($0)).fetchOne(db) ?? nil }
        }

        #expect(lines.map { $0?.coordinates } == [
            [[Coordinate(latitude: 41.387, longitude: 2.17), Coordinate(latitude: 41.39, longitude: 2.17)]],
            [
                [Coordinate(latitude: 41.387, longitude: 2.17), Coordinate(latitude: 41.39, longitude: 2.17)],
                [Coordinate(latitude: 41.387, longitude: 2.18), Coordinate(latitude: 41.39, longitude: 2.18)],
            ],
            nil,
        ])
    }

    @Test func readsEveryFeatureOfAGeoJSONFile() throws {
        let point = #"{"type":"Point","coordinates":[2.17,41.387]}"#
        let line = #"{"type":"LineString","coordinates":[[2.17,41.387],[2.18,41.39]]}"#
        let lines = #"{"type":"MultiLineString","coordinates":[[[2.1,41.3],[2.2,41.4]],[[2.3,41.3],[2.4,41.4]]]}"#
        let area = #"{"type":"Polygon","coordinates":[[[2.17,41.38],[2.18,41.38],[2.18,41.39],[2.17,41.38]]]}"#
        let text = features(point, "null", line, lines, #"{"type":"GeometryCollection","geometries":[\#(area),\#(point)]}"#)
        let shapes = "2.17 41.387, 2.18 41.39), (2.1 41.3, 2.2 41.4), (2.3 41.3, 2.4 41.4"

        try expectSameRows(
            Select(
                Geometry<GeometryCollection>.fromGeoJSON(text).wkt(), Geometry<MultiLineString>.fromGeoJSON(text).wkt(),
                Geometry<GeometryCollection>.fromGeoJSON(feature(area)).wkt(),
                Geometry<MultiLineString>.fromGeoJSON(feature(line)).wkt()
            ),
            """
            SELECT
                AsText(ST_Collect(ST_Collect(ST_Collect(
                    GeomFromText('MULTIPOINT(2.17 41.387, 2.17 41.387)', 4326),
                    GeomFromText('LINESTRING(2.17 41.387, 2.18 41.39)', 4326)),
                    GeomFromText('MULTILINESTRING((2.1 41.3, 2.2 41.4), (2.3 41.3, 2.4 41.4))', 4326)),
                    GeomFromText('POLYGON((2.17 41.38, 2.18 41.38, 2.18 41.39, 2.17 41.38))', 4326))),
                AsText(GeomFromText('MULTILINESTRING((\(shapes)))', 4326)),
                AsText(CastToGeometryCollection(SetSRID(GeomFromGeoJSON('\(area)'), 4326))),
                AsText(CastToMultiLineString(SetSRID(GeomFromGeoJSON('\(line)'), 4326)))
            """,
            in: database
        )
    }

    @Test func aFeatureWithoutElevationDoesNotGetOne() throws {
        let point = #"{"type":"Point","coordinates":[2.17,41.387]}"#
        let top = #"{"type":"Point","coordinates":[2.153,41.4137,152.5]}"#
        let (mixed, elevated) = try #require(
            try database.read { db in
                try Select(
                    Geometry<GeometryCollection>.fromGeoJSON(features(top, point)),
                    Geometry<GeometryCollection>.fromGeoJSON(features(top, top))
                )
                .fetchOne(db)
            }
        )
        let place = Coordinate(latitude: 41.4137, longitude: 2.153)
        #expect(mixed?.coordinates == [.point(place), .point(Coordinate(latitude: 41.387, longitude: 2.17))])
        #expect(elevated?.coordinates == Array(repeating: .pointZ(ElevatedCoordinate(place, elevation: 152.5)), count: 2))
    }

    // MKGeoJSONDecoder gives -85° for these ones.
    @Test func aGeoJSONFileCanGoToThePole() throws {
        let area = #"{"type":"Polygon","coordinates":[[[0,-70],[90,-70],[90,-90],[0,-90],[0,-70]]]}"#
        let line = #"{"type":"LineString","coordinates":[[10,86],[10,90]]}"#
        let (shapes, lines) = try #require(
            try database.read { db in
                try Select(Geometry<GeometryCollection>.fromGeoJSON(area), Geometry<MultiLineString>.fromGeoJSON(line))
                    .fetchOne(db)
            }
        )
        let corners = [(-70.0, 0.0), (-70.0, 90.0), (-90.0, 90.0), (-90.0, 0.0), (-70.0, 0.0)]
        #expect(shapes?.coordinates == [.polygon([corners.map(Coordinate.init(latitude:longitude:))])])
        #expect(lines?.coordinates == [[86, 90].map { Coordinate(latitude: $0, longitude: 10) }])
    }

    @Test(arguments: [
        features(), feature("null"), feature(#"{"type":"Point"}"#), feature(#""Point""#),
        features(#"{"type":"Point","coordinates":[2.17,41.387]}"#, #"{"type":"Point","coordinates":["a"]}"#),
        #"{"type":"Feature""#, #"{"type":"FeatureCollection"}"#, #""Feature""#, #"["Feature"]"#, "",
    ])
    func aGeoJSONFileThatIsNotRightHasNoGeometry(text: String) throws {
        let (geometry, lines) = try #require(
            try database.read { db in
                try Select(Geometry<GeometryCollection>.fromGeoJSON(text), Geometry<MultiLineString>.fromGeoJSON(text))
                    .fetchOne(db)
            }
        )
        #expect(geometry == nil)
        #expect(lines == nil)
    }
}

private func feature(_ geometry: String) -> String {
    #"{"type":"Feature","properties":{"name":"A \"Feature\"","geometry":1},"geometry":\#(geometry)}"#
}

private func features(_ geometries: String...) -> String {
    #"{"type":"FeatureCollection","features":[\#(geometries.map(feature).joined(separator: ","))]}"#
}

extension SpatialIntegrationTests {
    static func box(south: Double, west: Double, north: Double, east: Double) -> Geometry<Polygon> {
        Geometry([[
            Coordinate(latitude: south, longitude: west),
            Coordinate(latitude: south, longitude: east),
            Coordinate(latitude: north, longitude: east),
            Coordinate(latitude: north, longitude: west),
            Coordinate(latitude: south, longitude: west),
        ]])
    }

    @Test func findsTheTracksInsideAnArea() throws {
        try database.write { db in
            try Track.insert {
                gracia
                seafront
            }
            .execute(db)
        }
        let area = Self.box(south: 41.386, west: 2.164, north: 41.394, east: 2.166)

        let inside = try database.read { db in
            try Track.where { $0.geometry.isWithin(area) }.select(\.id).fetchAll(db)
        }
        let framed = try database.read { db in
            try Track.where { $0.geometry.spatialIndexIntersects(.bounds(of: area)) }.select(\.id).fetchAll(db)
        }

        #expect(inside == [1])
        #expect(framed == [1])
    }

    @Test func measuresTheLengthOfATrackInsideAnArea() throws {
        try database.write { db in
            try Track.insert { gracia }.execute(db)
        }
        let half = Self.box(south: 41.386, west: 2.164, north: 41.390, east: 2.166)
        let whole = Self.box(south: 41.386, west: 2.164, north: 41.394, east: 2.166)

        let (inHalf, inWhole) = try database.read { db in
            (
                try Track.select { $0.geometry.length(within: half) }.fetchOne(db) ?? nil,
                try Track.select { $0.geometry.length(within: whole) }.fetchOne(db) ?? nil
            )
        }

        #expect(abs((inHalf ?? 0) - 333) < 5)
        #expect(abs((inWhole ?? 0) - 666) < 5)
    }

    @Test func clipsProjectedGeometries() throws {
        try database.write { db in
            try Track.insert { gracia }.execute(db)
        }
        let srid = SRID.utm(around: Coordinate(latitude: 41.39, longitude: 2.165))
        let half = Self.box(south: 41.386, west: 2.164, north: 41.390, east: 2.166)
        let quarter = Self.box(south: 41.386, west: 2.164, north: 41.388, east: 2.166)

        let (line, area) = try database.read { db in
            (
                try Track.select {
                    $0.geometry.transform(to: srid).intersection(half.transform(to: srid)).length()
                }
                .fetchOne(db) ?? nil,
                try Select<Double?, _, _>(
                    half.transform(to: srid).intersection(quarter.transform(to: srid)).area()
                )
                .fetchOne(db) ?? nil
            )
        }
        let expectedArea = try database.read { db in
            try Select<Double?, _, _>(quarter.transform(to: srid).area()).fetchOne(db) ?? nil
        }

        #expect(abs((line ?? 0) - 333) < 5)
        #expect(abs((area ?? 0) - (expectedArea ?? 0)) < 1)
    }

    @Test func keepsThePartOfATrackOutsideAnArea() throws {
        try database.write { db in
            try Track.insert { seafront }.execute(db)
        }
        let area = Self.box(south: 41.383, west: 2.169, north: 41.390, east: 2.171)

        let rest = try database.read { db in
            try Track.select { $0.geometry.difference(area).asGeometry() }.fetchOne(db) ?? nil
        }

        let line = try #require(rest?.coordinates.first)
        #expect(rest?.coordinates.count == 1)
        #expect(isClose(line, [
            Coordinate(latitude: 41.383, longitude: 2.17),
            Coordinate(latitude: 41.380, longitude: 2.17),
        ]))
    }

    @Test func keepsThePartOfAnAreaOutsideAnother() throws {
        let area = Self.box(south: 41.380, west: 2.160, north: 41.390, east: 2.170)
        let cut = Self.box(south: 41.385, west: 2.150, north: 41.395, east: 2.180)

        let rest = try database.read { db in
            try Select<Geometry<Surface>?, _, _>(area.difference(cut).asGeometry()).fetchOne(db) ?? nil
        }

        let polygons = try #require(rest?.coordinates)
        #expect(polygons.count == 1)
        #expect(polygons[0][0].allSatisfy { $0.latitude <= 41.385 + 1e-9 })
    }

    @Test func clipsWithTheResultOfAnotherQuery() throws {
        try database.write { db in
            try Track.insert { gracia }.execute(db)
        }
        let srid = SRID.utm(around: Coordinate(latitude: 41.39, longitude: 2.165))
        let firstHalf = Geometry<LineString>([
            Coordinate(latitude: 41.3870, longitude: 2.1650),
            Coordinate(latitude: 41.3900, longitude: 2.1650),
        ])
        let walked = Track.select { $0.geometry.transform(to: srid).buffer(meters: 15).union().blob() }

        let (outside, blob) = try database.read { db in
            (
                try Select<Double?, _, _>(
                    Geometry<LineString>([
                        Coordinate(latitude: 41.3900, longitude: 2.1650),
                        Coordinate(latitude: 41.3960, longitude: 2.1650),
                    ])
                    .transform(to: srid)
                    .difference(walked)
                    .length()
                )
                .fetchOne(db) ?? nil,
                try Track.select { $0.geometry.transform(to: srid).blob() }.fetchOne(db)
            )
        }
        let inside = try database.read { db in
            try Select<Double?, _, _>(firstHalf.transform(to: srid).difference(walked).length()).fetchOne(db) ?? nil
        }

        #expect(abs((outside ?? 0) - (333 - 15)) < 5)
        #expect(inside == nil)
        #expect(blob?.bytes.first == 0x00)
    }

    @Test func countsWhatLiesOnTheEdgeAsCovered() throws {
        let area = Self.box(south: 41.386, west: 2.164, north: 41.394, east: 2.166)
        let onTheEdge = Geometry<Point>(Coordinate(latitude: 41.390, longitude: 2.166))
        let alongTheEdge = Geometry<LineString>([
            Coordinate(latitude: 41.387, longitude: 2.166),
            Coordinate(latitude: 41.393, longitude: 2.166),
        ])

        let (contains, covers, within, coveredBy) = try database.read { db in
            try Select(
                area.contains(onTheEdge),
                area.covers(onTheEdge),
                alongTheEdge.isWithin(area),
                alongTheEdge.isCovered(by: area)
            )
            .fetchOne(db) ?? (true, false, true, false)
        }

        #expect(!contains)
        #expect(covers)
        #expect(!within)
        #expect(coveredBy)
    }

    @Test func aMissingGeometryHasNoRelations() throws {
        let area = Self.box(south: 41.380, west: 2.160, north: 41.390, east: 2.170)
        let missing = area.intersection(Self.box(south: 41.380, west: 2.260, north: 41.390, east: 2.270))
        let relations = [
            missing.contains(area), area.contains(missing),
            missing.covers(area), area.covers(missing),
            missing.isWithin(area), area.isWithin(missing),
            missing.isCovered(by: area), area.isCovered(by: missing),
            missing.touches(area), area.touches(missing),
            missing.intersects(area), area.intersects(missing),
            missing.crosses(area), area.crosses(missing),
            missing.overlaps(area), area.overlaps(missing),
            missing.isEqual(to: area), area.isEqual(to: missing),
            missing.isDisjoint(from: area), area.isDisjoint(from: missing),
        ]

        let answers = try database.read { db in
            try relations.map { try Select($0).fetchOne(db) }
        }

        #expect(answers == Array(repeating: false, count: relations.count))
    }

    // The area is 10 x 10. Each geometry has only the relations of its row.
    @Test(arguments: [
        ("LINESTRING(-5 5, 15 5)", ["crosses", "intersects"]),
        ("LINESTRING(2 5, 8 5)", ["intersects"]),
        ("LINESTRING(-5 0, 15 0)", ["intersects", "touches"]),
        ("LINESTRING(-5 -5, 15 -5)", ["disjoint"]),
        ("POLYGON((5 5, 15 5, 15 15, 5 15, 5 5))", ["intersects", "overlaps"]),
        ("POLYGON((2 2, 8 2, 8 8, 2 8, 2 2))", ["intersects"]),
        ("POLYGON((10 0, 20 0, 20 10, 10 10, 10 0))", ["intersects", "touches"]),
        ("POLYGON((10 10, 0 10, 0 0, 10 0, 10 10))", ["equal", "intersects"]),
        ("POLYGON((0 0, 5 0, 10 0, 10 10, 0 10, 0 0))", ["equal", "intersects"]),
        ("POINT(5 5)", ["intersects"]),
        ("POINT(20 5)", ["disjoint"]),
        ("GEOMETRYCOLLECTION(POINT(20 5), LINESTRING(-5 -5, 15 -5))", ["disjoint"]),
    ])
    func everyRelationHasItsOwnGeometries(wkt: String, expected: [String]) throws {
        let area = SQLQueryExpression<Spatial<Polygon, Projected, NotNull>>(
            "GeomFromText('POLYGON((0 0, 10 0, 10 10, 0 10, 0 0))', 32631)"
        )
        let other = SQLQueryExpression<Spatial<GeometryCollection, Projected, NotNull>>(
            "GeomFromText(\(bind: wkt), 32631)"
        )

        let relations = try database.read { db in
            try [
                ("crosses", other.crosses(area)),
                ("disjoint", other.isDisjoint(from: area)),
                ("equal", other.isEqual(to: area)),
                ("intersects", other.intersects(area)),
                ("overlaps", other.overlaps(area)),
                ("touches", other.touches(area)),
            ]
            .filter { try Select<Bool, _, _>($0.1).fetchOne(db) == true }.map(\.0)
        }

        #expect(relations == expected)
    }

    @Test func findsNothingInsideAMissingArea() throws {
        try database.write { db in
            try Track.insert { gracia }.execute(db)
        }
        let missing = Self.box(south: 41.386, west: 2.164, north: 41.394, east: 2.166)
            .intersection(Self.box(south: 41.386, west: 2.264, north: 41.394, east: 2.266))

        let (inside, length) = try database.read { db in
            (
                try Track.where { $0.geometry.isWithin(missing) }.select(\.id).fetchAll(db),
                try Track.select { $0.geometry.length(within: missing) }.fetchOne(db) ?? nil
            )
        }

        #expect(inside == [])
        #expect(length == nil)
    }

    @Test func aMissingGeometryHasNoDistance() throws {
        let spot = Geometry<Point>(Coordinate(latitude: 41.387, longitude: 2.17))
        try database.write { db in
            try Track.insert { gracia }.execute(db)
            try SavedSpot.insert {
                SavedSpot(id: 1, geometry: spot)
                SavedSpot(id: 2, geometry: spot)
            }
            .execute(db)
        }
        let area = Self.box(south: 41.388, west: 2.168, north: 41.389, east: 2.172)
        let srid = SRID.utm(around: spot.coordinates)

        let distances = try database.read { db in
            try SavedSpot
                .order(by: \.id)
                .leftJoin(Track.all) { $0.id.eq($1.id) }
                .select { spots, tracks in
                    (
                        spots.geometry.distance(to: tracks.geometry),
                        spots.geometry.distance(to: tracks.geometry.startPoint()),
                        area.distance(to: tracks.geometry.startPoint()),
                        spots.geometry.transform(to: srid).distance(to: tracks.geometry.transform(to: srid))
                    )
                }
                .fetchAll(db)
        }

        #expect(distances.map { rounded($0, $1, $2, $3) } == [[418, 418, 274, 418], [nil, nil, nil, nil]])
    }

    @Test func aMissingRowIsNotInTheSpatialIndex() throws {
        let spot = Geometry<Point>(Coordinate(latitude: 41.387, longitude: 2.17))
        try database.write { db in
            try Track.insert { gracia }.execute(db)
            try SavedSpot.insert {
                SavedSpot(id: 1, geometry: spot)
                SavedSpot(id: 2, geometry: spot)
            }
            .execute(db)
        }
        let frame = SearchFrame.box(
            southWest: Coordinate(latitude: 41.38, longitude: 2.16),
            northEast: Coordinate(latitude: 41.40, longitude: 2.18)
        )
        let spots = SavedSpot.order(by: \.id).leftJoin(Track.all) { $0.id.eq($1.id) }

        let (inIndex, inFrame) = try database.read { db in
            (
                try spots.select { $1.geometry.isInSpatialIndex() }.fetchAll(db),
                try spots.select { $1.geometry.spatialIndexIntersects(frame) }.fetchAll(db)
            )
        }
        let (outOfIndex, outOfFrame) = try database.read { db in
            (
                try spots.where { !$1.geometry.isInSpatialIndex() }.select { spot, _ in spot.id }.fetchAll(db),
                try spots.where { !$1.geometry.spatialIndexIntersects(frame) }.select { spot, _ in spot.id }.fetchAll(db)
            )
        }

        #expect(inIndex == [true, false])
        #expect(inFrame == [true, false])
        #expect(outOfIndex == [2])
        #expect(outOfFrame == [2])
    }

    @Test func nothingIsInAMissingFrame() throws {
        let spot = Geometry<Point>(Coordinate(latitude: 41.387, longitude: 2.165))
        try database.write { db in
            try Track.insert { gracia }.execute(db)
            try SavedSpot.insert {
                SavedSpot(id: 1, geometry: spot)
                SavedSpot(id: 2, geometry: spot)
            }
            .execute(db)
        }

        let inFrame = try database.read { db in
            try SavedSpot
                .order(by: \.id)
                .leftJoin(Track.all) { $0.id.eq($1.id) }
                .select { $0.geometry.spatialIndexIntersects(.bounds(of: $1.geometry)) }
                .fetchAll(db)
        }

        #expect(inFrame == [true, false])
    }

    @Test(arguments: [
        ([], GeometryEncodingError.empty),
        ([[]], .empty),
        ([[Coordinate(latitude: 41.387, longitude: 2.165)]], .lineWithOnePoint),
    ])
    func aTrackWithoutEnoughPointsIsNotSaved(lines: [[Coordinate]], expected: GeometryEncodingError) throws {
        try database.write { db in
            try Track.insert { gracia }.execute(db)
        }

        let inserting = #expect(throws: QueryBindingError.self) {
            try database.write { db in
                try Track.insert { Track(id: 2, geometry: Geometry(lines)) }.execute(db)
            }
        }
        let updating = #expect(throws: QueryBindingError.self) {
            try database.write { db in
                try Track.find(1).update { $0.geometry = Geometry(lines) }.execute(db)
            }
        }

        #expect(inserting?.underlyingError as? GeometryEncodingError == expected)
        #expect(updating?.underlyingError as? GeometryEncodingError == expected)
        #expect(try database.read { try Track.all.fetchAll($0) } == [gracia])
    }

    @available(*, deprecated)
    @Test func aMissingRowIsNotNearby() throws {
        let center = Coordinate(latitude: 41.387, longitude: 2.165)
        try database.write { db in
            try Track.insert {
                gracia
                seafront
            }
            .execute(db)
            try SavedSpot.insert { SavedSpot(id: 1, geometry: Geometry(center)) }.execute(db)
        }
        let tracks = Track.order(by: \.id).leftJoin(SavedSpot.all) { $0.id.eq($1.id) }

        let (within, nearest) = try database.read { db in
            (
                try tracks.select { $1.geometry.isWithin(meters: 100, of: center) }.fetchAll(db),
                try tracks.select { $1.geometry.isNearest(1, to: center, within: 100) }.fetchAll(db)
            )
        }

        #expect(within == [true, false])
        #expect(nearest == [true, false])
    }

    @Test func thereIsADistanceIfNoGeometryIsMissing() throws {
        let spot = Geometry<Point>(Coordinate(latitude: 41.387, longitude: 2.17))
        let srid = SRID.utm(around: spot.coordinates)
        let distances: [SQLQueryExpression<Double>] = [
            spot.distance(to: gracia.geometry),
            spot.distance(to: Geometry<Point>(gracia.geometry.coordinates[0][0])),
            gracia.geometry.distance(to: spot),
            spot.transform(to: srid).distance(to: gracia.geometry.transform(to: srid)),
        ]

        let meters = try database.read { db in
            try distances.map { try Select($0).fetchOne(db) }
        }

        #expect(meters.map { rounded($0) } == [[418], [418], [418], [418]])
    }

    @Test func aBufferWithNothingInsideIsNil() throws {
        let spot = Geometry<Point>(Coordinate(latitude: 41.387, longitude: 2.17))
        let area = Self.box(south: 41.380, west: 2.160, north: 41.387, east: 2.170)
        let srid = SRID.utm(around: spot.coordinates)

        let buffers = [
            spot.transform(to: srid).buffer(meters: 0).transformToWGS84(),
            area.transform(to: srid).buffer(meters: -2_000).transformToWGS84(),
            spot.buffer(degrees: 0),
            area.buffer(degrees: -0.02),
        ]

        let geometries = try database.read { db in
            try buffers.map { try Select<Geometry<Surface>?, _, _>($0.asGeometry()).fetchOne(db) }
        }

        #expect(geometries == Array(repeating: .some(nil), count: buffers.count))
    }

    @Test func whatCannotBeProjectedHasNoLengthOrArea() throws {
        try database.write { db in
            try Track.insert {
                gracia
                Track(
                    id: 2,
                    name: "Quito",
                    geometry: Geometry([[
                        Coordinate(latitude: -0.18, longitude: -78.47),
                        Coordinate(latitude: -0.18, longitude: -78.48),
                    ]])
                )
            }
            .execute(db)
        }
        let srid = SRID.utm(around: Coordinate(latitude: 41.387, longitude: 2.165))
        let areas = [
            Self.box(south: 41.386, west: 2.164, north: 41.394, east: 2.166),
            Self.box(south: -0.19, west: -78.48, north: -0.18, east: -78.47),
        ]

        let lengths = try database.read { db in
            try Track.order(by: \.id).select { $0.geometry.transform(to: srid).length() }.fetchAll(db)
        }
        let squareMeters = try database.read { db in
            try areas.map { try Select<Double?, _, _>($0.transform(to: srid).area()).fetchOne(db) ?? nil }
        }

        #expect(lengths.map { $0?.rounded() } == [666, nil])
        #expect(squareMeters.map { $0?.rounded() } == [148_521, nil])
    }

    @Test func areasThatOnlyTouchHaveNoAreaInCommon() throws {
        let area = Self.box(south: 41.380, west: 2.160, north: 41.390, east: 2.170)
        let withTheSameEdge = Self.box(south: 41.380, west: 2.170, north: 41.390, east: 2.180)
        let withTheSameCorner = Self.box(south: 41.390, west: 2.170, north: 41.400, east: 2.180)

        let (edge, corner) = try database.read { db in
            (
                try Select<Geometry<Surface>?, _, _>(area.intersection(withTheSameEdge).asGeometry()).fetchOne(db),
                try Select<Geometry<Surface>?, _, _>(area.intersection(withTheSameCorner).asGeometry()).fetchOne(db)
            )
        }

        #expect(edge == .some(nil))
        #expect(corner == .some(nil))
    }

    @Test func leavesOutWhereAnAreaOnlyTouchesAnother() throws {
        let area = Self.box(south: 41.390, west: 2.160, north: 41.400, east: 2.190)
        let overlapsAndTouches = Geometry<Polygon>([[
            Coordinate(latitude: 41.380, longitude: 2.160),
            Coordinate(latitude: 41.380, longitude: 2.190),
            Coordinate(latitude: 41.390, longitude: 2.190),
            Coordinate(latitude: 41.390, longitude: 2.180),
            Coordinate(latitude: 41.385, longitude: 2.180),
            Coordinate(latitude: 41.385, longitude: 2.170),
            Coordinate(latitude: 41.395, longitude: 2.170),
            Coordinate(latitude: 41.395, longitude: 2.160),
            Coordinate(latitude: 41.380, longitude: 2.160),
        ]])

        let common = try database.read { db in
            try Select<Geometry<Surface>?, _, _>(area.intersection(overlapsAndTouches).asGeometry()).fetchOne(db) ?? nil
        }

        let polygons = try #require(common?.coordinates)
        #expect(polygons.count == 1)
        #expect(polygons[0][0].allSatisfy { $0.latitude >= 41.390 - 1e-9 && $0.longitude <= 2.170 + 1e-9 })
    }

    @Test func leavesOutWhereALineOnlyTouchesAnArea() throws {
        let area = Self.box(south: 41.380, west: 2.160, north: 41.390, east: 2.170)
        let touches = Geometry<LineString>([
            Coordinate(latitude: 41.400, longitude: 2.160),
            Coordinate(latitude: 41.380, longitude: 2.180),
        ])
        let crossesAndTouches = Geometry<LineString>([
            Coordinate(latitude: 41.385, longitude: 2.150),
            Coordinate(latitude: 41.385, longitude: 2.180),
            Coordinate(latitude: 41.390, longitude: 2.170),
            Coordinate(latitude: 41.400, longitude: 2.170),
        ])

        let (touching, crossing) = try database.read { db in
            (
                try Select<Geometry<Curves>?, _, _>(touches.intersection(area).asGeometry()).fetchOne(db),
                try Select<Geometry<Curves>?, _, _>(crossesAndTouches.intersection(area).asGeometry()).fetchOne(db) ?? nil
            )
        }

        #expect(touching == .some(nil))
        let line = try #require(crossing?.coordinates.first)
        #expect(crossing?.coordinates.count == 1)
        #expect(isClose(line, [
            Coordinate(latitude: 41.385, longitude: 2.160),
            Coordinate(latitude: 41.385, longitude: 2.170),
        ]))
    }

    @Test func collectsOnlyOneSavedSpot() throws {
        let spot = Coordinate(latitude: 41.387, longitude: 2.17)
        try database.write { db in
            try SavedSpot.insert { SavedSpot(id: 1, geometry: Geometry(spot)) }.execute(db)
        }

        let spots = try database.read { db in
            try SavedSpot.select { $0.geometry.collect().asGeometry() }.fetchOne(db) ?? nil
        }

        #expect(spots?.coordinates == [spot])
    }

    @Test func findsTheNearestSavedSpotsInMetres() throws {
        let center = Coordinate(latitude: 41.39, longitude: 2.17)
        try database.write { db in
            try SavedSpot.insert {
                for index in 0..<10 {
                    SavedSpot(
                        id: index,
                        name: "Punt \(index)",
                        geometry: Geometry(Coordinate(latitude: 41.39, longitude: 2.17 + Double(index) * 0.0002))
                    )
                }
            }
            .execute(db)
        }

        let indexed = try database.read { db in
            try SavedSpot.where { $0.geometry.isInSpatialIndex() }.fetchCount(db)
        }
        #expect(indexed == 10)

        let within = try database.read { db in
            try SavedSpot
                .where { $0.geometry.isWithin(meters: 40, of: center) }
                .order(by: \.id)
                .select(\.id)
                .fetchAll(db)
        }
        #expect(within == [0, 1, 2])

        let nearest = try database.read { db in
            try SavedSpot
                .nearest(2, to: Coordinate(latitude: 41.39, longitude: 2.1711), within: 100, by: \.geometry)
                .select(\.id)
                .fetchAll(db)
        }
        #expect(Set(nearest) == [5, 6])

        let nothingClose = try database.read { db in
            try SavedSpot
                .nearest(2, to: Coordinate(latitude: 41.40, longitude: 2.17), within: 50, by: \.geometry)
                .fetchCount(db)
        }
        #expect(nothingClose == 0)
    }

    @Test(arguments: [0, 41.387, 78.22, 89])
    func leavesOutTheNearestSavedSpotsBeyondTheRadius(latitude: Double) throws {
        let center = Coordinate(latitude: latitude, longitude: 2.17)
        try database.write { db in
            try SavedSpot.insert {
                for (id, degreesNorth) in [0.0136, 0.0134, 0.02, 0.004].enumerated() {
                    SavedSpot(
                        id: id,
                        name: "\(degreesNorth)° north",
                        geometry: Geometry(Coordinate(latitude: latitude + degreesNorth, longitude: 2.17))
                    )
                }
            }
            .execute(db)
        }

        let nearest = try database.read { db in
            try SavedSpot.nearest(4, to: center, within: 1500, by: \.geometry).select(\.id).fetchAll(db)
        }

        #expect(nearest == [3, 1])
    }

    @Test(arguments: [
        (1500, Coordinate(latitude: 0, longitude: 2.17), Coordinate(latitude: 0.01355, longitude: 2.17)),
        (1500, Coordinate(latitude: 85, longitude: 2.17), Coordinate(latitude: 85, longitude: 2.32)),
        (1500, Coordinate(latitude: 89, longitude: 2.17), Coordinate(latitude: 89, longitude: 2.9)),
        (1500, Coordinate(latitude: 89.99, longitude: 170), Coordinate(latitude: 89.995, longitude: -100)),
        (500_000, Coordinate(latitude: 75, longitude: 2.17), Coordinate(latitude: 75.67, longitude: 19.62)),
    ])
    func findsTheSavedSpotsJustInsideTheRadius(meters: Double, center: Coordinate, spot: Coordinate) throws {
        try database.write { db in
            try SavedSpot.insert { SavedSpot(id: 1, geometry: Geometry(spot)) }.execute(db)
        }

        let (within, nearest) = try database.read { db in
            try (
                SavedSpot.where { $0.geometry.isWithin(meters: meters, of: center) }.fetchCount(db),
                SavedSpot.nearest(1, to: center, within: meters, by: \.geometry).fetchCount(db)
            )
        }

        #expect(within == 1)
        #expect(nearest == 1)
    }

    @Test func theClosestPointAndTheBufferHaveNoElevation() throws {
        let a = ElevatedCoordinate(Coordinate(latitude: 41.38, longitude: 2.16), elevation: 100)
        let b = ElevatedCoordinate(Coordinate(latitude: 41.39, longitude: 2.17), elevation: 200)
        let c = ElevatedCoordinate(Coordinate(latitude: 41.38, longitude: 2.17), elevation: 50)

        try expectNoElevation(Geometry<PointZ>(a), "POINTZ(2.16 41.38 100)")
        try expectNoElevation(Geometry<LineStringZ>([a, b]), "LINESTRINGZ(2.16 41.38 100, 2.17 41.39 200)")
        try expectNoElevation(
            Geometry<MultiLineStringZ>([[a, c], [c, b]]),
            "MULTILINESTRINGZ((2.16 41.38 100, 2.17 41.38 50), (2.17 41.38 50, 2.17 41.39 200))"
        )
        try expectNoElevation(
            Geometry<PolygonZ>([[a, c, b, a]]),
            "POLYGONZ((2.16 41.38 100, 2.17 41.38 50, 2.17 41.39 200, 2.16 41.38 100))"
        )
        try expectNoElevation(
            Geometry<GeometryCollection>([.pointZ(c), .lineStringZ([a, b])]),
            "GEOMETRYCOLLECTIONZ(POINTZ(2.17 41.38 50), LINESTRINGZ(2.16 41.38 100, 2.17 41.39 200))"
        )
    }

    private func expectNoElevation<Shape>(
        _ geometry: Geometry<Shape>,
        _ wkt: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let position = Coordinate(latitude: 41.384, longitude: 2.172)
        let spot = Geometry<Point>(position)
        let utm = SRID.utm(around: position)
        let projected = geometry.transform(to: utm)
        let flat = "CastToXY(GeomFromText('\(wkt)', 4326))"
        let plainPoint = """
            SELECT ST_Transform(ST_ClosestPoint(\
            ST_Transform(\(flat), 32631), ST_Transform(MakePoint(2.172, 41.384, 4326), 32631)), 4326)
            """
        let plainDegrees = "SELECT ST_Buffer(\(flat), 0.001)"
        let plainMeters = "SELECT ST_Transform(ST_Buffer(ST_Transform(\(flat), 32631), 100), 4326)"

        let (closest, closestInMeters, expected) = try database.read { db in
            try (
                #sql("SELECT \(geometry.closestPoint(to: spot))", as: Geometry<Point>.self).fetchOne(db),
                #sql(
                    "SELECT \(projected.closestPoint(to: spot.transform(to: utm)).transformToWGS84())",
                    as: Geometry<Point>.self
                )
                .fetchOne(db),
                #sql("\(raw: plainPoint)", as: Geometry<Point>.self).fetchOne(db)
            )
        }
        #expect(closestInMeters == expected, sourceLocation: sourceLocation)
        let points = [closest, expected].compactMap { $0?.coordinates }
        try #require(points.count == 2, sourceLocation: sourceLocation)
        #expect(isClose([points[0]], [points[1]], within: 1e-6), sourceLocation: sourceLocation)

        let areas = try database.read { db in
            try [
                #sql("SELECT \(geometry.buffer(degrees: 0.001))", as: Geometry<Surface>.self).fetchOne(db),
                #sql("\(raw: plainDegrees)", as: Geometry<Surface>.self).fetchOne(db),
                #sql("SELECT \(projected.buffer(meters: 100).transformToWGS84())", as: Geometry<Surface>.self)
                    .fetchOne(db),
                #sql("\(raw: plainMeters)", as: Geometry<Surface>.self).fetchOne(db),
            ]
        }
        #expect(!areas.contains(nil), sourceLocation: sourceLocation)
        #expect(areas[0] == areas[1], sourceLocation: sourceLocation)
        #expect(areas[2] == areas[3], sourceLocation: sourceLocation)
    }

    @Test func collectsTheLinesOfManyTracks() throws {
        try database.write { db in
            try Track.insert {
                gracia
                seafront
            }
            .execute(db)
        }

        let lines = try database.read { db in
            try Track.select { $0.geometry.collect().asGeometry() }.fetchOne(db) ?? nil
        }

        #expect(lines?.coordinates.count == 2)
    }
}

private func rounded(_ meters: Double?...) -> [Double?] {
    meters.map { $0?.rounded() }
}

private func isClose(_ lhs: [Coordinate], _ rhs: [Coordinate], within degrees: Double = 1e-7) -> Bool {
    lhs.count == rhs.count && zip(lhs, rhs).allSatisfy {
        abs($0.latitude - $1.latitude) < degrees && abs($0.longitude - $1.longitude) < degrees
    }
}

private func spatialDatabase() throws -> any DatabaseWriter {
    var configuration = Configuration()
    configuration.installSpatiaLite()
    let database = try DatabaseQueue(configuration: configuration)
    try database.writeWithoutTransaction { db in
        try db.execute(sql: "SELECT InitSpatialMetaData(1)")
    }
    try database.write { db in
        try #sql(
            """
            CREATE TABLE "tracks" (
                "id" INTEGER PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL DEFAULT ''
            )
            """
        )
        .execute(db)
        try #require(try Track.addGeometryColumn(\.geometry).fetchOne(db) == true)
        try #require(try Track.createSpatialIndex(\.geometry).fetchOne(db) == true)
        try #sql(
            """
            CREATE TABLE "savedSpots" (
                "id" INTEGER PRIMARY KEY NOT NULL,
                "name" TEXT NOT NULL DEFAULT ''
            )
            """
        )
        .execute(db)
        try #require(try SavedSpot.addGeometryColumn(\.geometry).fetchOne(db) == true)
        try #require(try SavedSpot.createSpatialIndex(\.geometry).fetchOne(db) == true)
    }
    return database
}
