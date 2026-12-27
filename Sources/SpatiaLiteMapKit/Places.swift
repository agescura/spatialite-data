import MapKit
import SpatiaLiteQueries
import SwiftUI

/// What is in one place of a map: the geometry of a point, or a coordinate.
public protocol MapPlace {
    var _mapCoordinate: CLLocationCoordinate2D { get }
}

extension SpatialGeometry: MapPlace where Shape: SinglePoint, Reference == WGS84 {
    public var _mapCoordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(self) }
}

extension Coordinate: MapPlace {
    public var _mapCoordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(self) }
}

extension ElevatedCoordinate: MapPlace {
    public var _mapCoordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(coordinate) }
}

extension MeasuredCoordinate: MapPlace {
    public var _mapCoordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(coordinate) }
}

extension ElevatedMeasuredCoordinate: MapPlace {
    public var _mapCoordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(coordinate) }
}

// A title that is written in the code has to be a LocalizedStringKey, or it would lose its translation. The String is
// disfavored for that, as in the Marker of MapKit. Its Annotation does not do it, and there the title is not translated.

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension Marker where Label == Text {
    /// A marker on a SwiftUI map, in a point or a coordinate. The title is a key to translate.
    public init(_ titleKey: LocalizedStringKey, coordinate: some MapPlace) {
        self.init(titleKey, coordinate: coordinate._mapCoordinate)
    }

    /// A marker on a SwiftUI map, in a point or a coordinate.
    @_disfavoredOverload
    public init(_ title: some StringProtocol, coordinate: some MapPlace) {
        self.init(title, coordinate: coordinate._mapCoordinate)
    }
}

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension Marker where Label == SwiftUI.Label<Text, Image> {
    /// A marker with a symbol on a SwiftUI map, in a point or a coordinate. The title is a key to translate.
    public init(_ titleKey: LocalizedStringKey, systemImage: String, coordinate: some MapPlace) {
        self.init(titleKey, systemImage: systemImage, coordinate: coordinate._mapCoordinate)
    }

    /// A marker with a symbol on a SwiftUI map, in a point or a coordinate.
    @_disfavoredOverload
    public init(_ title: some StringProtocol, systemImage: String, coordinate: some MapPlace) {
        self.init(title, systemImage: systemImage, coordinate: coordinate._mapCoordinate)
    }
}

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension Annotation where Label == Text {
    /// A view on a SwiftUI map, in a point or a coordinate. The title is a key to translate.
    public init(
        _ titleKey: LocalizedStringKey,
        coordinate: some MapPlace,
        anchor: UnitPoint = .center,
        @ViewBuilder content: () -> Content
    ) {
        self.init(titleKey, coordinate: coordinate._mapCoordinate, anchor: anchor, content: content)
    }

    /// A view on a SwiftUI map, in a point or a coordinate.
    @_disfavoredOverload
    public init(
        _ title: some StringProtocol,
        coordinate: some MapPlace,
        anchor: UnitPoint = .center,
        @ViewBuilder content: () -> Content
    ) {
        self.init(title, coordinate: coordinate._mapCoordinate, anchor: anchor, content: content)
    }
}

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension MapCircle {
    /// A circle on a SwiftUI map around a point or a coordinate, for example the places that a search finds.
    public init(center: some MapPlace, radius meters: Double) {
        self.init(center: center._mapCoordinate, radius: meters)
    }
}

extension MKPointAnnotation {
    /// A point or a coordinate for an `MKMapView`.
    public convenience init(_ place: some MapPlace, title: String? = nil, subtitle: String? = nil) {
        self.init(coordinate: place._mapCoordinate, title: title, subtitle: subtitle)
    }
}

extension MKCircle {
    /// A circle for an `MKMapView` around a point or a coordinate, for example the places that a search finds.
    public convenience init(center: some MapPlace, radius meters: Double) {
        self.init(center: center._mapCoordinate, radius: meters)
    }
}
