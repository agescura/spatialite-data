import Foundation
import StructuredQueriesCore

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Reference == WGS84 {
    /// The geometry in KML, the format of Google Earth. The precision is the number of decimals: with 6, it is some 10
    /// centimeters.
    public func kml(precision: Int = 6) -> SQLQueryExpression<QueryValue.Nullability.Text> {
        SQLQueryExpression("AsKml(\(self), \(precision))")
    }

    /// The geometry in KML inside a `Placemark`, which gives it a name on the map. A file has them in
    /// `<kml xmlns="http://www.opengis.net/kml/2.2"><Document>…</Document></kml>`.
    public func kmlPlacemark<Name: QueryExpression<String>, Description: QueryExpression<String>>(
        name: Name, description: Description = "", precision: Int = 6
    ) -> SQLQueryExpression<QueryValue.Nullability.Text> {
        SQLQueryExpression("AsKml(\(name), \(description), \(self), \(precision))")
    }
}

extension QueryExpression where QueryValue: SpatialValue {
    /// The geometry in GML 3, a format of many public services. The precision is the number of decimals. The latitude goes
    /// before the longitude, as its name of WGS 84 says. The file around it has to declare `gml`.
    public func gml(precision: Int = 6) -> SQLQueryExpression<QueryValue.Nullability.Text> {
        // The name has the version between the colons, and there is none.
        SQLQueryExpression("replace(AsGml(3, \(self), \(precision)), ':crs:EPSG:', ':crs:EPSG::')")
    }
}

extension Geometry where Shape == GeometryCollection {
    /// All the points, lines and areas of a KML text, as a file of Google Earth, wherever they are in it. It is `NULL` if
    /// there are none, or if the text is not right. As with any other geometry, the database throws if a line has only one
    /// point.
    public static func fromKML(_ text: String) -> SQLQueryExpression<Geometry<GeometryCollection>?> {
        guard let members = XMLGeometries(text)?.members, !members.isEmpty else { return SQLQueryExpression("NULL") }
        return SQLQueryExpression("\(Geometry<GeometryCollection>(members))")
    }
}

extension Geometry where Shape == MultiLineString {
    /// All the lines of a KML text, as a file of Google Earth, wherever they are in it, without their elevation. It is
    /// `NULL` if there are none, or if the text is not right.
    public static func fromKML(_ text: String) -> SQLQueryExpression<Geometry<MultiLineString>?> {
        let lines = XMLGeometries(text)?.members.compactMap { member -> [Coordinate]? in
            switch member {
            case .lineString, .lineStringZ: member.positions
            case .point, .pointZ, .polygon, .polygonZ: nil
            }
        }
        guard let lines, !lines.isEmpty else { return SQLQueryExpression("NULL") }
        return SQLQueryExpression("\(Geometry<MultiLineString>(lines))")
    }
}

extension SpatialGeometry where Shape == GeometryCollection {
    /// All the points, lines and areas of a GML text, wherever they are in it. It is `NULL` if there are none, if the text is
    /// not right, if it has curves that are not made of straight lines, or if it says that it is in another reference system.
    ///
    /// If the name of the system is a `urn:ogc:def:crs` or its address, its coordinates come in the order of the system: in
    /// WGS 84, the latitude goes first. With another name, as `EPSG:4326`, or without one, the longitude goes first.
    public static func fromGML(_ text: String) -> SQLQueryExpression<SpatialGeometry<GeometryCollection, Reference>?> {
        guard
            let geometries = XMLGeometries(text), !geometries.members.isEmpty,
            let hasOrderOfSystem = geometries.hasOrderOfSystem(Reference.srid)
        else { return SQLQueryExpression("NULL") }
        guard hasOrderOfSystem else { return SQLQueryExpression("\(Self(geometries.members))") }
        if Reference.srid == .wgs84 {
            return SQLQueryExpression("\(Self(geometries.members.map(\.swapped)))")
        }
        // Only the database knows the order of the other systems.
        return SQLQueryExpression(
            """
            (SELECT CASE SridHasFlippedAxes(\(raw: Reference.srid.rawValue)) WHEN 1 THEN SwapCoords("g1") ELSE "g1" END \
            FROM (SELECT \(Self(geometries.members)) AS "g1"))
            """
        )
    }
}

