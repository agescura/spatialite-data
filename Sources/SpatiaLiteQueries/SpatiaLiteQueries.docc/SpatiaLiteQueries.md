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
