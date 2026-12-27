import StructuredQueriesCore

public protocol _GeometryCoding {
    associatedtype Coordinates: Hashable & Sendable
    static var _wkbType: UInt32 { get }
    static var _geoJSONType: String { get }
    static func _accepts(_ type: UInt32) -> Bool
    static func _write(_ coordinates: Coordinates, into writer: inout _WKBWriter)
    static func _read(from reader: inout _WKBReader) throws -> Coordinates
    static func _geoJSONCoordinates(_ coordinates: Coordinates, precision: Int) -> String
    static func _geoJSON(_ coordinates: Coordinates, precision: Int) -> String
    static func _wkbType(of coordinates: Coordinates) -> UInt32
    static func _queryFragment(for coordinates: Coordinates, srid: SRID) -> QueryFragment
    static func _validate(_ coordinates: Coordinates, srid: SRID) throws
    static func _positions(_ coordinates: Coordinates) -> [Coordinate]
}

/// What a geometry is: a point, a line, an area, or several of them.
public protocol GeometryShape: _GeometryCoding, Sendable {}

/// Only one place, with elevation or a measure, or without them.
public protocol SinglePoint: GeometryShape {}

/// One line or more, with elevation or without it.
public protocol Lineal: GeometryShape {
    /// The shape of its points: `PointZ` if the line has elevation.
    associatedtype PointShape: GeometryShape = Point
    /// The shape of what comes out of it, as a cut: one line or more, with elevation if the line has it.
    associatedtype PartsShape: Lineal = Curves
    static func _lines(_ coordinates: Coordinates) -> [[Coordinate]]
}

/// A shape whose positions have an elevation in meters.
public protocol Elevated: GeometryShape {}

/// Only one line, so it has one start and one end.
public protocol SingleLine: Lineal {}

/// One area or more. If it has elevation, what comes out of it does not.
public protocol Areal: GeometryShape {
    static func _areas(_ coordinates: Coordinates) -> [[[Coordinate]]]
}

/// Several points, lines or areas.
public protocol MultiPart: GeometryShape where Coordinates == [Part.Coordinates] {
    /// The shape of each one.
    associatedtype Part: GeometryShape
}

extension MultiPoint: MultiPart { public typealias Part = Point }
extension MultiLineString: MultiPart { public typealias Part = LineString }
extension MultiLineStringZ: MultiPart { public typealias Part = LineStringZ }
extension Curves: MultiPart { public typealias Part = LineString }
extension CurvesZ: MultiPart { public typealias Part = LineStringZ }
extension MultiPolygon: MultiPart { public typealias Part = Polygon }
extension MultiPointZ: MultiPart { public typealias Part = PointZ }
extension MultiPolygonZ: MultiPart { public typealias Part = PolygonZ }
extension Surface: MultiPart { public typealias Part = Polygon }

// Every coordinate of a geometry, without its elevation.
extension _GeometryCoding where Coordinates == Coordinate {
    public static func _positions(_ coordinate: Coordinate) -> [Coordinate] { [coordinate] }
}

extension _GeometryCoding where Coordinates == [Coordinate] {
    public static func _positions(_ line: [Coordinate]) -> [Coordinate] { line }
}

extension _GeometryCoding where Coordinates == [[Coordinate]] {
    public static func _positions(_ lines: [[Coordinate]]) -> [Coordinate] { Array(lines.joined()) }
}

extension _GeometryCoding where Coordinates == [[[Coordinate]]] {
    public static func _positions(_ areas: [[[Coordinate]]]) -> [Coordinate] { Array(areas.joined().joined()) }
}

extension _GeometryCoding where Coordinates == ElevatedCoordinate {
    public static func _positions(_ position: ElevatedCoordinate) -> [Coordinate] { [position.coordinate] }
}

extension _GeometryCoding where Coordinates == [ElevatedCoordinate] {
    public static func _positions(_ line: [ElevatedCoordinate]) -> [Coordinate] { line.map(\.coordinate) }
}

