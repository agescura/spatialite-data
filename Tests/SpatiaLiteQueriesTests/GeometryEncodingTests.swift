import SpatiaLiteQueries
import StructuredQueriesCore
import Testing

@Suite struct GeometryEncodingTests {
    static let point = Coordinate(latitude: 41.387, longitude: 2.17)
    static let other = Coordinate(latitude: 41.388, longitude: 2.17)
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

    @Test func geometriesWithEnoughPointsAreValid() {
        let bindings = [
            Geometry<Point>(Self.point).queryBinding,
            Geometry<MultiPoint>([Self.point]).queryBinding,
            Geometry<LineString>([Self.point, Self.other]).queryBinding,
            Geometry<MultiLineString>([[Self.point, Self.other]]).queryBinding,
            Geometry<GeometryCollection>([.point(Self.point)]).queryBinding,
        ]

        #expect(bindings.map(error) == Array(repeating: nil, count: bindings.count))
    }

    private func error(_ binding: QueryBinding) -> GeometryEncodingError? {
        guard case .invalid(let error) = binding else { return nil }
        return error.underlyingError as? GeometryEncodingError
    }
}
