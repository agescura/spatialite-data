import CoreLocation
import Dependencies
import Foundation
import SpatiaLiteQueries

nonisolated struct Position: Equatable, Sendable {
    var coordinate: Coordinate
    var accuracy = 5.0
    var altitude = 0.0
}

struct LocationClient: Sendable {
    /// The positions of the device. The first call asks for permission. In the background they only
    /// keep coming if the argument is `true`.
    var positions: @Sendable (_ inBackground: Bool) -> AsyncThrowingStream<Position, any Error>
}

enum LocationError: Error {
    case denied
}

extension LocationClient: DependencyKey {
    static var liveValue: LocationClient {
        LocationClient { inBackground in
            AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        #if !os(macOS)
                            let session = CLServiceSession(authorization: .whenInUse)
                            defer { session.invalidate() }
                        #endif
                        #if os(iOS) || os(watchOS)
                            let background = inBackground ? CLBackgroundActivitySession() : nil
                            defer { background?.invalidate() }
                        #endif

                        for try await update in CLLocationUpdate.liveUpdates(.fitness) {
                            if update.authorizationDenied || update.authorizationRestricted {
                                throw LocationError.denied
                            }
                            if let location = update.location {
                                continuation.yield(Position(location))
                            }
                        }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
    }

    static var previewValue: LocationClient {
        .simulated(.walk)
    }

    static var testValue: LocationClient {
        LocationClient { _ in AsyncThrowingStream { $0.finish() } }
    }
}

extension LocationClient {
    /// Somebody who walks along the coordinates, to try a case study without leaving home.
    static func simulated(_ coordinates: [Coordinate]) -> LocationClient {
        simulated(coordinates.map { Position(coordinate: $0) })
    }

    static func simulated(_ positions: [Position]) -> LocationClient {
        LocationClient { _ in
            AsyncThrowingStream { continuation in
                @Dependency(\.continuousClock) var clock
                let task = Task {
                    for position in positions {
                        continuation.yield(position)
                        try await clock.sleep(for: .milliseconds(500))
                    }
                    continuation.finish()
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
    }
}

extension [Coordinate] {
    /// From Plaça de Catalunya to the sea, with a position every few meters.
    static var walk: [Coordinate] {
        [
            Coordinate(latitude: 41.3870, longitude: 2.1700),
            Coordinate(latitude: 41.3806, longitude: 2.1735),
            Coordinate(latitude: 41.3758, longitude: 2.1777),
            Coordinate(latitude: 41.3817, longitude: 2.1853),
        ]
        .divided(into: 40)
    }

    /// Every part of the line, divided into smaller parts.
    func divided(into count: Int) -> [Coordinate] {
        guard let last else { return [] }
        return zip(self, dropFirst()).flatMap { start, end in
            (0..<count).map { step in
                let fraction = Double(step) / Double(count)
                return Coordinate(
                    latitude: start.latitude + (end.latitude - start.latitude) * fraction,
                    longitude: start.longitude + (end.longitude - start.longitude) * fraction
                )
            }
        } + [last]
    }

    /// The same walk, but in the middle somebody takes the wrong street, some 150 m away.
    var withDetour: [Coordinate] {
        let detour = (count * 2 / 5)..<(count * 3 / 5)
        return enumerated().map { index, coordinate in
            guard detour.contains(index) else { return coordinate }
            return Coordinate(
                latitude: coordinate.latitude + 0.0012,
                longitude: coordinate.longitude + 0.0012
            )
        }
    }
}

extension Position {
    nonisolated fileprivate init(_ location: CLLocation) {
        self.init(
            coordinate: Coordinate(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude
            ),
            accuracy: location.horizontalAccuracy,
            altitude: location.altitude
        )
    }
}