extension _GeometryCoding where Coordinates == [[ElevatedCoordinate]] {
    public static func _positions(_ lines: [[ElevatedCoordinate]]) -> [Coordinate] { lines.joined().map(\.coordinate) }
}

extension _GeometryCoding where Coordinates == [[[ElevatedCoordinate]]] {
    public static func _positions(_ areas: [[[ElevatedCoordinate]]]) -> [Coordinate] { areas.joined().joined().map(\.coordinate) }
}

// Each line or area, without its elevation.
extension SingleLine {
    public static func _lines(_ line: Coordinates) -> [[Coordinate]] { [_positions(line)] }
}

extension Lineal where Self: MultiPart {
    public static func _lines(_ lines: Coordinates) -> [[Coordinate]] { lines.map { Part._positions($0) } }
}

extension Areal where Coordinates == [[Coordinate]] {
    public static func _areas(_ rings: [[Coordinate]]) -> [[[Coordinate]]] { [rings] }
}

extension Areal where Coordinates == [[ElevatedCoordinate]] {
    public static func _areas(_ rings: [[ElevatedCoordinate]]) -> [[[Coordinate]]] { [rings.map { $0.map(\.coordinate) }] }
}

extension Areal where Self: MultiPart, Part: Areal {
    public static func _areas(_ areas: Coordinates) -> [[[Coordinate]]] { areas.flatMap { Part._areas($0) } }
}

extension _GeometryCoding {
    public static func _accepts(_ type: UInt32) -> Bool {
        type == _wkbType
    }

    public static func _geoJSON(_ coordinates: Coordinates, precision: Int) -> String {
        #"{"type":"\#(_geoJSONType)","coordinates":\#(_geoJSONCoordinates(coordinates, precision: precision))}"#
    }

    public static func _wkbType(of coordinates: Coordinates) -> UInt32 {
        _wkbType
    }

    public static func _queryFragment(for coordinates: Coordinates, srid: SRID) -> QueryFragment {
        "GeomFromWKB(\(QueryBinding.blob(_wkb(coordinates))), \(raw: srid.rawValue))"
    }

    public static func _validate(_ coordinates: Coordinates, srid: SRID) throws {}

    static var isPoint: Bool {
        _wkbType % 1_000 == Point._wkbType
    }

    static var canHaveLines: Bool {
        [LineString._wkbType, MultiLineString._wkbType, GeometryCollection._wkbType].contains(_wkbType % 1_000)
    }

    // Or a measure, which CastToXY also takes out.
    static var canHaveElevation: Bool {
        _wkbType > 1_000 || _wkbType == GeometryCollection._wkbType
    }

    // Without elevation, which the ones of 3,000 also have.
    static var isMeasured: Bool {
        _wkbType / 1_000 == 2
    }

    static var isElevatedAndMeasured: Bool {
        _wkbType / 1_000 == 3
    }

    static func _withoutMeasures(_ geometry: QueryFragment) -> QueryFragment {
        if isElevatedAndMeasured { return "CastToXYZ(\(geometry))" }
        return isMeasured ? "CastToXY(\(geometry))" : geometry
    }

    static func _wkb(_ coordinates: Coordinates) -> [UInt8] {
        var writer = _WKBWriter()
        writer.writeHeader(type: _wkbType(of: coordinates))
        _write(coordinates, into: &writer)
        return writer.bytes
    }

    static func _spatiaLiteBlob(_ coordinates: Coordinates, srid: SRID) -> [UInt8] {
        var writer = _WKBWriter(format: .spatiaLite)
        _write(coordinates, into: &writer)
        return writer.spatiaLiteBlob(type: _wkbType(of: coordinates), srid: srid)
    }
}

/// One place.
public enum Point: SinglePoint {
    public static let _wkbType: UInt32 = 1
    public static let _geoJSONType = "Point"

    public static func _write(_ coordinates: Coordinate, into writer: inout _WKBWriter) {
        writer.write(coordinates)
    }

    public static func _read(from reader: inout _WKBReader) throws -> Coordinate {
        try reader.readCoordinate()
    }

