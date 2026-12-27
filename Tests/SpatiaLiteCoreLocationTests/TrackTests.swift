import CoreLocation
import SpatiaLiteCoreLocation
import SpatiaLiteQueries
import Testing

struct TrackTests {
    // The second one has no elevation, and the third one is not a position.
    private let walk: [CLLocation] = [
        .sample(latitude: 41.1, altitude: 10, seconds: 100),
        .sample(latitude: 41.2, altitude: 0, verticalAccuracy: -1, seconds: 200),
        .sample(latitude: 41.3, altitude: 30, accuracy: -1, seconds: 300),
        .sample(latitude: 41.4, altitude: 40, accuracy: 0, seconds: 400),
    ]

    @Test func aLineLeavesOutWhatIsNotAPosition() {
        let line = Geometry<LineString>(locations: walk)
        #expect(line.coordinates.map(\.latitude) == [41.1, 41.2, 41.4])
        #expect(line.coordinates.map(\.longitude) == [2.17, 2.17, 2.17])
        let timed = Geometry<LineStringM>(locations: walk)
        #expect(timed.coordinates.map(\.coordinate) == line.coordinates)
        #expect(timed.coordinates.map(\.measure) == [100, 200, 400])
    }

    @Test func aLineWithElevationLeavesOutWhatHasNone() {
        let line = Geometry<LineStringZ>(locations: walk)
        #expect(line.coordinates.map(\.coordinate.latitude) == [41.1, 41.4])
        #expect(line.coordinates.map(\.elevation) == [10, 40])
        let timed = Geometry<LineStringZM>(locations: walk)
        #expect(timed.coordinates.map { ElevatedCoordinate($0.coordinate, elevation: $0.elevation) } == line.coordinates)
        #expect(timed.coordinates.map(\.measure) == [100, 400])
    }

    @Test func aTrackHasTheParts() {
        let parts = [walk, [.sample(latitude: 41.5, seconds: 500), .sample(latitude: 41.6, seconds: 600)]]
        let track = Geometry<MultiLineString>(locations: parts)
        #expect(track.parts == parts.map { Geometry<LineString>(locations: $0) })
        #expect(Geometry<MultiLineStringZ>(locations: parts).parts == parts.map { Geometry<LineStringZ>(locations: $0) })
        #expect(Geometry<MultiLineStringM>(locations: parts).parts == parts.map { Geometry<LineStringM>(locations: $0) })
        #expect(Geometry<MultiLineStringZM>(locations: parts).parts == parts.map { Geometry<LineStringZM>(locations: $0) })
        #expect(track.coordinates.map(\.count) == [3, 2])
    }

    // Somebody can pause just after the start. The database does not take a line with one point.
    @Test func aPartThatIsNotALineIsLeftOut() {
        let start: [CLLocation] = [.sample(latitude: 41.5, seconds: 500)]
        // It has two positions, but only one of them with elevation.
        let end = Array(walk[...1])
        #expect(Geometry<MultiLineString>(locations: [[], walk, start, end]).coordinates.map(\.count) == [3, 2])
        #expect(Geometry<MultiLineStringM>(locations: [[], walk, start, end]).coordinates.map(\.count) == [3, 2])
        #expect(Geometry<MultiLineStringZ>(locations: [[], walk, start, end]).coordinates.map(\.count) == [2])
        #expect(Geometry<MultiLineStringZM>(locations: [[], walk, start, end]).coordinates.map(\.count) == [2])
    }

    @Test func aTrackGoesBackToCoreLocation() throws {
        let hike = Geometry<LineStringZM>(locations: walk)
        #expect(Geometry<LineStringZM>(locations: hike.locations) == hike)
        let first = try #require(hike.locations.first)
        #expect(Coordinate(first) == Coordinate(latitude: 41.1, longitude: 2.17))
        #expect(first.altitude == 10)
        #expect(first.timestamp == Date(timeIntervalSince1970: 100))
        #expect(first.horizontalAccuracy == 0)
        #expect(first.verticalAccuracy == 1)
    }

    @Test func aTrackWithoutElevationDoesNotInventOne() {
        let ride = Geometry<LineStringM>(locations: walk)
        #expect(Geometry<LineStringM>(locations: ride.locations) == ride)
        #expect(ride.locations.allSatisfy { ElevatedCoordinate($0) == nil })
    }

    @Test func noLocationsAreAnEmptyGeometry() {
        #expect(Geometry<LineString>(locations: []).coordinates.isEmpty)
        #expect(Geometry<MultiLineStringZM>(locations: []).coordinates.isEmpty)
        #expect(Geometry<LineString>([]).coordinates.isEmpty)
    }

    // An app of UIKit has the locations in the delegate of the manager, and not in an AsyncSequence.
    @MainActor @Test func aDelegateRecordsATrackWithPauses() {
        let recorder = Recorder()
        let manager = CLLocationManager()
        recorder.locationManager(manager, didUpdateLocations: Array(walk[...1]))
        recorder.locationManager(manager, didUpdateLocations: Array(walk[2...]))
        recorder.pause()
        recorder.locationManager(manager, didUpdateLocations: [.sample(seconds: 500), .sample(seconds: 600)])
        #expect(recorder.track.coordinates.map { $0.map(\.measure) } == [[100, 400], [500, 600]])
    }
}

@MainActor private final class Recorder: NSObject, @MainActor CLLocationManagerDelegate {
    private var parts: [[CLLocation]] = [[]]

    var track: Geometry<MultiLineStringZM> {
        Geometry(locations: parts)
    }

    func pause() {
        parts.append([])
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        parts[parts.count - 1] += locations
    }
}
