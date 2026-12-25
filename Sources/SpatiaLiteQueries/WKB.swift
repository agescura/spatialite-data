/// Some bytes that are not the geometry that was expected.
public enum GeometryDecodingError: Error, Equatable {
    /// The bytes end before the geometry does.
    case truncated
    /// The byte that says the order of the others is not 0 or 1.
    case unknownByteOrder(UInt8)
    /// One of the bytes that SpatiaLite always writes has another value.
    case unexpectedMarker(UInt8)
    /// It is another shape. The numbers are the ones of WKB: 1 is a point, 2 is a line, 3 is an area, 4 to 6 are
    /// several of them, and 7 is a collection. With elevation, they start at 1,001, with a measure, at 2,001, and
    /// with both, at 3,001.
    case unexpectedType(expected: UInt32, found: UInt32)
    /// It is in another reference system.
    case unexpectedSRID(Int)
}

public struct _WKBWriter {
    public private(set) var bytes: [UInt8] = []
    private let format: _WKBReader.Format
    private var minX = Double.infinity
    private var minY = Double.infinity
    private var maxX = -Double.infinity
    private var maxY = -Double.infinity

    init(format: _WKBReader.Format = .wkb) {
        self.format = format
    }

    // The frame goes before the coordinates, so the blob is built once they are written.
    func spatiaLiteBlob(type: UInt32, srid: SRID) -> [UInt8] {
        var blob = Self(format: .spatiaLite)
        blob.bytes.reserveCapacity(bytes.count + 44)
        blob.bytes += [0x00, 0x01]
        blob.write(UInt32(bitPattern: Int32(truncatingIfNeeded: srid.rawValue)))
        for limit in [minX, minY, maxX, maxY] {
            blob.write(limit)
        }
        blob.bytes.append(0x7C)
        blob.write(type)
        blob.bytes += bytes
        blob.bytes.append(0xFE)
        return blob.bytes
    }

    public mutating func writeHeader<Shape: _GeometryCoding>(_ shape: Shape.Type) {
        writeHeader(type: Shape._wkbType)
    }

    mutating func writeHeader(type: UInt32) {
        switch format {
        case .wkb: bytes.append(0x01)
        case .spatiaLite: bytes.append(0x69)
        }
        write(type)
    }

    public mutating func write(_ value: UInt32) {
        withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
    }

    public mutating func write(_ value: Double) {
        withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes.append(contentsOf: $0) }
    }

    public mutating func write(_ coordinate: Coordinate) {
        minX = min(minX, coordinate.longitude)
        minY = min(minY, coordinate.latitude)
        maxX = max(maxX, coordinate.longitude)
        maxY = max(maxY, coordinate.latitude)
        write(coordinate.longitude)
        write(coordinate.latitude)
    }

    public mutating func write(_ coordinates: [Coordinate]) {
        write(UInt32(coordinates.count))
        for coordinate in coordinates {
            write(coordinate)
        }
    }

    public mutating func write(_ positions: [ElevatedCoordinate]) {
        write(UInt32(positions.count))
        for position in positions {
            write(position.coordinate)
            write(position.elevation)
        }
    }

    public mutating func write(_ positions: [MeasuredCoordinate]) {
        write(UInt32(positions.count))
        for position in positions {
            write(position.coordinate)
            write(position.measure)
        }
    }

    public mutating func write(_ positions: [ElevatedMeasuredCoordinate]) {
        write(UInt32(positions.count))
        for position in positions {
            write(position.coordinate)
            write(position.elevation)
            write(position.measure)
        }
    }
}

public struct _WKBReader {
    enum Format {
        case wkb
        case spatiaLite
    }

    private let bytes: [UInt8]
    private let format: Format
    private var offset = 0
    private var isLittleEndian = true
    private var isCompressed = false
    public private(set) var geometryType: UInt32 = 0
    private(set) var srid: Int?

    init(_ bytes: [UInt8], format: Format) {
        self.bytes = bytes
        self.format = format
    }

    public mutating func readGeometry<Shape: _GeometryCoding>(_ shape: Shape.Type) throws -> Shape.Coordinates {
        let isRoot = offset == 0
        let type = try readHeader(isRoot: isRoot)
        guard Shape._accepts(type) else {
            throw GeometryDecodingError.unexpectedType(expected: Shape._wkbType, found: type)
        }
        let coordinates = try Shape._read(from: &self)
        if format == .spatiaLite, isRoot {
            try expect(0xFE)
        }
        return coordinates
    }

    public mutating func readMemberHeader() throws -> UInt32 {
        try readHeader(isRoot: false)
    }

    private mutating func readHeader(isRoot: Bool) throws -> UInt32 {
        switch format {
        case .wkb:
            try readByteOrder(try readByte())
        case .spatiaLite where isRoot:
            try expect(0x00)
            try readByteOrder(try readByte())
            srid = Int(Int32(bitPattern: try readUInt32()))
            for _ in 0..<4 {
                _ = try readDouble()
            }
            try expect(0x7C)
        case .spatiaLite:
            try expect(0x69)
        }
        var type = try readUInt32()
        isCompressed = format == .spatiaLite
            && (1_000_000..<1_004_000).contains(type) && (1...7).contains(type % 1_000)
        if isCompressed {
            type -= 1_000_000
        }
        geometryType = type
        return type
    }

    public mutating func readCount() throws -> Int {
        let count = Int(try readUInt32())
        guard count <= (bytes.count - offset) / 4 else { throw GeometryDecodingError.truncated }
        return count
    }

