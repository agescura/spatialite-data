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

/// What a KML or a GPX file can be read as: everything, or only its lines, with the time of each position or without it.
public protocol FileShape: GeometryShape {
    static func _geometry(of members: [_FileMember]) -> Geometry<Self>?
    static func _members(of geometry: Geometry<Self>) -> [_FileMember]
}

/// A point, a line or an area of a file, with the seconds when somebody was in each position, if the file has them.
public struct _FileMember: Sendable {
    let member: GeometryMember
    let times: [Double?]
}

extension Geometry where Shape: FileShape {
    /// What a KML text has, as a file of Google Earth, wherever it is in it. It is `NULL` if there is nothing with this
    /// shape, or if the text is not right. As with any other geometry, the database throws if a line has only one point.
    ///
    /// * `GeometryCollection` is all the points, lines and areas.
    /// * `MultiLineString` is all the lines, without their elevation.
    /// * `MultiLineStringM` is the tracks where every position has a time, which is the measure, in seconds since 1970.
    /// * `MultiLineStringZM` is the ones that also have the elevation of every position.
    ///
    /// For the names of the places, use `NamedGeometry`.
    public static func fromKML(_ text: String) -> SQLQueryExpression<Geometry<Shape>?> {
        expression(XMLGeometries(text, format: .kml))
    }

    /// What a GPX text has, as the file of a watch or of a web of routes: its places, its routes, and each part of its tracks.
    /// It is `NULL` if there is nothing with this shape, or if the text is not right. The parts of a track with only one point
    /// are left out.
    ///
    /// * `GeometryCollection` is all the points and lines.
    /// * `MultiLineString` is all the lines, without their elevation.
    /// * `MultiLineStringM` is the lines where every position has a time, which is the measure, in seconds since 1970.
    /// * `MultiLineStringZM` is the ones that also have the elevation of every position.
    ///
    /// For the names of the places, use `NamedGeometry`.
    public static func fromGPX(_ text: String) -> SQLQueryExpression<Geometry<Shape>?> {
        expression(XMLGeometries(text, format: .gpx))
    }

    private static func expression(_ file: XMLGeometries?) -> SQLQueryExpression<Geometry<Shape>?> {
        guard let geometry = file.flatMap({ Shape._geometry(of: $0.members) }) else { return SQLQueryExpression("NULL") }
        return SQLQueryExpression("\(geometry)")
    }
}

extension GeometryCollection: FileShape {
    public static func _geometry(of members: [_FileMember]) -> Geometry<Self>? {
        members.isEmpty ? nil : Geometry(members.map(\.member))
    }

    public static func _members(of geometry: Geometry<Self>) -> [_FileMember] {
        geometry.coordinates.map { _FileMember(member: $0, times: []) }
    }
}

extension MultiLineString: FileShape {
    public static func _geometry(of members: [_FileMember]) -> Geometry<Self>? {
        let lines = members.compactMap { file -> [Coordinate]? in
            switch file.member {
            case .lineString, .lineStringZ: file.member.positions
            case .point, .pointZ, .polygon, .polygonZ: nil
            }
        }
        return lines.isEmpty ? nil : Geometry(lines)
    }

    public static func _members(of geometry: Geometry<Self>) -> [_FileMember] {
        geometry.coordinates.map { _FileMember(member: .lineString($0), times: []) }
    }
}

extension MultiLineStringM: FileShape {
    public static func _geometry(of members: [_FileMember]) -> Geometry<Self>? {
        let lines = members.compactMap { file in
            file.allTimes.map { zip(file.member.positions, $0).map { MeasuredCoordinate($0, measure: $1) } }
        }
        return lines.isEmpty ? nil : Geometry(lines)
    }

    public static func _members(of geometry: Geometry<Self>) -> [_FileMember] {
        geometry.coordinates.map { _FileMember(member: .lineString($0.map(\.coordinate)), times: $0.map(\.measure)) }
    }
}

extension MultiLineStringZM: FileShape {
    public static func _geometry(of members: [_FileMember]) -> Geometry<Self>? {
        let lines = members.compactMap { file -> [ElevatedMeasuredCoordinate]? in
            guard case .lineStringZ(let line) = file.member, let times = file.allTimes else { return nil }
            return zip(line, times).map {
                ElevatedMeasuredCoordinate($0.coordinate, elevation: $0.elevation, measure: $1)
            }
        }
        return lines.isEmpty ? nil : Geometry(lines)
    }

