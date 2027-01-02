# ``SpatiaLiteCoreLocation``

The positions of the device in the geometries of a database.

## Overview

The locations that the device gives are a line, with the elevation and the time if its shape has them:

```swift
import CoreLocation
import SpatiaLiteCoreLocation
import SpatiaLiteQueries

@Table struct Hike {
    let id: Int
    var path: Geometry<MultiLineStringZM>
}

let hike = Hike(id: 1, path: Geometry(locations: parts)) // [[CLLocation]], one array for each part
```

This product only needs Core Location, so it is the same in an app of UIKit, AppKit or SwiftUI, and in one without a map.
`SpatiaLiteMapKit` already has it.

### With a delegate

```swift
final class RecorderViewController: UIViewController, @MainActor CLLocationManagerDelegate {
    private var parts: [[CLLocation]] = [[]]

    @IBAction func pauseButtonTapped() {
        parts.append([])
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        parts[parts.count - 1] += locations
    }
}
```

To try it at home, give the delegate a walk that is already in the database. A `Geometry<LineStringZM>` has its `locations`:

```swift
for location in walk.path.locations {
    locationManager(manager, didUpdateLocations: [location])
}
```

### With an asynchronous sequence

```swift
for try await update in CLLocationUpdate.liveUpdates(.fitness) {
    guard let location = update.location else { continue }
    parts[parts.count - 1].append(location)
}
```

### What is left out

- A location with a negative `horizontalAccuracy` is not a position.
- With elevation, a location whose `verticalAccuracy` is 0 or less has none, and it would be a hole at the level of the sea.
- In a track with several parts, the ones with less than two positions, because they are not a line.

A single line with less than two positions stays as it is, and the database throws a `GeometryEncodingError`.

### Ask for a moment

The time of a location is the measure of its position, so a query can take a date:

```swift
let halfHour = try Hike
    .find(1)
    .select { $0.path.portion(from: noon, to: noon + 1_800).asGeometry() } // noon is a Date
    .fetchOne(db)
```

### The way back

A line with time gives its `locations`, for example for the route of a workout in HealthKit:

```swift
for part in hike.path.parts {
    try await routeBuilder.insertRouteData(part.locations)
}
```

A point is also a `CLLocationCoordinate2D` or a `CLLocation`, for example for a geofence or for a distance:

```swift
let region = CLCircularRegion(center: CLLocationCoordinate2D(stop.location), radius: 100, identifier: stop.name)
let meters = location.distance(from: CLLocation(stop.location))
```
