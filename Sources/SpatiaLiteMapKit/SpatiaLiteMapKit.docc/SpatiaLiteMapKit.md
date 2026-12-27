# ``SpatiaLiteMapKit``

The geometries of a query on a map.

## Overview

A geometry can go straight to a map of SwiftUI, and to an `MKMapView` of UIKit or AppKit.

It has all of `SpatiaLiteCoreLocation`, so the coordinates and the locations of the device are also geometries.

### On a map of SwiftUI

``MapGeometry`` draws all the lines or the areas of a geometry. A `Marker`, an `Annotation` and a `MapCircle` take a point:

```swift
import MapKit
import SpatiaLiteMapKit

Map(initialPosition: .showing(covered)) {
    MapGeometry(covered) // it can be the optional that a union gives
        .foregroundStyle(.orange.opacity(0.2))
    ForEach(tracks) { track in
        MapGeometry(track.geometry)
            .stroke(.blue, lineWidth: 3)
    }
    ForEach(fountains) { fountain in
        Marker(fountain.name, coordinate: fountain.location)
    }
}
```

If all the rows have the same style, ``MapGeometries`` is faster than a `ForEach`, because the map only changes when a geometry
is another one:

```swift
MapGeometries(streets, geometry: \.path)
    .stroke(.gray, lineWidth: 1)
```

### When the map changes

A map moves many times each second. `onMapCameraChange(for:of:action:)` only runs its action when the value that you choose is
another one, and `onSearchFrameChange(perform:)` when the map stops in another place, so the view does not update with every
movement:

```swift
Map { … }
    .onMapCameraChange(for: Bool.self) { context in
        context.region.span.latitudeDelta < 0.05
    } action: { isClose in
        showsNames = isClose
    }
    .onSearchFrameChange { frame in
        await load(Fountain.where { $0.location.spatialIndexIntersects(frame) })
    }
```

For an `MKMapView`, the delegate gives the map to a ``MapViewChange``:

```swift
lazy var frame = MapViewChange { mapView in
    SearchFrame.region(mapView.region)
} action: { [weak self] frame in
    self?.load(frame)
}

func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
    frame.update(mapView)
}
```

### On an MKMapView

A geometry is only one overlay, although it has several lines or areas. All the rows of a query can also be only one:

```swift
mapView.addOverlay(MKMultiPolyline(track.geometry))
mapView.addOverlay(MKMultiPolygon(districts.map(\.boundary)))
mapView.addAnnotations(fountains.map { MKPointAnnotation($0.location, title: $0.name) })
if let rect = MKMapRect(containing: track.geometry) {
    mapView.setVisibleMapRect(rect, edgePadding: padding, animated: true)
}
```

The delegate gives its renderer:

```swift
func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
    let renderer = MKMultiPolylineRenderer(overlay: overlay)
    renderer.strokeColor = .systemBlue
    renderer.lineWidth = 3
    return renderer
}
```

### From a map to the database

A `SearchFrame` searches what a map shows, and an overlay can be a geometry:

```swift
let visible = Fountain.where { $0.location.spatialIndexIntersects(.region(mapView.region)) }
let route = Geometry<LineString>(directions.routes[0].polyline)
```

A map can draw what crosses the 180° meridian, but for a database it goes around the world. Cut it in two parts before you
save it, one at each side.

The maps of MapKit end at 85°, so the latitudes beyond it are read as 85°. To read a GeoJSON without that limit, use
`fromGeoJSON(_:)` and not `MKGeoJSONDecoder`.

## Topics

### On a map of SwiftUI

- ``MapGeometry``
- ``MapGeometries``
- ``MapPlace``

### On an MKMapView

- ``MapViewChange``