    public static func _geoJSONCoordinates(_ coordinates: Coordinate, precision: Int) -> String {
        GeoJSONText.position(coordinates, precision: precision)
    }

    public static func _queryFragment(for coordinates: Coordinate, srid: SRID) -> QueryFragment {
        "MakePoint(\(coordinates.longitude), \(coordinates.latitude), \(raw: srid.rawValue))"
    }

    public static func _validate(_ coordinates: Coordinate, srid: SRID) throws {
        try GeometryEncodingError.checkPoint(coordinates, srid: srid)
    }
}

/// One line, for example a route. Its coordinates are two or more, in order.
public enum LineString: SingleLine {
    public static let _wkbType: UInt32 = 2
    public static let _geoJSONType = "LineString"

    public static func _write(_ coordinates: [Coordinate], into writer: inout _WKBWriter) {
        writer.write(coordinates)
    }

    public static func _read(from reader: inout _WKBReader) throws -> [Coordinate] {
        try reader.readCoordinates()
    }

    public static func _geoJSONCoordinates(_ coordinates: [Coordinate], precision: Int) -> String {
        GeoJSONText.positions(coordinates, precision: precision)
    }

    public static func _validate(_ coordinates: [Coordinate], srid: SRID) throws {
        try GeometryEncodingError.checkLine(coordinates, srid: srid)
    }
}

/// One area. The first of its rings is the edge, and the others are the holes. They do not have to repeat the first
/// point at the end.
public enum Polygon: Areal {
    public static let _wkbType: UInt32 = 3
    public static let _geoJSONType = "Polygon"

    public static func _write(_ rings: [[Coordinate]], into writer: inout _WKBWriter) {
        writer.write(UInt32(rings.count))
        for ring in rings {
            writer.write(ring.closed)
        }
    }

    public static func _read(from reader: inout _WKBReader) throws -> [[Coordinate]] {
        let count = try reader.readCount()
        return try (0..<count).map { _ in try reader.readCoordinates() }
    }

    public static func _geoJSONCoordinates(_ rings: [[Coordinate]], precision: Int) -> String {
        GeoJSONText.list(rings) { GeoJSONText.positions($0.closed, precision: precision) }
    }

    public static func _validate(_ rings: [[Coordinate]], srid: SRID) throws {
        try GeometryEncodingError.checkRings(rings, srid: srid)
    }
}

extension Array where Element: Position {
    // SpatiaLite needs the first point of a ring again at the end, and GeoJSON too.
    fileprivate var closed: Self {
        first == last ? self : self + prefix(1)
    }
}

/// Several points in one geometry.
public enum MultiPoint: GeometryShape {
    public static let _wkbType: UInt32 = 4
    public static let _geoJSONType = "MultiPoint"

    public static func _write(_ points: [Coordinate], into writer: inout _WKBWriter) {
        writer.write(UInt32(points.count))
        for point in points {
            writer.writeHeader(Point.self)
            Point._write(point, into: &writer)
        }
    }

    public static func _read(from reader: inout _WKBReader) throws -> [Coordinate] {
        let count = try reader.readCount()
        return try (0..<count).map { _ in try reader.readGeometry(Point.self) }
    }

    public static func _geoJSONCoordinates(_ points: [Coordinate], precision: Int) -> String {
        GeoJSONText.positions(points, precision: precision)
    }

    public static func _validate(_ points: [Coordinate], srid: SRID) throws {
        try GeometryEncodingError.checkParts(points) { try Point._validate($0, srid: srid) }
    }
}

/// Several lines in one geometry, for example a track with pauses.
public enum MultiLineString: Lineal {
    public static let _wkbType: UInt32 = 5
    public static let _geoJSONType = "MultiLineString"

    public static func _write(_ lines: [[Coordinate]], into writer: inout _WKBWriter) {
        writer.write(UInt32(lines.count))
        for line in lines {
            writer.writeHeader(LineString.self)
            LineString._write(line, into: &writer)
        }
    }

