#if os(iOS) || os(watchOS)
    import CoreMotion
    import Dependencies

    struct AltimeterClient: Sendable {
        /// The elevations of the device, in meters above the sea. There are none on a device without
        /// an altimeter, such as the simulator.
        var elevations: @MainActor @Sendable () -> AsyncStream<Double>
    }

    extension AltimeterClient: DependencyKey {
        static var liveValue: AltimeterClient {
            AltimeterClient {
                AsyncStream { continuation in
                    guard CMAltimeter.isAbsoluteAltitudeAvailable() else {
                        continuation.finish()
                        return
                    }
                    let altimeter = CMAltimeter()
                    altimeter.startAbsoluteAltitudeUpdates(to: .main) { data, _ in
                        if let data {
                            continuation.yield(data.altitude)
                        }
                    }
                    continuation.onTermination = { _ in
                        altimeter.stopAbsoluteAltitudeUpdates()
                    }
                }
            }
        }

        static var previewValue: AltimeterClient {
            AltimeterClient { AsyncStream { $0.finish() } }
        }

        static var testValue: AltimeterClient {
            previewValue
        }
    }
#endif
