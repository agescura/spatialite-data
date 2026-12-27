# ``SpatiaLiteMapKit``

The geometries of a query on a map.

## Overview

A line and an area can go straight to a map of SwiftUI:

```swift
import MapKit
import SpatiaLiteMapKit

Map {
    ForEach(tracks) { track in
        MapPolyline(track.geometry)
            .stroke(.blue, lineWidth: 3)
    }
}
```

A geometry with several lines or areas has to be drawn part by part, with its `parts`. For an `MKMapView`, there is an
`MKPolyline` and an `MKPolygon`.

It has all of `SpatiaLiteCoreLocation`, so the coordinates and the locations of the device are also geometries.
