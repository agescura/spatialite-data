import Testing

@testable import CaseStudies

struct BearingTests {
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