    public mutating func readCoordinate() throws -> Coordinate {
        let longitude = try readDouble()
        let latitude = try readDouble()
        return Coordinate(latitude: latitude, longitude: longitude)
    }

    public mutating func readElevation() throws -> Double {
        try readDouble()
    }

    public mutating func readCoordinates() throws -> [Coordinate] {
        let count = try readCount()
        guard isCompressed else {
            return try (0..<count).map { _ in try readCoordinate() }
        }
        var coordinates: [Coordinate] = []
        coordinates.reserveCapacity(count)
        for index in 0..<count {
            if index == 0 || index == count - 1 {
                coordinates.append(try readCoordinate())
            } else {
                let previous = coordinates[index - 1]
                let longitude = previous.longitude + Double(try readFloat())
                let latitude = previous.latitude + Double(try readFloat())
                coordinates.append(Coordinate(latitude: latitude, longitude: longitude))
            }
        }
        return coordinates
    }

    public mutating func readElevatedCoordinates() throws -> [ElevatedCoordinate] {
        let count = try readCount()
        guard isCompressed else {
            return try (0..<count).map { _ in
                ElevatedCoordinate(try readCoordinate(), elevation: try readDouble())
            }
        }
        var positions: [ElevatedCoordinate] = []
        positions.reserveCapacity(count)
        for index in 0..<count {
            if index == 0 || index == count - 1 {
                positions.append(ElevatedCoordinate(try readCoordinate(), elevation: try readDouble()))
            } else {
                let previous = positions[index - 1]
                let longitude = previous.coordinate.longitude + Double(try readFloat())
                let latitude = previous.coordinate.latitude + Double(try readFloat())
                let elevation = previous.elevation + Double(try readFloat())
                positions.append(ElevatedCoordinate(Coordinate(latitude: latitude, longitude: longitude), elevation: elevation))
            }
        }
        return positions
    }

    public mutating func readMeasuredCoordinate() throws -> MeasuredCoordinate {
        MeasuredCoordinate(try readCoordinate(), measure: try readDouble())
    }

    public mutating func readMeasuredCoordinates() throws -> [MeasuredCoordinate] {
        let count = try readCount()
        var positions: [MeasuredCoordinate] = []
        positions.reserveCapacity(count)
        for index in 0..<count {
            if !isCompressed || index == 0 || index == count - 1 {
                positions.append(try readMeasuredCoordinate())
            } else {
                // The measure is never compressed.
                let previous = positions[index - 1].coordinate
                let longitude = previous.longitude + Double(try readFloat())
                let latitude = previous.latitude + Double(try readFloat())
                positions.append(
                    MeasuredCoordinate(Coordinate(latitude: latitude, longitude: longitude), measure: try readDouble())
                )
            }
        }
        return positions
    }

    public mutating func readElevatedMeasuredCoordinate() throws -> ElevatedMeasuredCoordinate {
        ElevatedMeasuredCoordinate(try readCoordinate(), elevation: try readDouble(), measure: try readDouble())
    }

    public mutating func readElevatedMeasuredCoordinates() throws -> [ElevatedMeasuredCoordinate] {
        let count = try readCount()
        var positions: [ElevatedMeasuredCoordinate] = []
        positions.reserveCapacity(count)
        for index in 0..<count {
            if !isCompressed || index == 0 || index == count - 1 {
                positions.append(try readElevatedMeasuredCoordinate())
            } else {
                // The measure is never compressed.
                let previous = positions[index - 1]
                let longitude = previous.coordinate.longitude + Double(try readFloat())
                let latitude = previous.coordinate.latitude + Double(try readFloat())
                let elevation = previous.elevation + Double(try readFloat())
                positions.append(
                    ElevatedMeasuredCoordinate(
                        Coordinate(latitude: latitude, longitude: longitude),
                        elevation: elevation,
                        measure: try readDouble()
                    )
                )
            }
        }
        return positions
    }

    private mutating func expect(_ marker: UInt8) throws {
        let byte = try readByte()
        guard byte == marker else { throw GeometryDecodingError.unexpectedMarker(byte) }
    }

    private mutating func readByteOrder(_ order: UInt8) throws {
        switch order {
        case 0: isLittleEndian = false
        case 1: isLittleEndian = true
        default: throw GeometryDecodingError.unknownByteOrder(order)
        }
    }

    private mutating func readByte() throws -> UInt8 {
        guard offset < bytes.count else { throw GeometryDecodingError.truncated }
        defer { offset += 1 }
        return bytes[offset]
    }

    private mutating func readUInt32() throws -> UInt32 {
        let raw = try read(UInt32.self)
        return isLittleEndian ? UInt32(littleEndian: raw) : UInt32(bigEndian: raw)
    }

    private mutating func readFloat() throws -> Float {
        let raw = try read(UInt32.self)
        return Float(bitPattern: isLittleEndian ? UInt32(littleEndian: raw) : UInt32(bigEndian: raw))
    }

    private mutating func readDouble() throws -> Double {
        let raw = try read(UInt64.self)
        return Double(bitPattern: isLittleEndian ? UInt64(littleEndian: raw) : UInt64(bigEndian: raw))
    }

    private mutating func read<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        let size = MemoryLayout<T>.size
        guard offset + size <= bytes.count else { throw GeometryDecodingError.truncated }
        defer { offset += size }
        return bytes[offset..<offset + size].withUnsafeBytes { $0.loadUnaligned(as: T.self) }
    }
}