    public static func _members(of geometry: Geometry<Self>) -> [_FileMember] {
        geometry.coordinates.map { line in
            _FileMember(
                member: .lineStringZ(line.map { ElevatedCoordinate($0.coordinate, elevation: $0.elevation) }),
                times: line.map(\.measure)
            )
        }
    }
}

extension _FileMember {
    // A point can also have a time, but it is not a line.
    fileprivate var allTimes: [Double]? {
        let all = times.compactMap { $0 }
        return all.count > 1 && all.count == member.positions.count ? all : nil
    }
}

/// A place, a route or a track of a file, with its name. It is read in Swift, so each one can be a row of a table:
///
/// ```swift
/// let tracks = NamedGeometry<MultiLineString>.fromGPX(text) ?? []
/// try Track.insert { tracks.map { Track.Draft(name: $0.name ?? "", geometry: $0.geometry) } }.execute(db)
/// ```
///
/// The shape is `GeometryCollection` for everything, or `MultiLineString`, `MultiLineStringM` or `MultiLineStringZM` for what
/// has lines. The last two have the time of each position, in seconds since 1970.
public struct NamedGeometry<Shape: FileShape>: Hashable, Sendable {
    /// The name, or `nil` if the file does not have it.
    public var name: String?
    /// What the file says about it. In KML, it can be HTML.
    public var description: String?
    /// Where it is. A track with pauses has several lines.
    public var geometry: Geometry<Shape>

    public init(name: String? = nil, description: String? = nil, geometry: Geometry<Shape>) {
        self.name = name
        self.description = description
        self.geometry = geometry
    }

    /// The `Placemark`s of a KML text that have this shape. It is `nil` if the text is not right.
    public static func fromKML(_ text: String) -> [Self]? {
        XMLGeometries(text, format: .kml).map(all)
    }

    /// The places, the routes and the tracks of a GPX text that have this shape. It is `nil` if the text is not right.
    public static func fromGPX(_ text: String) -> [Self]? {
        XMLGeometries(text, format: .gpx).map(all)
    }