    public static func _read(from reader: inout _WKBReader) throws -> [[Coordinate]] {
        let count = try reader.readCount()
        return try (0..<count).map { _ in try reader.readGeometry(LineString.self) }
    }

    public static func _geoJSONCoordinates(_ lines: [[Coordinate]], precision: Int) -> String {
        GeoJSONText.list(lines) { GeoJSONText.positions($0, precision: precision) }
    }

    public static func _validate(_ lines: [[Coordinate]], srid: SRID) throws {
        try GeometryEncodingError.checkParts(lines) { try LineString._validate($0, srid: srid) }
    }
}

/// Several areas in one geometry, for example a country with islands.
public enum MultiPolygon: Areal {
    public static let _wkbType: UInt32 = 6
    public static let _geoJSONType = "MultiPolygon"

    public static func _write(_ polygons: [[[Coordinate]]], into writer: inout _WKBWriter) {
        writer.write(UInt32(polygons.count))
        for polygon in polygons {
            writer.writeHeader(Polygon.self)
            Polygon._write(polygon, into: &writer)
        }
    }

    public static func _read(from reader: inout _WKBReader) throws -> [[[Coordinate]]] {
        let count = try reader.readCount()
        return try (0..<count).map { _ in try reader.readGeometry(Polygon.self) }
    }

    public static func _geoJSONCoordinates(_ polygons: [[[Coordinate]]], precision: Int) -> String {
        GeoJSONText.list(polygons) { Polygon._geoJSONCoordinates($0, precision: precision) }
    }

    public static func _validate(_ polygons: [[[Coordinate]]], srid: SRID) throws {
        try GeometryEncodingError.checkParts(polygons) { try Polygon._validate($0, srid: srid) }
    }
}

/// One line or several: what a function gives, as an intersection. A column cannot have it.
public enum Curves: Lineal {
    public static let _wkbType = MultiLineString._wkbType
    public static let _geoJSONType = MultiLineString._geoJSONType

    public static func _accepts(_ type: UInt32) -> Bool {
        type == LineString._wkbType || type == MultiLineString._wkbType
    }

    public static func _write(_ lines: [[Coordinate]], into writer: inout _WKBWriter) {
        MultiLineString._write(lines, into: &writer)
    }

    public static func _read(from reader: inout _WKBReader) throws -> [[Coordinate]] {
        reader.geometryType == LineString._wkbType
            ? [try LineString._read(from: &reader)]
            : try MultiLineString._read(from: &reader)
    }

    public static func _geoJSONCoordinates(_ lines: [[Coordinate]], precision: Int) -> String {
        MultiLineString._geoJSONCoordinates(lines, precision: precision)
    }

    public static func _validate(_ lines: [[Coordinate]], srid: SRID) throws {
        try MultiLineString._validate(lines, srid: srid)
    }
}

/// One area or several: what a function gives, as a union. A column cannot have it.
public enum Surface: Areal {
    public static let _wkbType = MultiPolygon._wkbType
    public static let _geoJSONType = MultiPolygon._geoJSONType

    public static func _accepts(_ type: UInt32) -> Bool {
        type == Polygon._wkbType || type == MultiPolygon._wkbType
    }

    public static func _write(_ polygons: [[[Coordinate]]], into writer: inout _WKBWriter) {
        MultiPolygon._write(polygons, into: &writer)
    }

    public static func _read(from reader: inout _WKBReader) throws -> [[[Coordinate]]] {
        reader.geometryType == Polygon._wkbType
            ? [try Polygon._read(from: &reader)]
            : try MultiPolygon._read(from: &reader)
    }

    public static func _geoJSONCoordinates(_ polygons: [[[Coordinate]]], precision: Int) -> String {
        MultiPolygon._geoJSONCoordinates(polygons, precision: precision)
    }

    public static func _validate(_ polygons: [[[Coordinate]]], srid: SRID) throws {
        try MultiPolygon._validate(polygons, srid: srid)
    }
}

