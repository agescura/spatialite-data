import SpatiaLiteQueries
import StructuredQueriesCore
import Testing

@Suite struct GeometryEncodingTests {
    static let point = Coordinate(latitude: 41.387, longitude: 2.17)
    static let other = Coordinate(latitude: 41.388, longitude: 2.17)
    static let corner = Coordinate(latitude: 41.388, longitude: 2.18)
    static let high = ElevatedCoordinate(point, elevation: 12)

    @Test func emptyGeometriesAreInvalid() {
        let bindings = [
            Geometry<LineString>([]).queryBinding,
            Geometry<LineStringZ>([]).queryBinding,
            Geometry<MultiPoint>([]).queryBinding,
            Geometry<MultiLineString>([]).queryBinding,
            Geometry<MultiLineString>([[Self.point, Self.other], []]).queryBinding,
            Geometry<MultiLineStringZ>([]).queryBinding,
            Geometry<Polygon>([]).queryBinding,
            Geometry<Polygon>([[]]).queryBinding,
            Geometry<PolygonZ>([]).queryBinding,
            Geometry<MultiPointZ>([]).queryBinding,
            Geometry<MultiPolygonZ>([]).queryBinding,
            Geometry<MultiPolygon>([]).queryBinding,
            Geometry<MultiPolygon>([[]]).queryBinding,
            Geometry<Curves>([]).queryBinding,
            Geometry<Surface>([]).queryBinding,
            Geometry<GeometryCollection>([]).queryBinding,
            Geometry<GeometryCollection>([.polygon([])]).queryBinding,
        ]

        #expect(bindings.map(error) == Array(repeating: .empty, count: bindings.count))
    }

    @Test func linesWithOnePointAreInvalid() {
        let bindings = [
            Geometry<LineString>([Self.point]).queryBinding,
            Geometry<LineStringZ>([Self.high]).queryBinding,
            Geometry<MultiLineString>([[Self.point, Self.other], [Self.point]]).queryBinding,
            Geometry<MultiLineStringZ>([[Self.high]]).queryBinding,
            Geometry<Curves>([[Self.point]]).queryBinding,
            Geometry<GeometryCollection>([.point(Self.point), .lineString([Self.point])]).queryBinding,
        ]

        #expect(bindings.map(error) == Array(repeating: .lineWithOnePoint, count: bindings.count))
    }

