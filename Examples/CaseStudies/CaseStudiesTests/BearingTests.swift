import SpatiaLiteQueries
import Testing

@testable import CaseStudies

struct BearingTests {
    private let catalunya = Coordinate(latitude: 41.3870, longitude: 2.1700)

    @Test(arguments: [
        (Coordinate(latitude: 41.3970, longitude: 2.1700), 0.0),
        (Coordinate(latitude: 41.3870, longitude: 2.1800), 90.0),
        (Coordinate(latitude: 41.3770, longitude: 2.1700), 180.0),
        (Coordinate(latitude: 41.3870, longitude: 2.1600), 270.0),
    ])
    func findsTheFourDirections(coordinate: Coordinate, degrees: Double) {
        #expect(abs(catalunya.bearing(to: coordinate) - degrees) < 0.01)
    }

    // 1,844 m to the north and 368 m to the east: atan(368 / 1844) = 11.3°
    @Test func findsTheDirectionOfTheSagradaFamilia() {
        let sagradaFamilia = Coordinate(latitude: 41.4036, longitude: 2.1744)
        #expect(abs(catalunya.bearing(to: sagradaFamilia) - 11.3) < 0.1)
        #expect(abs(sagradaFamilia.bearing(to: catalunya) - 191.3) < 0.1)
    }

    @Test(arguments: [
        (10.0, 350.0, 370.0),
        (350.0, 10.0, -10.0),
        (90.0, 80.0, 90.0),
        (5.0, 725.0, 725.0),
        (-30.0, 720.0, 690.0),
    ])
    func turnsTheShortWay(degrees: Double, previous: Double, expected: Double) {
        #expect(degrees.closestTurn(to: previous) == expected)
    }
}