/// A position with its elevation.
public struct ElevatedCoordinate: Hashable, Sendable {
    /// The position on the map.
    public var coordinate: Coordinate
    /// The elevation in meters.
    public var elevation: Double

    public init(_ coordinate: Coordinate, elevation: Double) {
        self.coordinate = coordinate
        self.elevation = elevation
    }
}

/// One line with elevation, for example a hike.
public enum LineStringZ: SingleLine, Elevated {
    public typealias PointShape = PointZ
    public typealias PartsShape = CurvesZ

    public static let _wkbType: UInt32 = 1002
    public static let _geoJSONType = "LineString"

    public static func _write(_ positions: [ElevatedCoordinate], into writer: inout _WKBWriter) {
        writer.write(positions)
    }

    public static func _read(from reader: inout _WKBReader) throws -> [ElevatedCoordinate] {
        try reader.readElevatedCoordinates()
    }

    public static func _geoJSONCoordinates(_ positions: [ElevatedCoordinate], precision: Int) -> String {
        GeoJSONText.positions(positions, precision: precision)
    }

    public static func _validate(_ positions: [ElevatedCoordinate], srid: SRID) throws {
        try GeometryEncodingError.checkLine(positions, srid: srid)
    }
}

/// Several lines with elevation in one geometry.
public enum MultiLineStringZ: Lineal, Elevated {
    public typealias PointShape = PointZ
    public typealias PartsShape = CurvesZ

    public static let _wkbType: UInt32 = 1005
    public static let _geoJSONType = "MultiLineString"

    public static func _write(_ lines: [[ElevatedCoordinate]], into writer: inout _WKBWriter) {
        writer.write(UInt32(lines.count))
        for line in lines {
            writer.writeHeader(LineStringZ.self)
            LineStringZ._write(line, into: &writer)
        }
    }

    public static func _read(from reader: inout _WKBReader) throws -> [[ElevatedCoordinate]] {
        let count = try reader.readCount()
        return try (0..<count).map { _ in try reader.readGeometry(LineStringZ.self) }
    }

    public static func _geoJSONCoordinates(_ lines: [[ElevatedCoordinate]], precision: Int) -> String {
        GeoJSONText.list(lines) { GeoJSONText.positions($0, precision: precision) }
    }

    public static func _validate(_ lines: [[ElevatedCoordinate]], srid: SRID) throws {
        try GeometryEncodingError.checkParts(lines) { try LineStringZ._validate($0, srid: srid) }
    }
}

/// One line with elevation or several: what a function gives, as an intersection. A column cannot have it.
public enum CurvesZ: Lineal, Elevated {
    public typealias PointShape = PointZ
    public typealias PartsShape = CurvesZ

    public static let _wkbType = MultiLineStringZ._wkbType
    public static let _geoJSONType = MultiLineStringZ._geoJSONType

    public static func _accepts(_ type: UInt32) -> Bool {
        type == LineStringZ._wkbType || type == MultiLineStringZ._wkbType
    }

    public static func _write(_ lines: [[ElevatedCoordinate]], into writer: inout _WKBWriter) {
        MultiLineStringZ._write(lines, into: &writer)
    }

    public static func _read(from reader: inout _WKBReader) throws -> [[ElevatedCoordinate]] {
        reader.geometryType == LineStringZ._wkbType
            ? [try LineStringZ._read(from: &reader)]
            : try MultiLineStringZ._read(from: &reader)
    }

    public static func _geoJSONCoordinates(_ lines: [[ElevatedCoordinate]], precision: Int) -> String {
        MultiLineStringZ._geoJSONCoordinates(lines, precision: precision)
    }

    public static func _validate(_ lines: [[ElevatedCoordinate]], srid: SRID) throws {
        try MultiLineStringZ._validate(lines, srid: srid)
    }
}

/// One place with its elevation.
public enum PointZ: SinglePoint, Elevated {
    public static let _wkbType: UInt32 = 1001
    public static let _geoJSONType = "Point"

    public static func _write(_ position: ElevatedCoordinate, into writer: inout _WKBWriter) {
        writer.write(position.coordinate)
        writer.write(position.elevation)
    }

