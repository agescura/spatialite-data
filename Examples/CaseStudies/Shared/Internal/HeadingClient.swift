#if os(iOS) || os(watchOS)
    import CoreLocation
    import Dependencies

    struct HeadingClient: Sendable {
        /// The directions that the device points at, in degrees from the north. There are none on a
        /// device without a compass, such as the simulator.
        var headings: @MainActor @Sendable () -> AsyncStream<Double>
    }

    extension HeadingClient: DependencyKey {
        static var liveValue: HeadingClient {
            HeadingClient {
                AsyncStream { continuation in
                    guard CLLocationManager.headingAvailable() else {
                        continuation.finish()
                        return
                    }
                    let compass = Compass { continuation.yield($0) }
                    compass.start()
                    continuation.onTermination = { _ in
                        Task { @MainActor in compass.stop() }
                    }
                }
            }
        }

        static var previewValue: HeadingClient {
            HeadingClient { AsyncStream { $0.finish() } }
        }

        static var testValue: HeadingClient {
            previewValue
        }
    }

    private final class Compass: NSObject, CLLocationManagerDelegate {
        private let manager = CLLocationManager()
        private let headingChanged: (Double) -> Void

        init(headingChanged: @escaping (Double) -> Void) {
            self.headingChanged = headingChanged
        }

        func start() {
            manager.delegate = self
            manager.headingFilter = 2
            manager.startUpdatingHeading()
        }

        func stop() {
            manager.stopUpdatingHeading()
        }

        func locationManager(_ manager: CLLocationManager, didUpdateHeading heading: CLHeading) {
            guard heading.headingAccuracy >= 0 else { return }
            // The true north needs a position. Until there is one, the magnetic north is close enough.
            headingChanged(heading.trueHeading >= 0 ? heading.trueHeading : heading.magneticHeading)
        }
    }
#endif
