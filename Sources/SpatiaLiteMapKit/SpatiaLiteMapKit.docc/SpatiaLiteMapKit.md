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

Map(initialPosition: .region(region)) {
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

### On an MKMapView

A geometry is only one overlay, although it has several lines or areas:

```swift
mapView.addOverlay(MKMultiPolyline(track.geometry))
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
- ``MapPlace``
