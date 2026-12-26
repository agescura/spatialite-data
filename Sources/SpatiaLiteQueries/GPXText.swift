import Foundation

extension NamedGeometry {
    /// A GPX file with the geometries, for a watch or a web of routes. `fromGPX(_:)` reads it back.
    ///
    /// Each point is a place, and the lines of a geometry are the parts of one track. The measures of a `MultiLineStringM` or
    /// a `MultiLineStringZM` are the times, in seconds since 1970. GPX has no areas, so they are left out.
    ///
    /// - Parameters:
    ///   - geometries: The places and the tracks, in their order.
    ///   - creator: The name of the app, which the file has to say.
    ///   - precision: The number of decimals: with 6, it is some 10 centimeters.
    public static func gpx(_ geometries: [Self], creator: String = "SpatiaLiteData", precision: Int = 6) -> String {
        var writer = GPXWriter(precision: precision)
        writer.write(#"<?xml version="1.0" encoding="UTF-8"?>\#n<gpx version="1.1" creator=""#)
        writer.write(escaping: creator)
        writer.write(#"" xmlns="http://www.topografix.com/GPX/1/1">"#)
        let features = geometries.map { (names: $0, members: Shape._members(of: $0.geometry)) }
        // The file has to have all its places before the first track.
        for (names, members) in features {
            for member in members {
                guard let place = member.elevatedPositions(ofLines: false)?.first else { continue }
                writer.write(place, time: nil, as: "wpt") { $0.write(name: names.name, description: names.description) }
            }
        }
        for (names, members) in features {
            let lines = members.compactMap { member in member.elevatedPositions(ofLines: true).map { ($0, member.times) } }
            guard !lines.isEmpty else { continue }
            writer.write("\n<trk>")
            writer.write(name: names.name, description: names.description)
            for (positions, times) in lines {
                writer.write("<trkseg>")
                for (index, position) in positions.enumerated() {
                    writer.write(position, time: times.indices.contains(index) ? times[index] : nil, as: "trkpt")
                }
                writer.write("\n</trkseg>")
            }
            writer.write("</trk>")
        }
        writer.write("\n</gpx>\n")
        return String(decoding: writer.bytes, as: UTF8.self)
    }
}

extension _FileMember {
    fileprivate func elevatedPositions(ofLines isLine: Bool) -> [(Coordinate, elevation: Double?)]? {
        switch member {
        case .point(let point) where !isLine: [(point, nil)]
        case .pointZ(let point) where !isLine: [(point.coordinate, point.elevation)]
        case .lineString(let line) where isLine: line.map { ($0, nil) }
        case .lineStringZ(let line) where isLine: line.map { ($0.coordinate, $0.elevation) }
        case .point, .pointZ, .lineString, .lineStringZ, .polygon, .polygonZ: nil
        }
    }
}

// The bytes are written one after the other, because a track can have thousands of positions.
private struct GPXWriter {
    let precision: Int
    private(set) var bytes: [UInt8] = []

    init(precision: Int) {
        self.precision = precision
    }

    mutating func write(_ text: String) {
        bytes += text.utf8
    }

    mutating func write(escaping text: String) {
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": write("&amp;")
            case "<": write("&lt;")
            case ">": write("&gt;")
            case "\"": write("&quot;")
            case "\t", "\n", "\r": write("&#\(scalar.value);")
            // XML cannot have the other control characters in any way.
            case "\0"..<" ", "\u{FFFE}", "\u{FFFF}": break
            default: bytes += UTF8.encode(scalar).map(Array.init) ?? []
            }
        }
    }

    mutating func write(name: String?, description: String?) {
        for (element, text) in [("name", name), ("desc", description)] {
            guard let text else { continue }
            write("<\(element)>")
            write(escaping: text)
            write("</\(element)>")
        }
    }

    // Inside a position, the elevation goes before the time, and the time before the name.
    mutating func write(
        _ position: (coordinate: Coordinate, elevation: Double?), time: Double?, as element: String,
        names: (inout Self) -> Void = { _ in }
    ) {
        write("\n<\(element) lat=\"")
        bytes.append(position.coordinate.latitude, precision: precision)
        write("\" lon=\"")
        bytes.append(position.coordinate.longitude, precision: precision)
        write("\">")
        if let elevation = position.elevation {
            write("<ele>")
            bytes.append(elevation, precision: precision)
            write("</ele>")
        }
        if let time = time.flatMap(timeText) { write("<time>\(time)</time>") }
        names(&self)
        write("</\(element)>")
    }
}

/// The time as `2026-12-26T10:30:00.5Z`, with the milliseconds that it has. It is `nil` before the year 0 and after the 9999,
/// because the measure is another thing. It does the opposite of what reads the times, and it is not a formatter of Foundation
/// for the same reason.
private func timeText(_ secondsSince1970: Double) -> String? {
    guard -62_167_219_200..<253_402_300_799 ~= secondsSince1970 else { return nil }
    let milliseconds = Int((secondsSince1970 * 1_000).rounded())
    let days = Int((Double(milliseconds) / 86_400_000).rounded(.down))
    let rest = milliseconds - days * 86_400_000
    // The years start in March, so the day of a leap year is the last one. 719,468 days before 1970 is the March of the year 0.
    let day = days + 719_468
    let era = Int((Double(day) / 146_097).rounded(.down))
    let dayOfEra = day - era * 146_097
    let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
    let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
    let shifted = (5 * dayOfYear + 2) / 153
    let month = shifted < 10 ? shifted + 3 : shifted - 9
    let year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
    func padded(_ number: Int, _ length: Int) -> String {
        let digits = String(number)
        return String(repeating: "0", count: max(length - digits.count, 0)) + digits
    }
    var fraction = rest % 1_000 == 0 ? "" : "." + padded(rest % 1_000, 3)
    while fraction.hasSuffix("0") { fraction.removeLast() }
    return """
        \(padded(year, 4))-\(padded(month, 2))-\(padded(dayOfYear - (153 * shifted + 2) / 5 + 1, 2))T\
        \(padded(rest / 3_600_000, 2)):\(padded(rest / 60_000 % 60, 2)):\(padded(rest / 1_000 % 60, 2))\(fraction)Z
        """
}
