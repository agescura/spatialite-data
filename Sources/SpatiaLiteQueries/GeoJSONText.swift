import Foundation

enum GeoJSONText {
    /// If a text can be a `Feature` or a `FeatureCollection`. A geometry has no reason to have this word.
    static func canHaveFeatures(_ text: String) -> Bool {
        text.withCString { strstr($0, "\"Feature") != nil }
    }

    static func position(_ coordinate: Coordinate, precision: Int) -> String {
        text { $0.append(coordinate, precision: precision) }
    }

    static func position(_ position: ElevatedCoordinate, precision: Int) -> String {
        text { $0.append(position, precision: precision) }
    }

    static func positions(_ coordinates: [Coordinate], precision: Int) -> String {
        text { $0.append(coordinates) { $0.append($1, precision: precision) } }
    }

    static func positions(_ positions: [ElevatedCoordinate], precision: Int) -> String {
        text { $0.append(positions) { $0.append($1, precision: precision) } }
    }

    static func list<Element>(_ elements: [Element], _ transform: (Element) -> String) -> String {
        "[" + elements.map(transform).joined(separator: ",") + "]"
    }

    private static func text(_ write: (inout [UInt8]) -> Void) -> String {
        var bytes: [UInt8] = []
        write(&bytes)
        return String(decoding: bytes, as: UTF8.self)
    }
}

// A line can have thousands of positions, and most of the time went to `String(format:)` and to small strings.
extension [UInt8] {
    fileprivate mutating func append(_ coordinate: Coordinate, precision: Int) {
        append(UInt8(ascii: "["))
        append(coordinate.longitude, precision: precision)
        append(UInt8(ascii: ","))
        append(coordinate.latitude, precision: precision)
        append(UInt8(ascii: "]"))
    }

    fileprivate mutating func append(_ position: ElevatedCoordinate, precision: Int) {
        append(position.coordinate, precision: precision)
        self[count - 1] = UInt8(ascii: ",")
        append(position.elevation, precision: precision)
        append(UInt8(ascii: "]"))
    }

    fileprivate mutating func append<Position>(_ positions: [Position], _ write: (inout Self, Position) -> Void) {
        append(UInt8(ascii: "["))
        for (index, position) in positions.enumerated() {
            if index > 0 { append(UInt8(ascii: ",")) }
            write(&self, position)
        }
        append(UInt8(ascii: "]"))
    }

    fileprivate mutating func append(_ value: Double, precision: Int) {
        guard var digits = value.digits(precision: precision) else {
            self += printed(value, precision: precision).utf8
            return
        }
        if value < 0, digits > 0 { append(UInt8(ascii: "-")) }
        var decimals = precision
        while decimals > 0, digits % 10 == 0 {
            digits /= 10
            decimals -= 1
        }
        // The digits come out from the last to the first.
        let start = count
        while digits > 0 || count - start <= decimals {
            if decimals > 0, count - start == decimals { append(UInt8(ascii: ".")) }
            append(UInt8(ascii: "0") + UInt8(digits % 10))
            digits /= 10
        }
        self[start...].reverse()
    }
}

private func printed(_ value: Double, precision: Int) -> String {
    var text = String(format: "%.\(precision)f", value)
    if text.contains(".") {
        while text.hasSuffix("0") {
            text.removeLast()
        }
        if text.hasSuffix(".") {
            text.removeLast()
        }
    }
    return text == "-0" ? "0" : text
}

extension Double {
    /// The number without its sign and its point, rounded as `printf` does it: from the exact value, and to an even digit
    /// when it is in the middle. It is `nil` if the number is too big to calculate it like this.
    fileprivate func digits(precision: Int) -> UInt64? {
        guard powersOfTen.indices.contains(precision) else { return nil }
        let product = magnitude * powersOfTen[precision]
        guard product < 4_503_599_627_370_496 else { return nil }
        let rounded = product.rounded(.toNearestOrEven)
        // What the product lost decides when it looks like it is in the middle.
        let lost = (-product).addingProduct(magnitude, powersOfTen[precision])
        if product - rounded == 0.5, lost > 0 { return UInt64(rounded) + 1 }
        if product - rounded == -0.5, lost < 0 { return UInt64(rounded) - 1 }
        return UInt64(rounded)
    }
}

private let powersOfTen: [Double] = [1, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15]
