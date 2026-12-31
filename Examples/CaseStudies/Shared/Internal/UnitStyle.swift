import Foundation

/// A number with its unit, as "1,234 m". The numbers of the database are always in meters or in minutes, so it does not
/// convert them to the units of each country, as a `Measurement` does.
nonisolated struct UnitStyle: FormatStyle {
    var unit: String
    var decimals: ClosedRange<Int> = 0...0
    /// How many of what the database gives there are in one unit.
    var size = 1.0

    func format(_ value: Double) -> String {
        "\((value / size).formatted(.number.precision(.fractionLength(decimals)))) \(unit)"
    }

    func decimals(_ decimals: ClosedRange<Int>) -> UnitStyle {
        UnitStyle(unit: unit, decimals: decimals, size: size)
    }
}

nonisolated extension FormatStyle where Self == UnitStyle {
    static var meters: UnitStyle { UnitStyle(unit: "m") }
    static var kilometers: UnitStyle { UnitStyle(unit: "km", decimals: 1...1, size: 1_000) }
    static var squareMeters: UnitStyle { UnitStyle(unit: "m²") }
    static var hectares: UnitStyle { UnitStyle(unit: "ha", decimals: 1...1, size: 10_000) }
    static var minutes: UnitStyle { UnitStyle(unit: "min", decimals: 0...1) }
}