    public static func _read(from reader: inout _WKBReader) throws -> ElevatedCoordinate {
        ElevatedCoordinate(try reader.readCoordinate(), elevation: try reader.readElevation())
    }

    public static func _geoJSONCoordinates(_ position: ElevatedCoordinate, precision: Int) -> String {
        GeoJSONText.position(position, precision: precision)
    }

    public static func _queryFragment(for position: ElevatedCoordinate, srid: SRID) -> QueryFragment {
        """
        MakePointZ(\(position.coordinate.longitude), \(position.coordinate.latitude), \(position.elevation), \(raw: srid.rawValue))
        """
    }

    public static func _validate(_ position: ElevatedCoordinate, srid: SRID) throws {
        try GeometryEncodingError.checkPoint(position, srid: srid)
    }
}

/// One area with the elevation of its edge.
public enum PolygonZ: Areal, Elevated {
    public static let _wkbType: UInt32 = 1003
    public static let _geoJSONType = "Polygon"

    public static func _write(_ rings: [[ElevatedCoordinate]], into writer: inout _WKBWriter) {
        writer.write(UInt32(rings.count))
        for ring in rings {
            writer.write(ring.closed)
        }
    }

    public static func _read(from reader: inout _WKBReader) throws -> [[ElevatedCoordinate]] {
        let count = try reader.readCount()
        return try (0..<count).map { _ in try reader.readElevatedCoordinates() }
    }

    public static func _geoJSONCoordinates(_ rings: [[ElevatedCoordinate]], precision: Int) -> String {
        GeoJSONText.list(rings) { GeoJSONText.positions($0.closed, precision: precision) }
    }

    public static func _validate(_ rings: [[ElevatedCoordinate]], srid: SRID) throws {
        try GeometryEncodingError.checkRings(rings, srid: srid)
    }
}

/// Several points with elevation in one geometry, for example the peaks of a hike.
public enum MultiPointZ: Elevated {
    public static let _wkbType: UInt32 = 1004
    public static let _geoJSONType = "MultiPoint"

    public static func _write(_ points: [ElevatedCoordinate], into writer: inout _WKBWriter) {
        writer.write(UInt32(points.count))
        for point in points {
            writer.writeHeader(PointZ.self)
            PointZ._write(point, into: &writer)
        }
    }

    public static func _read(from reader: inout _WKBReader) throws -> [ElevatedCoordinate] {
        let count = try reader.readCount()
        return try (0..<count).map { _ in try reader.readGeometry(PointZ.self) }
    }

    public static func _geoJSONCoordinates(_ points: [ElevatedCoordinate], precision: Int) -> String {
        GeoJSONText.positions(points, precision: precision)
    }

    public static func _validate(_ points: [ElevatedCoordinate], srid: SRID) throws {
        try GeometryEncodingError.checkParts(points) { try PointZ._validate($0, srid: srid) }
    }
}

/// Several areas with the elevation of their edges in one geometry, for example the roofs of a building.
public enum MultiPolygonZ: Areal, Elevated {
    public static let _wkbType: UInt32 = 1006
    public static let _geoJSONType = "MultiPolygon"

    public static func _write(_ polygons: [[[ElevatedCoordinate]]], into writer: inout _WKBWriter) {
        writer.write(UInt32(polygons.count))
        for polygon in polygons {
            writer.writeHeader(PolygonZ.self)
            PolygonZ._write(polygon, into: &writer)
        }
    }

    public static func _read(from reader: inout _WKBReader) throws -> [[[ElevatedCoordinate]]] {
        let count = try reader.readCount()
        return try (0..<count).map { _ in try reader.readGeometry(PolygonZ.self) }
    }

    public static func _geoJSONCoordinates(_ polygons: [[[ElevatedCoordinate]]], precision: Int) -> String {
        GeoJSONText.list(polygons) { PolygonZ._geoJSONCoordinates($0, precision: precision) }
    }

