# ``SpatiaLiteQueries``

Typed geometries and spatial functions for StructuredQueries.

## Overview

A geometry is a property of a table, and the functions of SpatiaLite are functions of its column:

```swift
import SpatiaLiteQueries
import SQLiteData

@Table struct Track {
    let id: Int
    var geometry: Geometry<MultiLineString>
}

_ = try Track.addGeometryColumn(\.geometry).fetchOne(db)
_ = try Track.createSpatialIndex(\.geometry).fetchOne(db)
let nearby = try Track
    .where { $0.geometry.isWithin(meters: 500, of: Coordinate(latitude: 41.387, longitude: 2.17)) }
    .fetchAll(db)
```

The compiler knows the shape and the reference system of each geometry: only a line has a length, and two geometries in
different systems cannot be compared.

### Lines with elevation and time

A line can have the elevation and a measure in each position. If the measure is the seconds since 1970, the functions take
dates:

```swift
@Table struct Hike {
    let id: Int
    var path: Geometry<LineStringZM>
}

let hike = try Hike
    .find(1)
    .select {
        (
            $0.path.ascent(),
            $0.path.maxElevation(),
            $0.path.point(at: noon).asGeometry(), // where somebody was, noon is a Date
            $0.path.portion(from: noon, to: noon + 1_800).asGeometry()
        )
    }
    .fetchOne(db)
```

`MeasuredCoordinate(_:date:)` and `ElevatedMeasuredCoordinate(_:elevation:date:)` write the time of a position, and `date` reads
it. `position(number:)` gives a position as it was recorded, and `positionCount()` says how many there are.

### Directions

A ``Coordinate`` knows the direction to another one, and the place at a distance, without a query:

```swift
let here = Coordinate(latitude: 41.387, longitude: 2.17)
let there = here.destination(meters: 500, bearing: 90)

if let bearing = here.bearing(to: there) { // nil if both are the same place
    let name = CompassPoint(bearing: bearing) // .east
}
```

In a query, `bearing(to:)` and `compassPoint(to:)` do the same with the points of a table.

## Topics

### Geometries

- ``Geometry``
- ``SpatialGeometry``
- ``Coordinate``
- ``ElevatedCoordinate``
- ``MeasuredCoordinate``
- ``ElevatedMeasuredCoordinate``

### Shapes

- ``Point``
- ``LineString``
- ``Polygon``
- ``MultiPoint``
- ``MultiLineString``
- ``MultiPolygon``
- ``GeometryCollection``
- ``GeometryMember``

### Shapes with elevation

- ``PointZ``
- ``LineStringZ``
- ``PolygonZ``
- ``MultiPointZ``
- ``MultiLineStringZ``
- ``MultiPolygonZ``

### Shapes with measures

- ``PointM``
- ``LineStringM``
- ``MultiLineStringM``
- ``PointZM``
- ``LineStringZM``
- ``MultiLineStringZM``

### Reference systems

- ``SRID``
- ``WGS84``
- ``StoredReference``
- ``MetricReference``

### Searches

- ``SearchFrame``
- ``SpatialSearchFrame``

### Directions

- ``CompassPoint``

### Files

- ``NamedGeometry``

### Networks

- ``RoutingNetwork``
- ``NetworkRoute``
- ``NetworkStep``
- ``NetworkPlace``

### Errors

- ``GeometryEncodingError``
- ``GeometryDecodingError``
- ``SpatialSchemaError``
- ``RoutingNetworkError``