extension GeometryMember {
    fileprivate var swapped: Self {
        func swap(_ coordinate: Coordinate) -> Coordinate {
            Coordinate(latitude: coordinate.longitude, longitude: coordinate.latitude)
        }
        func swap(_ position: ElevatedCoordinate) -> ElevatedCoordinate {
            ElevatedCoordinate(swap(position.coordinate), elevation: position.elevation)
        }
        return switch self {
        case .point(let point): .point(swap(point))
        case .pointZ(let point): .pointZ(swap(point))
        case .lineString(let line): .lineString(line.map(swap))
        case .lineStringZ(let line): .lineStringZ(line.map(swap))
        case .polygon(let rings): .polygon(rings.map { $0.map(swap) })
        case .polygonZ(let rings): .polygonZ(rings.map { $0.map(swap) })
        }
    }
}

/// The points, the lines and the areas of a KML or GML text.
///
/// GeomFromKml and GeomFromGml crash with a text that ends too early, and the first one also with the `<tessellate>` that
/// Google Earth writes in every line. That is why the app reads the text, and not SpatiaLite.
private struct XMLGeometries {
    var members: [GeometryMember]
    var systems: Set<String>

    init?(_ text: String) {
        // The text is already decoded, so what the declaration says about its bytes is not true anymore.
        var text = text.drop(while: \.isWhitespace)
        if text.hasPrefix("<?xml"), let end = text.range(of: "?>") { text = text[end.upperBound...] }
        let reader = XMLGeometryReader()
        let parser = XMLParser(data: Data(text.utf8))
        parser.delegate = reader
        guard parser.parse(), reader.isRight else { return nil }
        members = reader.members
        systems = reader.systems
    }

    /// If the coordinates are in the order that the reference system says, and not always with the longitude first. It is
    /// `nil` if the text is in another system.
    func hasOrderOfSystem(_ srid: SRID) -> Bool? {
        var orders: Set<Bool> = []
        for system in systems {
            // As `urn:ogc:def:crs:EPSG::4326`, `http://www.opengis.net/def/crs/EPSG/0/4326`, `EPSG:4326`, or
            // `http://www.opengis.net/gml/srs/epsg.xml#4326`.
            let code = system.split { ":/#".contains($0) }.last.map(String.init)
            let isLongitudeFirst = code == "CRS84"
            guard isLongitudeFirst ? srid == .wgs84 : code == "\(srid.rawValue)" else { return nil }
            orders.insert(!isLongitudeFirst && ["urn:ogc:def:crs:", "/def/crs/"].contains { system.contains($0) })
        }
        return orders.count > 1 ? nil : orders.first ?? false
    }
}

