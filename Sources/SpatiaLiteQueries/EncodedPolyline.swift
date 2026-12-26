import Foundation

extension SpatialGeometry where Shape == LineString, Reference == WGS84 {
    /// Reads a line in the format that the services of routes give, as Google, OSRM or Valhalla. It is `nil` if the text is not
    /// right, or if it has another precision and the line goes out of the world.
    ///
    /// - Parameters:
    ///   - text: The text of the service, without the escapes of JSON.
    ///   - precision: The number of decimals: 5 for Google and the `polyline` of OSRM, and 6 for Valhalla and its `polyline6`.
    public init?(encodedPolyline text: String, precision: Int = 5) {
        let factor = pow(10, Double(precision))
        var numbers: [Int] = []
        var (number, shift) = (0, 0)
        for byte in text.utf8 {
            // Each character has 5 bits, and one more that says if the number goes on. A number has 7 characters at most.
            guard 63..<127 ~= byte, shift < 60 else { return nil }
            let bits = Int(byte) - 63
            number |= (bits & 31) << shift
            shift += 5
            guard bits < 32 else { continue }
            numbers.append(number & 1 == 1 ? ~(number >> 1) : number >> 1)
            (number, shift) = (0, 0)
        }
        guard shift == 0, numbers.count.isMultiple(of: 2) else { return nil }

        var coordinates: [Coordinate] = []
        var (latitude, longitude) = (0, 0)
        for index in stride(from: 0, to: numbers.count, by: 2) {
            // The text comes from outside, so a number that is too big must not stop the app.
            latitude &+= numbers[index]
            longitude &+= numbers[index + 1]
            let coordinate = Coordinate(latitude: Double(latitude) / factor, longitude: Double(longitude) / factor)
            guard coordinate.latitude.magnitude <= 90, coordinate.longitude.magnitude <= 360 else { return nil }
            coordinates.append(coordinate)
        }
        self.init(coordinates)
    }

    /// The line in the format that the services of routes take, as Google, OSRM or Valhalla.
    ///
    /// - Parameter precision: The number of decimals: 5 for Google and the `polyline` of OSRM, and 6 for Valhalla and its
    ///   `polyline6`.
    public func encodedPolyline(precision: Int = 5) -> String {
        let factor = pow(10, Double(precision))
        var bytes: [UInt8] = []
        var (latitude, longitude) = (0, 0)
        for coordinate in coordinates {
            guard
                let nextLatitude = Int(exactly: (coordinate.latitude * factor).rounded()),
                let nextLongitude = Int(exactly: (coordinate.longitude * factor).rounded())
            else { continue }
            for change in [nextLatitude &- latitude, nextLongitude &- longitude] {
                // The sign is the last bit.
                var rest = UInt(bitPattern: change < 0 ? ~(change << 1) : change << 1)
                while rest >= 32 {
                    bytes.append(UInt8(rest & 31 | 32) + 63)
                    rest >>= 5
                }
                bytes.append(UInt8(rest) + 63)
            }
            (latitude, longitude) = (nextLatitude, nextLongitude)
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