    public static func _validate(_ polygons: [[[ElevatedCoordinate]]], srid: SRID) throws {
        try GeometryEncodingError.checkParts(polygons) { try PolygonZ._validate($0, srid: srid) }
    }
}

/// One of the geometries of a `GeometryCollection`.
public enum GeometryMember: Hashable, Sendable {
    case point(Coordinate)
    case pointZ(ElevatedCoordinate)
    case lineString([Coordinate])
    case lineStringZ([ElevatedCoordinate])
    case polygon([[Coordinate]])
    case polygonZ([[ElevatedCoordinate]])

    var isElevated: Bool {
        switch self {
        case .pointZ, .lineStringZ, .polygonZ: true
        case .point, .lineString, .polygon: false
        }
    }

    var elevated: Self {
        func elevate(_ coordinate: Coordinate) -> ElevatedCoordinate {
            ElevatedCoordinate(coordinate, elevation: 0)
        }
        return switch self {
        case .pointZ, .lineStringZ, .polygonZ: self
        case .point(let point): .pointZ(elevate(point))
        case .lineString(let line): .lineStringZ(line.map(elevate))
        case .polygon(let rings): .polygonZ(rings.map { $0.map(elevate) })
        }
    }

    func write(into writer: inout _WKBWriter) {
        switch self {
        case .point(let point):
            writer.writeHeader(Point.self)
            Point._write(point, into: &writer)
        case .pointZ(let point):
            writer.writeHeader(PointZ.self)
            PointZ._write(point, into: &writer)
        case .lineString(let line):
            writer.writeHeader(LineString.self)
            LineString._write(line, into: &writer)
        case .lineStringZ(let line):
            writer.writeHeader(LineStringZ.self)
            LineStringZ._write(line, into: &writer)
        case .polygon(let rings):
            writer.writeHeader(Polygon.self)
            Polygon._write(rings, into: &writer)
        case .polygonZ(let rings):
            writer.writeHeader(PolygonZ.self)
            PolygonZ._write(rings, into: &writer)
        }
    }

    func validate(srid: SRID) throws {
        switch self {
        case .point(let point): try Point._validate(point, srid: srid)
        case .pointZ(let point): try PointZ._validate(point, srid: srid)
        case .lineString(let line): try LineString._validate(line, srid: srid)
        case .lineStringZ(let line): try LineStringZ._validate(line, srid: srid)
        case .polygon(let rings): try Polygon._validate(rings, srid: srid)
        case .polygonZ(let rings): try PolygonZ._validate(rings, srid: srid)
        }
    }

    var positions: [Coordinate] {
        switch self {
        case .point(let point): Point._positions(point)
        case .pointZ(let point): PointZ._positions(point)
        case .lineString(let line): LineString._positions(line)
        case .lineStringZ(let line): LineStringZ._positions(line)
        case .polygon(let rings): Polygon._positions(rings)
        case .polygonZ(let rings): PolygonZ._positions(rings)
        }
    }

    static func read(from reader: inout _WKBReader) throws -> GeometryMember {
        let type = try reader.readMemberHeader()
        switch type {
        case Point._wkbType: return .point(try Point._read(from: &reader))
        case PointZ._wkbType: return .pointZ(try PointZ._read(from: &reader))
        case LineString._wkbType: return .lineString(try LineString._read(from: &reader))
        case LineStringZ._wkbType: return .lineStringZ(try LineStringZ._read(from: &reader))
        case Polygon._wkbType: return .polygon(try Polygon._read(from: &reader))
        case PolygonZ._wkbType: return .polygonZ(try PolygonZ._read(from: &reader))
        default: throw GeometryDecodingError.unexpectedType(expected: GeometryCollection._wkbType, found: type)
        }
    }

    func geoJSON(precision: Int) -> String {
        switch self {
        case .point(let point): Point._geoJSON(point, precision: precision)
        case .pointZ(let point): PointZ._geoJSON(point, precision: precision)
        case .lineString(let line): LineString._geoJSON(line, precision: precision)
        case .lineStringZ(let line): LineStringZ._geoJSON(line, precision: precision)
        case .polygon(let rings): Polygon._geoJSON(rings, precision: precision)
        case .polygonZ(let rings): PolygonZ._geoJSON(rings, precision: precision)
        }
    }
}