private final class XMLGeometryReader: NSObject, XMLParserDelegate {
    private(set) var members: [GeometryMember] = []
    private(set) var systems: Set<String> = []
    private(set) var isRight = true
    private var shape: String?
    private var positions: [[Double]] = []
    private var rings: [[[Double]]] = []
    private var isHole = false
    private var text: String?
    private var dimensions: [Int] = [2]

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String]
    ) {
        dimensions.append(attributes["srsDimension"].flatMap { Int($0) } ?? dimensions.last ?? 2)
        if let system = attributes["srsName"] { systems.insert(system) }
        switch localName(name) {
        case "Point", "LineString", "LineStringSegment", "Polygon", "PolygonPatch":
            guard shape == nil else { return stop(parser) }
            shape = localName(name)
            positions = []
            rings = []
        case "LinearRing":
            positions = []
            // In KML, a ring can also be alone.
            if shape == nil { shape = "LinearRing" }
        case "outerBoundaryIs", "exterior": isHole = false
        case "innerBoundaryIs", "interior": isHole = true
        case "coordinates", "pos", "posList": text = ""
        // The curves of GML, and a ring that is made of them.
        case "Arc", "ArcString", "ArcByCenterPoint", "ArcByBulge", "ArcStringByBulge", "Circle", "CircleByCenterPoint",
            "CubicSpline", "BSpline", "Bezier", "Clothoid", "Geodesic", "GeodesicString", "OffsetCurve", "Ring",
            "OrientableCurve":
            stop(parser)
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters characters: String) {
        text?.append(characters)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let dimension = dimensions.popLast() ?? 2
        switch localName(name) {
        case "coordinates": read(parser) { try numbers($0.split(whereSeparator: \.isWhitespace)) { $0.split(separator: ",") } }
        case "pos": read(parser) { try numbers([$0]) { $0.split(whereSeparator: \.isWhitespace) } }
        case "posList":
            read(parser) { text in
                let values = text.split(whereSeparator: \.isWhitespace)
                guard dimension > 0 else { throw GeometryEncodingError.empty }
                return try numbers(stride(from: 0, to: values.count, by: dimension).map { Array(values[$0...].prefix(dimension)) }) { $0 }
            }
        case "LinearRing" where shape == "LinearRing": end { .lineString($0) } elevated: { .lineStringZ($0) }
        case "LinearRing": rings.insert(positions, at: isHole ? rings.count : 0)
        case "LineString", "LineStringSegment": end { .lineString($0) } elevated: { .lineStringZ($0) }
        case "Point":
            guard positions.count == 1 else { return stop(parser) }
            end { .point($0[0]) } elevated: { .pointZ($0[0]) }
        case "Polygon", "PolygonPatch":
            // All the positions are together only to know if they have elevation.
            let lengths = rings.map(\.count)
            positions = Array(rings.joined())
            end { .polygon(divide($0, lengths)) } elevated: { .polygonZ(divide($0, lengths)) }
        default: break
        }
    }

    private func localName(_ name: String) -> String {
        name.split(separator: ":").last.map(String.init) ?? name
    }

    private func stop(_ parser: XMLParser) {
        isRight = false
        parser.abortParsing()
    }

    private func read(_ parser: XMLParser, _ positions: (String) throws -> [[Double]]) {
        defer { text = nil }
        // What is not inside a shape is another thing, as the frame around all of them.
        guard shape != nil, let text else { return }
        do { self.positions += try positions(text) } catch { stop(parser) }
    }

    // A position has two numbers, or three with its elevation. If only some of them have one, the shape has none.
    private func end(
        _ member: ([Coordinate]) -> GeometryMember, elevated: ([ElevatedCoordinate]) -> GeometryMember
    ) {
        let coordinates = positions.map { Coordinate(latitude: $0[1], longitude: $0[0]) }
        if !positions.isEmpty, positions.allSatisfy({ $0.count == 3 }) {
            members.append(elevated(zip(coordinates, positions).map { ElevatedCoordinate($0, elevation: $1[2]) }))
        } else {
            members.append(member(coordinates))
        }
        shape = nil
    }
}

private func numbers<Tuple>(_ tuples: [Tuple], _ parts: (Tuple) -> [Substring]) throws -> [[Double]] {
    try tuples.map { tuple in
        let numbers = parts(tuple).compactMap { Double($0) }
        guard 2...3 ~= numbers.count, numbers.count == parts(tuple).count else { throw GeometryEncodingError.empty }
        return numbers
    }
}

private func divide<Element>(_ elements: [Element], _ lengths: [Int]) -> [[Element]] {
    var rest = elements[...]
    return lengths.map { length in
        defer { rest = rest.dropFirst(length) }
        return Array(rest.prefix(length))
    }
}