    private static func all(in file: XMLGeometries) -> [Self] {
        file.features.compactMap { feature in
            Shape._geometry(of: Array(file.members[feature.members])).map {
                Self(name: feature.name, description: feature.description, geometry: $0)
            }
        }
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
            let geometries = XMLGeometries(text, format: .gml), !geometries.members.isEmpty,
            let hasOrderOfSystem = geometries.hasOrderOfSystem(Reference.srid)
        else { return SQLQueryExpression("NULL") }
        let members = geometries.members.map(\.member)
        guard hasOrderOfSystem else { return SQLQueryExpression("\(Self(members))") }
        if Reference.srid == .wgs84 {
            return SQLQueryExpression("\(Self(members.map(\.swapped)))")
        }
        // Only the database knows the order of the other systems.
        return SQLQueryExpression(
            """
            (SELECT CASE SridHasFlippedAxes(\(raw: Reference.srid.rawValue)) WHEN 1 THEN SwapCoords("g1") ELSE "g1" END \
            FROM (SELECT \(Self(members)) AS "g1"))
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

private enum XMLFormat {
    case kml, gml, gpx
}

/// The points, the lines and the areas of a KML, GML or GPX text.
///
/// GeomFromKml and GeomFromGml crash with a text that ends too early, and the first one also with the `<tessellate>` that
/// Google Earth writes in every line. That is why the app reads the text, and not SpatiaLite.
private struct XMLGeometries {
    var members: [_FileMember]
    var features: [XMLFeature]
    var systems: Set<String>

    init?(_ text: String, format: XMLFormat) {
        // The text is already decoded, so what the declaration says about its bytes is not true anymore.
        var text = text.drop(while: \.isWhitespace)
        if text.hasPrefix("<?xml"), let end = text.range(of: "?>") { text = text[end.upperBound...] }
        let reader = XMLGeometryReader(format)
        let parser = XMLParser(data: Data(text.utf8))
        parser.delegate = reader
        guard parser.parse(), reader.isRight else { return nil }
        members = reader.members
        features = reader.features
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

/// What has a name in a file: a `Placemark` of KML, or a place, a route or a track of GPX.
private struct XMLFeature {
    var name: String?
    var description: String?
    var members: Range<Int>
}

private final class XMLGeometryReader: NSObject, XMLParserDelegate {
    private(set) var members: [_FileMember] = []
    private(set) var features: [XMLFeature] = []
    private(set) var systems: Set<String> = []
    private(set) var isRight = true
    private let format: XMLFormat
    private var elements: [String] = []
    private var feature: XMLFeature?
    private var shape: String?
    private var positions: [[Double]] = []
    private var times: [Double?] = []
    private var rings: [[[Double]]] = []
    private var isHole = false
    private var text: String?
    private var dimensions: [Int] = [2]

    init(_ format: XMLFormat) {
        self.format = format
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String]
    ) {
        let name = localName(name)
        let parent = elements.last
        elements.append(name)
        dimensions.append(attributes["srsDimension"].flatMap { Int($0) } ?? dimensions.last ?? 2)
        if let system = attributes["srsName"] { systems.insert(system) }
        if format == .gpx {
            startGPX(parser, name, in: parent, attributes)
        } else {
            start(parser, name, in: parent)
        }
    }

    private func start(_ parser: XMLParser, _ name: String, in parent: String?) {
        switch name {
        case "Placemark": feature = XMLFeature(members: members.count..<members.count)
        case "name" where parent == "Placemark", "description" where parent == "Placemark": text = ""
        // In GML, a service can give any name to its own elements.
        case "Track" where format == .gml: break
        case "Point", "LineString", "LineStringSegment", "Polygon", "PolygonPatch", "Track":
            guard shape == nil else { return stop(parser) }
            shape = name
            positions = []
            times = []
            rings = []
        case "when" where shape == "Track", "coord" where shape == "Track": text = ""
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

    // In GPX, the position is in the attributes of a point, and its elevation and its time are inside. The extensions of each
    // brand can have the same names, but not in the same place.
    private func startGPX(_ parser: XMLParser, _ name: String, in parent: String?, _ attributes: [String: String]) {
        switch name {
        case "wpt", "rte", "trk":
            feature = XMLFeature(members: members.count..<members.count)
            fallthrough
        case "trkseg":
            positions = []
            times = []
        default: break
        }
        switch name {
        case "wpt", "rtept", "trkpt":
            guard
                let latitude = attributes["lat"].flatMap(Double.init), let longitude = attributes["lon"].flatMap(Double.init)
            else { return stop(parser) }
            positions.append([longitude, latitude])
            times.append(nil)
        case "ele" where isPoint(parent), "time" where isPoint(parent): text = ""
        case "name" where isFeature(parent), "desc" where isFeature(parent): text = ""
        default: break
        }
    }

    private func isPoint(_ element: String?) -> Bool {
        ["wpt", "rtept", "trkpt"].contains(element)
    }

    private func isFeature(_ element: String?) -> Bool {
        ["wpt", "rte", "trk"].contains(element)
    }

    func parser(_ parser: XMLParser, foundCharacters characters: String) {
        text?.append(characters)
    }

    // Google Earth writes the descriptions like this.
    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        text?.append(String(decoding: block, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let name = localName(name)
        elements.removeLast()
        let dimension = dimensions.popLast() ?? 2
        if format == .gpx {
            endGPX(parser, name, in: elements.last)
        } else {
            end(parser, name, in: elements.last, dimension: dimension)
        }
    }

    private func end(_ parser: XMLParser, _ name: String, in parent: String?, dimension: Int) {
        switch name {
        case "Placemark": endFeature()
        case "name" where parent == "Placemark": feature?.name = words()
        case "description" where parent == "Placemark": feature?.description = words()
        case "when" where shape == "Track": times.append(seconds())
        case "coord" where shape == "Track":
            // Without a position, it is empty, and its time has to be left out too.
            guard let words = words() else { return positions.append([]) }
            text = words
            read(parser) { try numbers([$0]) { $0.split(whereSeparator: \.isWhitespace) } }
        case "Track" where shape == "Track":
            // Each position has its time, in the same order.
            times = times.count == positions.count ? zip(times, positions).filter { !$1.isEmpty }.map { $0.0 } : []
            positions.removeAll(where: \.isEmpty)
            endLine()
        case "coordinates": read(parser) { try numbers($0.split(whereSeparator: \.isWhitespace)) { $0.split(separator: ",") } }
        case "pos": read(parser) { try numbers([$0]) { $0.split(whereSeparator: \.isWhitespace) } }
        case "posList":
            read(parser) { text in
                let values = text.split(whereSeparator: \.isWhitespace)
                guard dimension > 0 else { throw GeometryEncodingError.empty }
                let starts = stride(from: 0, to: values.count, by: dimension)
                return try numbers(starts.map { Array(values[$0...].prefix(dimension)) }) { $0 }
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

    private func endGPX(_ parser: XMLParser, _ name: String, in parent: String?) {
        switch name {
        case "ele" where isPoint(parent):
            guard let words = words() else { return }
            guard let elevation = Double(words), let last = positions.indices.last else { return stop(parser) }
            positions[last].append(elevation)
        case "time" where isPoint(parent):
            guard let last = times.indices.last else { return stop(parser) }
            times[last] = seconds()
        case "name" where isFeature(parent): feature?.name = words()
        case "desc" where isFeature(parent): feature?.description = words()
        case "wpt":
            guard positions.count == 1 else { return stop(parser) }
            end { .point($0[0]) } elevated: { .pointZ($0[0]) }
            endFeature()
        case "trkseg": endLine()
        case "rte":
            endLine()
            endFeature()
        case "trk": endFeature()
        default: break
        }
    }

    // A watch leaves a part with one point, or with none, when somebody stops it.
    private func endLine() {
        guard positions.count > 1 else { return shape = nil }
        end { .lineString($0) } elevated: { .lineStringZ($0) }
    }

    private func endFeature() {
        guard var feature else { return }
        feature.members = feature.members.lowerBound..<members.count
        features.append(feature)
        self.feature = nil
    }

    /// What the element says, without the spaces around it.
    private func words() -> String? {
        defer { text = nil }
        let words = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return words.isEmpty ? nil : words
    }

    private func seconds() -> Double? {
        words().flatMap(secondsSince1970)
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
            append(elevated(zip(coordinates, positions).map { ElevatedCoordinate($0, elevation: $1[2]) }))
        } else {
            append(member(coordinates))
        }
        shape = nil
    }

    private func append(_ member: GeometryMember) {
        members.append(_FileMember(member: member, times: times))
        times = []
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

/// The seconds of a time as `2026-12-26T10:30:00.5+01:00`. Without a zone, it is the one of Greenwich. The formatters of
/// Foundation are too slow for the thousands of positions of a track.
private func secondsSince1970(_ text: String) -> Double? {
    let halves = text.split(separator: "T", omittingEmptySubsequences: false)
    guard halves.count == 2 else { return nil }
    let clockAndZone = halves[1]
    let zone = clockAndZone.firstIndex { $0 == "Z" || $0 == "+" || $0 == "-" } ?? clockAndZone.endIndex
    let clock = clockAndZone[..<zone].split(separator: ":", omittingEmptySubsequences: false)
    let day = halves[0].split(separator: "-", omittingEmptySubsequences: false).compactMap { UInt16($0) }.map(Int.init)
    guard
        day.count == 3, 1...12 ~= day[1], 1...31 ~= day[2],
        clock.count == 3, let hour = UInt8(clock[0]), hour < 24, let minute = UInt8(clock[1]), minute < 60,
        let second = Double(clock[2]), 0..<61 ~= second,
        let ahead = secondsAhead(clockAndZone[zone...])
    else { return nil }
    // The years start in March, so the day of a leap year is the last one.
    let year = day[1] > 2 ? day[0] : day[0] - 1
    let dayOfYear = (153 * ((day[1] + 9) % 12) + 2) / 5 + day[2] - 1
    let days = 365 * year + year / 4 - year / 100 + year / 400 + dayOfYear - 719_468
    return Double(days * 86_400 + Int(hour) * 3_600 + Int(minute) * 60 - ahead) + second
}

/// How far ahead of Greenwich a zone is, as `Z`, `+01:00`, `-0330` or `+01`.
private func secondsAhead(_ zone: Substring) -> Int? {
    if zone.isEmpty || zone == "Z" { return 0 }
    let digits = zone.dropFirst().filter { $0 != ":" }
    guard zone.first != "Z", digits.count == 2 || digits.count == 4, let number = UInt16(digits) else { return nil }
    let minutes = digits.count == 2 ? Int(number) * 60 : Int(number) / 100 * 60 + Int(number) % 100
    return (zone.first == "-" ? -60 : 60) * minutes
}