/// Any mix of points, lines and areas, as the ones in a GeoJSON file. A column of them has no elevation.
public enum GeometryCollection: GeometryShape {
    public static let _wkbType: UInt32 = 7
    public static let _elevatedWKBType: UInt32 = 1007
    public static let _geoJSONType = "GeometryCollection"

    public static func _accepts(_ type: UInt32) -> Bool {
        type == _wkbType || type == _elevatedWKBType
    }

    public static func _wkbType(of members: [GeometryMember]) -> UInt32 {
        members.contains(where: \.isElevated) ? _elevatedWKBType : _wkbType
    }

    public static func _write(_ members: [GeometryMember], into writer: inout _WKBWriter) {
        // If one member has an elevation, SpatiaLite reads all of them as if they had it, and mixes up the coordinates
        // of the lines and the areas that do not.
        let isElevated = members.contains(where: \.isElevated)
        writer.write(UInt32(members.count))
        for member in members {
            (isElevated ? member.elevated : member).write(into: &writer)
        }
    }

    public static func _read(from reader: inout _WKBReader) throws -> [GeometryMember] {
        let count = try reader.readCount()
        return try (0..<count).map { _ in try GeometryMember.read(from: &reader) }
    }

    public static func _geoJSONCoordinates(_ members: [GeometryMember], precision: Int) -> String {
        GeoJSONText.list(members) { $0.geoJSON(precision: precision) }
    }

    public static func _geoJSON(_ members: [GeometryMember], precision: Int) -> String {
        #"{"type":"GeometryCollection","geometries":\#(_geoJSONCoordinates(members, precision: precision))}"#
    }

    public static func _validate(_ members: [GeometryMember], srid: SRID) throws {
        try GeometryEncodingError.checkParts(members) { try $0.validate(srid: srid) }
    }

    public static func _positions(_ members: [GeometryMember]) -> [Coordinate] {
        members.flatMap(\.positions)
    }
}

/// A shape that a column can have. `Curves` and `Surface` are only for the result of a function.
public protocol ColumnShape: GeometryShape {
    static var _columnType: String { get }
    static var _dimension: String { get }
}

extension ColumnShape {
    public static var _dimension: String { "XY" }
}

extension Point: ColumnShape {
    public static let _columnType = "POINT"
}

extension LineString: ColumnShape {
    public static let _columnType = "LINESTRING"
}

extension Polygon: ColumnShape {
    public static let _columnType = "POLYGON"
}

extension MultiPoint: ColumnShape {
    public static let _columnType = "MULTIPOINT"
}

extension MultiLineString: ColumnShape {
    public static let _columnType = "MULTILINESTRING"
}

extension MultiPolygon: ColumnShape {
    public static let _columnType = "MULTIPOLYGON"
}

// The column has no elevation, so the shapes that have it cannot be saved there.
extension GeometryCollection: ColumnShape {
    public static let _columnType = "GEOMETRYCOLLECTION"
}

extension PointZ: ColumnShape {
    public static let _columnType = "POINT"
    public static let _dimension = "XYZ"
}

extension PolygonZ: ColumnShape {
    public static let _columnType = "POLYGON"
    public static let _dimension = "XYZ"
}

extension LineStringZ: ColumnShape {
    public static let _columnType = "LINESTRING"
    public static let _dimension = "XYZ"
}

extension MultiLineStringZ: ColumnShape {
    public static let _columnType = "MULTILINESTRING"
    public static let _dimension = "XYZ"
}

extension MultiPointZ: ColumnShape {
    public static let _columnType = "MULTIPOINT"
    public static let _dimension = "XYZ"
}

extension MultiPolygonZ: ColumnShape {
    public static let _columnType = "MULTIPOLYGON"
    public static let _dimension = "XYZ"
}