    @Test func ringsWithTooFewPointsAreInvalid() {
        let square = [Self.point, Self.other, Self.corner, Self.point]
        let rings = [
            [Self.point],
            [Self.point, Self.point],
            [Self.point, Self.other],
            [Self.point, Self.other, Self.point],
        ]

        for ring in rings {
            let highRing = ring.map { ElevatedCoordinate($0, elevation: 12) }
            let bindings = [
                Geometry<Polygon>([ring]).queryBinding,
                Geometry<Polygon>([square, ring]).queryBinding,
                Geometry<PolygonZ>([highRing]).queryBinding,
                Geometry<MultiPolygon>([[square], [ring]]).queryBinding,
                Geometry<Surface>([[ring]]).queryBinding,
                Geometry<GeometryCollection>([.point(Self.point), .polygon([ring])]).queryBinding,
                Geometry<GeometryCollection>([.polygonZ([highRing])]).queryBinding,
            ]
            #expect(bindings.map(error) == Array(repeating: .ringWithTooFewPoints, count: bindings.count))
        }
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity])
    func coordinatesThatAreNotFiniteAreInvalid(value: Double) {
        let points = [
            Coordinate(latitude: value, longitude: 2.17),
            Coordinate(latitude: 41.387, longitude: value),
        ]
        let highPoints = points.map { ElevatedCoordinate($0, elevation: 12) }
            + [ElevatedCoordinate(Self.point, elevation: value)]

        for point in points {
            let line = [Self.point, point]
            let ring = [point, Self.point, Self.other, point]
            expectNotFinite(Geometry<Point>(point))
            expectNotFinite(Geometry<LineString>(line))
            expectNotFinite(Geometry<Polygon>([ring]))
            expectNotFinite(Geometry<Polygon>([[Self.point, Self.other, Self.point], ring]))
            expectNotFinite(Geometry<MultiPoint>(line))
            expectNotFinite(Geometry<MultiLineString>([line]))
            expectNotFinite(Geometry<MultiPolygon>([[ring]]))
            expectNotFinite(Geometry<Curves>([line]))
            expectNotFinite(Geometry<Surface>([[ring]]))
            expectNotFinite(Geometry<GeometryCollection>([.point(point)]))
            expectNotFinite(Geometry<GeometryCollection>([.lineString(line)]))
            expectNotFinite(Geometry<GeometryCollection>([.polygon([ring])]))
        }
        for point in highPoints {
            let line = [Self.high, point]
            let ring = [point, Self.high, Self.high, point]
            expectNotFinite(Geometry<PointZ>(point))
            expectNotFinite(Geometry<LineStringZ>(line))
            expectNotFinite(Geometry<MultiLineStringZ>([line]))
            expectNotFinite(Geometry<PolygonZ>([ring]))
            expectNotFinite(Geometry<GeometryCollection>([.pointZ(point)]))
            expectNotFinite(Geometry<GeometryCollection>([.lineStringZ(line)]))
            expectNotFinite(Geometry<GeometryCollection>([.polygonZ([ring])]))
        }
    }

    @Test(arguments: [90.000_001, -91, 4_581_900])
    func latitudesBeyondThePolesAreInvalid(latitude: Double) {
        let beyond = Coordinate(latitude: latitude, longitude: 2.17)
        let high = ElevatedCoordinate(beyond, elevation: 12)
        let line = [Self.point, beyond]
        let highLine = [Self.high, high]
        let ring = [Self.point, Self.other, beyond]
        let highRing = ring.map { ElevatedCoordinate($0, elevation: 12) }
        let bindings = [
            Geometry<Point>(beyond).queryBinding,
            Geometry<PointZ>(high).queryBinding,
            Geometry<LineString>(line).queryBinding,
            Geometry<LineStringZ>(highLine).queryBinding,
            Geometry<Polygon>([ring]).queryBinding,
            Geometry<PolygonZ>([highRing]).queryBinding,
            Geometry<MultiPoint>(line).queryBinding,
            Geometry<MultiLineString>([line]).queryBinding,
            Geometry<MultiLineStringZ>([highLine]).queryBinding,
            Geometry<MultiPolygon>([[ring]]).queryBinding,
            Geometry<Curves>([line]).queryBinding,
            Geometry<Surface>([[ring]]).queryBinding,
            Geometry<GeometryCollection>([.point(beyond)]).queryBinding,
            Geometry<GeometryCollection>([.pointZ(high)]).queryBinding,
            Geometry<GeometryCollection>([.lineString(line)]).queryBinding,
            Geometry<GeometryCollection>([.lineStringZ(highLine)]).queryBinding,
            Geometry<GeometryCollection>([.polygon([ring])]).queryBinding,
            Geometry<GeometryCollection>([.polygonZ([highRing])]).queryBinding,
        ]

        #expect(bindings.map(error) == Array(repeating: .latitudeOutOfRange, count: bindings.count))
    }

    // Beyond 180 degrees there is the other side of the meridian, and in a projection the numbers are meters.
    @Test func theOtherCoordinatesHaveNoLimits() {
        let bindings = [
            Geometry<Point>(Coordinate(latitude: 90, longitude: 180)).queryBinding,
            Geometry<Point>(Coordinate(latitude: -90, longitude: 181)).queryBinding,
            SpatialGeometry<Point, ETRS89UTM31N>(Coordinate(latitude: 4_581_900, longitude: 430_600)).queryBinding,
        ]

        #expect(bindings.map(error) == [nil, nil, nil])
    }

    @Test func geometriesWithEnoughPointsAreValid() {
        let bindings = [
            Geometry<Point>(Self.point).queryBinding,
            Geometry<MultiPoint>([Self.point]).queryBinding,
            Geometry<LineString>([Self.point, Self.other]).queryBinding,
            Geometry<MultiLineString>([[Self.point, Self.other]]).queryBinding,
            Geometry<Polygon>([[Self.point, Self.other, Self.corner, Self.point]]).queryBinding,
            Geometry<GeometryCollection>([.point(Self.point)]).queryBinding,
        ]

        #expect(bindings.map(error) == Array(repeating: nil, count: bindings.count))
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity])
    func aCenterThatIsNotFiniteIsInvalid(value: Double) {
        for center in [Coordinate(latitude: value, longitude: 2.17), Coordinate(latitude: 41.387, longitude: value)] {
            let fragments = [
                Zone.columns.geometry.isWithin(meters: 100, of: center).queryFragment,
                SavedSpot.columns.geometry.isWithin(meters: 100, of: center).queryFragment,
                SavedSpot.nearest(1, to: center, within: 100, by: \.geometry).query,
            ]
            for fragment in fragments {
                #expect(fragment.segments.contains(.binding(Geometry<Point>(center).queryBinding)))
            }
        }
    }

    private func expectNotFinite<Shape>(
        _ geometry: Geometry<Shape>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(error(geometry.queryBinding) == .notFinite, sourceLocation: sourceLocation)
        #expect(geometry.queryFragment.segments == [.binding(geometry.queryBinding)], sourceLocation: sourceLocation)
    }

    private func error(_ binding: QueryBinding) -> GeometryEncodingError? {
        guard case .invalid(let error) = binding else { return nil }
        return error.underlyingError as? GeometryEncodingError
    }
}
