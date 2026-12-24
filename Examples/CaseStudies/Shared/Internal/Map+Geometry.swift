import MapKit

extension MKCoordinateRegion {
    static let barcelona = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 41.400, longitude: 2.168),
        span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
    )
}

extension CGFloat {
    static var mapHeight: CGFloat {
        #if os(tvOS)
            400
        #elseif os(watchOS)
            120
        #else
            300
        #endif
    }
}
