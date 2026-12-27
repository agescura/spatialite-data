import MapKit
import SpatiaLiteQueries
import SwiftUI

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension View {
    /// Does something when a value of the map changes, as `onScrollGeometryChange` does for a scroll view.
    ///
    /// The map moves many times each second, but the action only runs if the value is another one. So choose a value that
    /// changes little, and the view will not update with every movement:
    ///
    /// ```swift
    /// Map { … }
    ///     .onMapCameraChange(for: Bool.self) { context in
    ///         context.region.span.latitudeDelta < 0.02
    ///     } action: { isClose in
    ///         showsNames = isClose
    ///     }
    /// ```
    ///
    /// With the frequency `.onEnd`, it only looks at the value when the map stops. For an `MKMapView`, use a
    /// `MapViewChange`.
    public func onMapCameraChange<Value: Equatable>(
        for type: Value.Type,
        frequency: MapCameraUpdateFrequency = .continuous,
        of transform: @escaping (MapCameraUpdateContext) -> Value,
        action: @escaping (_ newValue: Value) -> Void
    ) -> some View {
        modifier(CameraChange(frequency: frequency, transform: transform, action: action))
    }

    /// Loads what a map shows, each time that it stops in another place:
    ///
    /// ```swift
    /// Map { … }
    ///     .onSearchFrameChange { frame in
    ///         await load(Fountain.where { $0.location.spatialIndexIntersects(frame) })
    ///     }
    /// ```
    ///
    /// If the map moves again before the action ends, its task is cancelled. The view does not need a `@State` for the frame,
    /// so it does not update when the map moves, but only when it has other rows.
    public func onSearchFrameChange(
        perform action: @escaping @MainActor (_ frame: SearchFrame) async -> Void
    ) -> some View {
        modifier(SearchFrameChange(action: action))
    }
}

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
private struct CameraChange<Value: Equatable>: ViewModifier {
    let frequency: MapCameraUpdateFrequency
    let transform: (MapCameraUpdateContext) -> Value
    let action: (Value) -> Void
    @State private var last = LastValue<Value>()

    func body(content: Content) -> some View {
        content.onMapCameraChange(frequency: frequency) { context in
            let value = transform(context)
            if last.changes(to: value) { action(value) }
        }
    }
}

// The frame is in the state of the modifier, so only the modifier updates, and not the view with the map.
@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
private struct SearchFrameChange: ViewModifier {
    let action: @MainActor (SearchFrame) async -> Void
    @State private var frame: SearchFrame?

    func body(content: Content) -> some View {
        content
            .onMapCameraChange { frame = .region($0.region) }
            .task(id: frame) {
                if let frame { await action(frame) }
            }
    }
}

/// It is a class, so a new value does not update any view.
private final class LastValue<Value: Equatable> {
    private var value: Value?

    func changes(to newValue: Value) -> Bool {
        guard value != newValue else { return false }
        value = newValue
        return true
    }
}

#if !os(watchOS)
    /// Does something when a value of an `MKMapView` changes. It is the `onMapCameraChange(for:of:action:)` of SwiftUI for the
    /// delegate of UIKit or AppKit:
    ///
    /// ```swift
    /// private lazy var closeness = MapViewChange { mapView in
    ///     mapView.region.span.latitudeDelta < 0.02
    /// } action: { [weak self] isClose in
    ///     self?.showsNames = isClose
    /// }
    ///
    /// func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
    ///     closeness.update(mapView)
    /// }
    /// ```
    ///
    /// The delegate calls `mapViewDidChangeVisibleRegion(_:)` many times each second, but the action only runs if the value is
    /// another one. To look at it only when the map stops, call `update(_:)` in `mapView(_:regionDidChangeAnimated:)`.
    @MainActor
    public final class MapViewChange<Value: Equatable> {
        private let transform: (MKMapView) -> Value
        private let action: (Value) -> Void
        private let last = LastValue<Value>()

        /// The value of the map, and what to do when it is another one.
        public init(of transform: @escaping (MKMapView) -> Value, action: @escaping (_ newValue: Value) -> Void) {
            self.transform = transform
            self.action = action
        }

        /// Looks at the value of the map. The first time, the action always runs.
        public func update(_ mapView: MKMapView) {
            let value = transform(mapView)
            if last.changes(to: value) { action(value) }
        }
    }
#endif
