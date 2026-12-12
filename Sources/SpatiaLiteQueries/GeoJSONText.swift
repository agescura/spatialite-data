import Foundation

enum GeoJSONText {
    static func number(_ value: Double, precision: Int) -> String {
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

    static func position(_ coordinate: Coordinate, precision: Int) -> String {
        "[\(number(coordinate.longitude, precision: precision)),\(number(coordinate.latitude, precision: precision))]"
    }

    static func position(_ position: ElevatedCoordinate, precision: Int) -> String {
        "[\(number(position.coordinate.longitude, precision: precision)),\(number(position.coordinate.latitude, precision: precision)),\(number(position.elevation, precision: precision))]"
    }

    static func positions(_ positions: [ElevatedCoordinate], precision: Int) -> String {
        list(positions) { position($0, precision: precision) }
    }

    static func positions(_ coordinates: [Coordinate], precision: Int) -> String {
        list(coordinates) { position($0, precision: precision) }
    }

    static func list<Element>(_ elements: [Element], _ transform: (Element) -> String) -> String {
        "[" + elements.map(transform).joined(separator: ",") + "]"
    }
}
