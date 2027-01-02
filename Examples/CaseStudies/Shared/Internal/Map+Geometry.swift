import MapKit
import SwiftUI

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

extension MapInteractionModes {
    /// The remote of an Apple TV and the crown of an Apple Watch move the form, so the map stays where it is.
    static var ofThisDevice: MapInteractionModes {
        #if os(tvOS) || os(watchOS)
            []
        #else
            .all
        #endif
    }
}

extension View {
    /// A map that takes all the width of its row in a form.
    func mapRow(height: CGFloat = .mapHeight) -> some View {
        frame(height: height)
            .listRowInsets(EdgeInsets())
    }
}
