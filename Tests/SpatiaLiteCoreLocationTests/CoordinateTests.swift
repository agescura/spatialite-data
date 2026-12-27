import CoreLocation
import SpatiaLiteCoreLocation
import SpatiaLiteQueries
import Testing

struct CoordinateTests {
    private let barcelona = Coordinate(latitude: 41.387, longitude: 2.17)

    @Test func aCoordinateGoesToCoreLocationAndBack() {
        let coordinate = CLLocationCoordinate2D(barcelona)
        #expect(coordinate.latitude == 41.387)
        #expect(coordinate.longitude == 2.17)
        #expect(Coordinate(coordinate) == barcelona)
        #expect(Coordinate(CLLocationCoordinate2D(Geometry<Point>(barcelona))) == barcelona)
        let peak = ElevatedMeasuredCoordinate(barcelona, elevation: 512, measure: 1_000)
        #expect(Coordinate(CLLocationCoordinate2D(Geometry<PointZM>(peak))) == barcelona)
    }

    @Test func aPointIsWhereTheDeviceWas() {
        let location = CLLocation.sample()
        #expect(Coordinate(location) == barcelona)
        #expect(Geometry<Point>(location).coordinates == barcelona)
        #expect(Geometry<Point>(location.coordinate).coordinates == barcelona)
    }

    // CLLocationCoordinate2D and CLLocation have the same initializer, so this could be ambiguous.
    @Test func aCoordinateCanBeWrittenWithoutItsName() {
        #expect(Geometry<Point>(.init(latitude: 41.387, longitude: 2.17)).coordinates == barcelona)
    }

    @Test func theLocationOfACoordinateHasNoElevation() {
        for location in [CLLocation(barcelona), CLLocation(Geometry<Point>(barcelona))] {
            #expect(Coordinate(location) == barcelona)
            #expect(location.horizontalAccuracy >= 0)
            #expect(ElevatedCoordinate(location) == nil)
            #expect(ElevatedMeasuredCoordinate(location) == nil)
        }
    }

    @Test func aPositionHasTheElevationAndTheTime() {
        let location = CLLocation.sample(altitude: -3.5, seconds: 1_000.25)
        #expect(ElevatedCoordinate(location) == ElevatedCoordinate(barcelona, elevation: -3.5))
        #expect(MeasuredCoordinate(location) == MeasuredCoordinate(barcelona, measure: 1_000.25))
        #expect(
            ElevatedMeasuredCoordinate(location)
                == ElevatedMeasuredCoordinate(barcelona, elevation: -3.5, measure: 1_000.25)
        )
    }

    @Test(arguments: [0, -1])
    func anElevationThatIsNotValidIsNotZero(verticalAccuracy: Double) {
        let location = CLLocation.sample(altitude: 0, verticalAccuracy: verticalAccuracy, seconds: 1_000)
        #expect(ElevatedCoordinate(location) == nil)
        #expect(ElevatedMeasuredCoordinate(location) == nil)
        #expect(MeasuredCoordinate(location) == MeasuredCoordinate(barcelona, measure: 1_000))
    }
}

extension CLLocation {
    static func sample(
        latitude: Double = 41.387,
        altitude: Double = 10,
        accuracy: Double = 5,
        verticalAccuracy: Double = 3,
        seconds: Double = 0
    ) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: 2.17),
            altitude: altitude,
            horizontalAccuracy: accuracy,
            verticalAccuracy: verticalAccuracy,
            timestamp: Date(timeIntervalSince1970: seconds)
        )
    }
}
