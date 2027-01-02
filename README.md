# SpatiaLiteData

**Spatial SQLite for Swift and Apple platforms.**

SpatiaLiteData provides a Swift Package Manager integration for [SpatiaLite](https://www.gaia-gis.it/fossil/libspatialite/index), bringing spatial database capabilities to native Swift applications.

It combines a Swift-facing API with a native SpatiaLite-based spatial engine, allowing applications to store, query and process geographic data locally using SQLite and spatial SQL.

[![Swift](https://img.shields.io/badge/Swift-6.4-orange.svg)](https://swift.org)
[![Platforms](https://img.shields.io/badge/platforms-iOS%20%7C%20macOS%20%7C%20tvOS%20%7C%20visionOS%20%7C%20watchOS-lightgrey.svg)](#supported-platforms)
[![Xcode](https://img.shields.io/badge/Xcode-27%2B-blue.svg)](https://developer.apple.com/xcode/)
[![Swift Package Manager](https://img.shields.io/badge/Swift%20Package%20Manager-compatible-brightgreen.svg)](https://www.swift.org/package-manager/)
[![License](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

---

## Why SpatiaLiteData?

SQLite is an excellent embedded database, but applications working with geographic data often need more than conventional relational queries.

[SpatiaLite](https://www.gaia-gis.it/fossil/libspatialite/index) extends SQLite with spatial capabilities, including geometries, spatial relationships, measurements and coordinate reference systems.

Using those capabilities directly from an Apple application traditionally requires dealing with native libraries and their build configuration.

**SpatiaLiteData packages the spatial stack as a Swift Package Manager dependency.**

Instead of managing the native spatial components independently:

```text
Your Swift application

        │
        ├── SQLite
        ├── SpatiaLite
        ├── GEOS
        └── PROJ
```

you can depend on:

```text
Your Swift application

        │
        └── SpatiaLiteData
                │
                └── Internals
                        │
                        ├── SpatiaLite
                        ├── GEOS
                        └── PROJ
```

This makes spatial database functionality available as part of a regular Swift Package Manager dependency.

---

## Features

* 📦 Swift Package Manager integration
* 🗄️ SQLite + SpatiaLite spatial database capabilities
* 🌍 Spatial SQL operations
* 📍 Geographic geometry support
* 📐 Spatial measurements and relationships
* 🔄 Coordinate reference systems and transformations
* ⚡ Native Apple-platform binaries
* 🧩 Integration with Swift database abstractions
* 💾 Suitable for offline-first applications
* 🗺️ Designed for applications working with geographic data

---

## Supported Platforms

| Platform | Minimum version | Architectures                               |
| -------- | --------------- | ------------------------------------------- |
| iOS      | 16.0+           | arm64 (device), arm64 (simulator)           |
| macOS    | 13.0+           | arm64, x86_64                               |
| tvOS     | 16.0+           | arm64 (device), arm64 (simulator)           |
| visionOS | 1.0+            | arm64 (device), arm64 (simulator)           |
| watchOS  | 9.0+            | arm64, arm64_32 (device), arm64 (simulator) |

The simulators of Intel Macs are not supported.

Building for **Any iOS Simulator Device**, or the same destination on another platform, fails with
"Undefined symbols for architecture x86_64". To fix it, add this build setting to your app:

```text
EXCLUDED_ARCHS[sdk=*simulator*] = x86_64
```

### Toolchain

| Requirement           | Version             |
| --------------------- | ------------------- |
| Swift                 | 6.4+                |
| Swift Package Manager | Included with Swift |
| Xcode                 | 27+                 |

---

## Installation

### Xcode

In Xcode:

1. Select **File → Add Package Dependencies…**
2. Enter:

```text
https://github.com/agescura/spatialite-data.git
```

3. Select the desired version.
4. Add the **SpatiaLiteData** product to your target.

### Swift Package Manager

Add the package dependency:

```swift
dependencies: [
    .package(
        url: "https://github.com/agescura/spatialite-data.git",
        from: "0.8.2"
    )
]
```

Then add the product to your target:

```swift
.target(
    name: "MyApp",
    dependencies: [
        .product(
            name: "SpatiaLiteData",
            package: "spatialite-data"
        )
    ]
)
```

### Products

Add only the ones that your app needs:

| Product                  | What it is for                                                                           |
| ------------------------ | ---------------------------------------------------------------------------------------- |
| `SpatiaLiteData`         | [Open a database](#getting-started) with the functions and the tables of SpatiaLite      |
| `SpatiaLiteQueries`      | [Geometries and spatial functions](#typed-spatial-queries) in Swift, and not in SQL      |
| `SpatiaLiteCoreLocation` | [The locations of the device](#locations-of-the-device) as geometries, and the other way |
| `SpatiaLiteMapKit`       | [Geometries on a map](#geometries-on-a-map) of SwiftUI, UIKit or AppKit                  |

`SpatiaLiteMapKit` already has all of `SpatiaLiteCoreLocation`.

---

## Getting Started

Import the package:

```swift
import SpatiaLiteData
```

### Add SpatiaLite to your database

SQLite on Apple platforms cannot load extensions at runtime, so SpatiaLite is linked statically and installed on each connection when it is opened.

If you already create your database with GRDB or SQLiteData, install SpatiaLite in the configuration. Every connection of a `DatabasePool`, readers included, gets it:

```swift
import SpatiaLiteData
import SQLiteData

var configuration = Configuration()
configuration.installSpatiaLite()

let database = try defaultDatabase(
    path: path,
    configuration: configuration
)
```

Create the spatial metadata tables once, for example in a migration:

```swift
migrator.registerMigration("spatialMetadata") { db in
    try db.initializeSpatialMetadata()
}
```

`initializeSpatialMetadata()` does nothing when the metadata already exists, and throws `SpatiaLiteError.metadataNotCreated` if it cannot create it. Inside a transaction, which includes every GRDB write and migration, call `InitSpatialMetaData()` without arguments if you use SQL directly: `InitSpatialMetaData(1)` starts its own transaction and fails.

The metadata has 6,500 coordinate reference systems, which take 7 MB in every database. WGS 84 and its UTM zones are enough for most apps, and take 0.3 MB. If you need any other, give its EPSG code:

```swift
try db.initializeSpatialMetadata(.wgs84, and: [25831])
```

If you do not need to control the database, `SpatialDatabase` opens a `DatabaseQueue` with SpatiaLite already installed:

```swift
let database = try SpatialDatabase(path: path)
```

Its `read` and `write` also work with `await`, and `close()` closes the file, for example to replace it with a copy.

`@FetchAll` and `@FetchOne` read the `defaultDatabase` of SQLiteData, so give them its `writer`:

```swift
prepareDependencies {
    $0.defaultDatabase = database.writer
}
```

### Run spatial SQL

Spatial operations can be expressed using SQL:

```sql
SELECT ST_Distance(
    MakePoint(-0.1276, 51.5072, 4326),
    MakePoint(2.3522, 48.8566, 4326),
    1
);
```

The last argument asks for a geodesic distance in meters. It is exact between two points. If one of the geometries is a line or an area, SpatiaLite looks for its closest point in degrees, so the distance can be too long: by up to a third in Barcelona and up to twice as long at 60° of latitude. The typed `distance(to:)` below corrects it.

The main advantage of this approach is that geographic operations can be performed close to the data rather than requiring geometries to be transferred to application-level Swift code.

### Coordinate transformations

The package bundles the PROJ database (`proj.db`, PROJ 9.9.1) and points SpatiaLite to it, so `ST_Transform` works out of the box:

```sql
SELECT ST_Buffer(ST_Transform(MakePoint(2.17, 41.387, 4326), 25831), 25);
```

---

## What Is Included

* SpatiaLite 5.1.0, GEOS 3.15.1 and PROJ 9.9.1, linked statically.
* SQLite is the one provided by the operating system.
* The virtual tables `VirtualRouting` (routes), `VirtualKNN2` (nearest neighbours) and `VirtualSpatialIndex`.

SpatiaLite was built without libxml2 and FreeXL, so `VirtualGPX` and `VirtualXL` are not available. `fromGPX(_:)` reads [GPX files](#kml-gpx-and-gml).

---

## Spatial Database Architecture

A typical application can use SpatiaLiteData as its local geographic data layer:

```text
┌─────────────────────────────────────┐
│             Swift App               │
├─────────────────────────────────────┤
│          Swift / SwiftUI            │
├─────────────────────────────────────┤
│        Application Data Layer       │
├─────────────────────────────────────┤
│       SQLite / SpatiaLite           │
├─────────────────────────────────────┤
│        Native Spatial Engine        │
│          GEOS        PROJ           │
└─────────────────────────────────────┘
```

This architecture is particularly useful for applications that need to work with geographic data without depending on a remote spatial database.

---

## Use Cases

### 🗺️ Offline Maps

Store geographic datasets locally and perform spatial queries without a network connection.

### 🥾 Outdoor Applications

Store and process:

* Tracks
* Routes
* Waypoints
* Points of interest
* Geographic datasets

directly on the device.

### 🚴 Route Applications

Perform local operations such as:

* Distance calculations
* Spatial relationships
* Geometry operations
* Route analysis

### 📍 Location-Based Applications

Combine [Core Location](https://developer.apple.com/documentation/corelocation) with local spatial queries to work with geographic datasets on-device.

### 🧭 Navigation

Use spatial data as part of an on-device navigation engine, including route matching, proximity queries and geographic calculations.

### 🌐 GIS Applications

Use SQLite as an embedded spatial database for geographic datasets and GIS-oriented applications.

---

## Spatial SQL

Because SpatiaLite extends SQLite, spatial functionality can be accessed through SQL.

Depending on the operation, applications can work with:

* Points
* LineStrings
* Polygons
* Multi-geometries
* Bounding boxes
* Distances
* Intersections
* Spatial predicates
* Geometry transformations
* Coordinate reference systems
* Coordinate transformations

See the [SpatiaLite documentation](https://www.gaia-gis.it/fossil/libspatialite/index) for the complete set of spatial functionality.

---

## GEOS and PROJ

SpatiaLiteData relies on the native spatial ecosystem provided by SpatiaLite and its associated libraries.

### GEOS

[GEOS](https://libgeos.org/) provides computational geometry functionality used for operations such as:

* Geometry relationships
* Intersection
* Buffering
* Distance calculations
* Geometry validity
* Spatial predicates

### PROJ

[PROJ](https://proj.org/) provides coordinate reference system and coordinate transformation functionality.

This makes it possible to transform geographic data between coordinate systems locally on the device.

---

## Swift Database Integration

SpatiaLiteData is designed to work alongside Swift database abstractions.

The package can be used alongside [SQLiteData](https://github.com/pointfreeco/sqlite-data), allowing applications to combine conventional application persistence with spatial capabilities.

A possible architecture is:

```text
┌─────────────────────────────┐
│        Swift Models         │
└──────────────┬──────────────┘
               │
               ▼
┌─────────────────────────────┐
│      Application Layer      │
└──────────────┬──────────────┘
               │
        ┌──────┴──────┐
        ▼             ▼
   Relational      Spatial
     queries       queries
        │             │
        └──────┬──────┘
               ▼
        SQLite / SpatiaLite
```

This allows an application to keep its existing Swift data model while using spatial SQL for geographic operations.

---

## Typed Spatial Queries

The `SpatiaLiteQueries` product adds typed geometries and spatial functions to
[StructuredQueries](https://github.com/pointfreeco/swift-structured-queries), so spatial SQL is written
in Swift instead of strings. It only depends on `StructuredQueriesCore`, not on the native library.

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

`addGeometryColumn(_:)` and `createSpatialIndex(_:)` give `true` if they changed the table, and `false` if that was already
done. If they cannot do it, for example because the table does not exist, they throw a `SpatialSchemaError`.

The rows that were in the table before `addGeometryColumn(_:)` have no geometry, and reading one of them throws. If there
can be some, declare the property optional: `var geometry: Geometry<MultiLineString>?`. The distances and the searches work
the same way, and leave those rows out.

To remove them in a migration, use these functions. An `ALTER TABLE` or a `DROP TABLE` alone leaves the triggers and the tables
of SpatiaLite there, and then the inserts fail or the column cannot be added again:

```swift
try db.dropSpatialIndex(of: "geometry", in: "tracks")
try db.dropGeometryColumn("geometry", from: "tracks") // also its index and its data
try db.dropSpatialTable("tracks")                     // also its rows and its indexes
```

The same happens with another name: after an `ALTER TABLE … RENAME` alone, the searches do not find the index. These functions
keep everything, and repair a table where somebody has already used the `ALTER TABLE`:

```swift
try db.renameSpatialTable("tracks", to: "walks")
try db.renameGeometryColumn("geometry", to: "path", in: "walks")
```

SpatiaLite keeps an index up to date with triggers, but some changes go around them. For example, SQLite does not call them for
the row that an `INSERT OR REPLACE` removes. `damagedSpatialIndexes()` finds the indexes that do not have the same as their
tables, and `repairSpatialIndexes()` creates them again:

```swift
let repaired = try database.write { try $0.repairSpatialIndexes() } // [SpatialIndex(table: "walks", column: "path")]
```

The shape is `Point`, `LineString`, `Polygon`, one of their `Multi` versions, or `GeometryCollection` for any mix of them.
`PointZ`, `LineStringZ`, `PolygonZ` and their `Multi` versions also store the elevation of each position. A line that is cut,
simplified or joined keeps it, and an area does not. The distances, the lengths and the areas are the ones on the map, so
the elevation does not change them. `ascent()` and `descent()` say how many meters a line goes up and down, and
`minElevation()` and `maxElevation()` its lowest and highest position. `positionCount()` says how many positions any geometry
has, and `byteCount()` how much it takes in the database.
`PointM`, `LineStringM` and `MultiLineStringM` store a measure instead, for example [the time](#tracks-with-time), and
`PointZM`, `LineStringZM` and `MultiLineStringZM` store both.

`Geometry<Shape>` stores WGS 84 (SRID 4326). A column in another reference system declares it with
its own `StoredReference`. If the system is in meters, `MetricReference` lets you measure in it:

```swift
enum ETRS89UTM31N: StoredReference, MetricReference {
    static let srid: SRID = 25831
}

@Table struct Parcel {
    let id: Int
    var geometry: SpatialGeometry<Polygon, ETRS89UTM31N>
}
```

`Parcel.addGeometryColumn(\.geometry)` then creates the column with SRID 25831, and decoding a geometry
in a different SRID throws `GeometryDecodingError.unexpectedSRID`. Geometries in two systems cannot be compared, so
`transform(to:)` moves them from one to the other:

```swift
let position = Geometry<Point>(Coordinate(latitude: 41.387, longitude: 2.17))
    .transform(to: ETRS89UTM31N.self)

let parcelsHere = try Parcel
    .where { $0.geometry.contains(position) }
    .fetchAll(db)
let areas = try Parcel
    .where { $0.geometry.isWithin(meters: 500, of: Coordinate(latitude: 41.387, longitude: 2.17)) }
    .select { $0.geometry.area() }
    .fetchAll(db)
let boundaries = try Parcel
    .select { $0.geometry.transformToWGS84().asGeometry() }
    .fetchAll(db)
```

The meters of Web Mercator (EPSG:3857) are only true at the equator, so it is not a `MetricReference`. The first time that a
connection transforms from one system to another can take 10 ms. It remembers the last eight transformations, so a query can
move each row to one system and back.

Conform to both protocols where you declare the type, as above. In a module that is main actor by
default, Swift 6 rejects the conformance in an extension, unless the extension is `nonisolated`.

An empty geometry, a line with only one point, a polygon with fewer than three points in one of its rings, or a geometry
with a NaN or infinite coordinate cannot be saved or used in a query: the database throws a `QueryBindingError` whose
`underlyingError` is a `GeometryEncodingError`. The same happens with a latitude beyond 90°, which often means that the
latitude and the longitude are swapped.

SpatiaLite and GeoJSON need the first point of a ring again at the end. You do not have to repeat it: it is added when the
polygon is saved or written, and it is there when you read the polygon back.

A polygon whose edges cross, like a bow tie, can be saved, but it is not valid: its `area()` can be 0, and its
`intersection(_:)` and `difference(_:)` with another area are `nil`. Check the geometries that come from outside, and
repair them:

```swift
let reasons = try Parcel
    .where { !$0.geometry.isValid() }
    .select { $0.geometry.invalidReason() } // "Self-intersection[430600 4581900]"
    .fetchAll(db)
let repaired = try Parcel
    .select { $0.geometry.makeValid().asGeometry() }
    .fetchAll(db)
```

`makeValid()` works on lines and areas, and is `nil` if nothing is left, for example if all the points of an area are on
one line. A `GeometryCollection`, which is what `fromGeoJSON(_:)` gives for polygons, can be checked but not repaired as a
whole: SpatiaLite would lose some of its areas. Repair each `Polygon` on its own.

`distance(to:)` returns the meters between any two geometries on the WGS 84 ellipsoid, and `area()` the square meters of an
area, also on it. `closestPoint(to:)` returns the point of a line or an area that is closest to another point:

```swift
let here = Coordinate(latitude: 41.387, longitude: 2.17).point // Geometry<Point>

let distances = try Track
    .select { $0.geometry.distance(to: here) }
    .fetchAll(db)
let closestPoints = try Track
    .select { $0.geometry.closestPoint(to: here).asGeometry() }
    .fetchAll(db)
```

`fraction(closestTo:)` says how far along a line a point is, from 0 to 1, and `portion(from:to:)` cuts the line there. They
work in meters, so project the line first. This is what is left of a route:

```swift
@Table struct Route {
    let id: Int
    var path: Geometry<LineString>
}

let zone = SRID.utm(around: Coordinate(latitude: 41.387, longitude: 2.17))

let left = try Route
    .select {
        let path = $0.path.transform(to: zone)
        return path.portion(from: path.fraction(closestTo: here.transform(to: zone))).transformToWGS84().asGeometry()
    }
    .fetchAll(db)
```

`crossings(with:)` gives the points where a line crosses or touches another one, and is `nil` if there are none:

```swift
let route = Geometry<LineString>([
    Coordinate(latitude: 41.387, longitude: 2.17), Coordinate(latitude: 41.403, longitude: 2.174),
])

let crossings = try Route
    .select { $0.path.crossings(with: route).asGeometry() }
    .fetchAll(db)
```

Without an argument, `union()` joins the areas of all the rows. With one, `union(_:)` joins two areas, and
`symmetricDifference(_:)` gives what only one of them has, for example what changed between two versions of a parcel. It is
`nil` if they are the same:

```swift
let changes = try Parcel
    .find(1)
    .select { $0.geometry.symmetricDifference(newBoundary).asGeometry() }
    .fetchOne(db) ?? nil
```

`point(at:)` gives the point at a fraction of a line, `offset(meters:)` the line at its left or its right, and `merged()`
joins the lines that meet at their ends:

```swift
let lines = try Route
    .select {
        let path = $0.path.transform(to: zone)
        return (
            path.point(at: 0.5).transformToWGS84().asGeometry(),
            path.offset(meters: -10).transformToWGS84().asGeometry()
        )
    }
    .fetchAll(db)
let whole = try Route
    .select { $0.path.collect().merged().asGeometry() }
    .fetchOne(db) ?? nil
```

Up to 60° of latitude, the distance from a point to a line or an area can be 0.1% too long at 10 km, and 1% at 100 km. Between
two lines or areas, it can be too long if they run side by side from north to south: 0.3% if they do it for 10 km, and 3% for
100 km. To be more exact, project both first with `transform(to: SRID.utm(around: coordinate))`.

`nearest(_:to:within:by:)` gives the closest rows inside a radius, the closest first. An `order` by distance also gives
them, but it measures every row of the table:

```swift
let closestTracks = try Track
    .nearest(3, to: Coordinate(latitude: 41.387, longitude: 2.17), within: 2_000, by: \.geometry)
    .fetchAll(db)
```

After a `where`, it gives the closest ones that pass the filter:

```swift
@Table struct Fountain {
    let id: Int
    var isWorking = true
    var location: Geometry<Point>
}

let fountains = try Fountain
    .where(\.isWorking)
    .nearest(3, to: Coordinate(latitude: 41.387, longitude: 2.17), within: 5_000, by: \.location)
    .fetchAll(db)
```

`frechetDistance(to:precision:)` says how different the ways of two lines are, in meters. `hausdorffDistance(to:)` is
faster, but it is also 0 if one goes the other way. This is the route that is most like the one that somebody followed:

```swift
let followed = try Route
    .order {
        $0.path.transform(to: zone).frechetDistance(to: route.transform(to: zone), precision: 20).asc(nulls: .last)
    }
    .fetchOne(db)
```

It is `nil` if a line has more than 1,023 points, with one more for every 20 meters of its length, because GEOS is extremely
slow with them. Use `simplify(tolerance:)` first, or a bigger precision.

`isWithin(meters:of:)` also takes a geometry, for example to find what is near the route that somebody follows:

```swift
let fountainsOnTheWay = try Fountain
    .where { $0.location.isWithin(meters: 200, of: route) }
    .fetchAll(db)
```

It measures in the UTM zone of the middle of the route. If the geometry comes from another table, choose the zone:

```swift
let fountainsOfEachTrack = try Track
    .group(by: \.id)
    .leftJoin(Fountain.all) { tracks, fountains in
        fountains.location.isWithin(meters: 200, of: tracks.geometry, in: zone)
    }
    .select { tracks, fountains in (tracks.id, fountains.count()) }
    .fetchAll(db)
```

`extent()` gives the rectangle around all the rows, for example to choose what a map shows. It is `nil` if there are none:

```swift
let rectangle = try Fountain
    .where(\.isWorking)
    .select { $0.location.extent().asGeometry() }
    .fetchOne(db) ?? nil
```

`convexHull()` goes around them more closely, as a rubber band, and `concaveHull(factor:)` even more:

```swift
let area = try Fountain
    .select { $0.location.collect().convexHull().asGeometry() }
    .fetchOne(db) ?? nil
```

`voronoiCells(margin:)` divides the space around the points: each cell has what is closer to its point than to the others.
`delaunayTriangles()` joins the points with triangles. Each cell and each triangle is one of the `parts`:

```swift
let cells = try Fountain
    .select { $0.location.transform(to: zone).collect().voronoiCells(margin: 500).transformToWGS84().asGeometry() }
    .fetchOne(db) ?? nil
let areas = cells?.parts ?? []
```

To show the rows in sections by their distance, round it up to the limit of its section. The limit is a number, so read the
sections with the `@Fetch` of SQLiteData. A text would put the section "1 km" before "250 m":

```swift
struct FountainsByDistance: FetchKeyRequest {
    let center: Geometry<Point>

    func fetch(_ db: Database) throws -> ResultsSectionCollection<Fountain, Double?> {
        try Fountain
            .order { $0.location.distance(to: center) }
            .fetchAll(db, sectionBy: {
                $0.location.distance(to: center).roundedUp(to: [250, 1_000, 5_000]).asc(nulls: .last)
            })
    }
}
```

The last section has no limit, and is `nil`. `roundedUp(to:)` works with any other measure, like a length or an area.

`bearing(to:)` gives the direction from one point to another, in degrees from the north, and `compassPoint(to:)` gives it
as one of the eight directions of a compass, which also makes good sections:

```swift
let sections = try Fountain
    .order { $0.location.distance(to: here) }
    .fetchAll(db, sectionBy: { here.compassPoint(to: $0.location) })
```

`destination(meters:bearing:)` does the opposite, without a query: the place at a distance in a direction, for example the end of
an arrow on a map:

```swift
let end = Coordinate(latitude: 41.387, longitude: 2.17).destination(meters: 500, bearing: 90)
```

`bearing(to:)` of a `Coordinate` gives the direction to another one without a query, and `CompassPoint(bearing:)` its name.

The name of a section can also come from another table. Here it is a text, so `@FetchAll` can read it:

```swift
@Table struct District {
    let id: Int
    var name = ""
    var boundary: Geometry<Polygon>
}

@FetchAll(
    Fountain
        .leftJoin(District.all) { fountains, districts in
            districts.boundary.spatialIndexIntersects(.bounds(of: fountains.location))
                && districts.boundary.covers(fountains.location)
        }
        .select { fountains, _ in fountains },
    sectionBy: { _, districts in districts.name.asc(nulls: .last) }
)
var fountains
```

The fountains outside of every district go at the end, in a section whose name is `nil`. A fountain on the border of two
districts is in both sections.

A map with hundreds of points is hard to read, and slow. `gridCell(degrees:)` gives the cell of each point in a grid that
covers the world, so the map can show one circle for each cell, with the number of points in it:

```swift
let groups = try Fountain
    .where { $0.location.spatialIndexIntersects(.circle(center: here.coordinates, meters: 5_000)) }
    .group { $0.location.gridCell(degrees: 0.01) }
    .select { ($0.count(), $0.location.collect().centroid().asGeometry()) }
    .fetchAll(db)
```

For a heat map, `hexagon(side:)` gives the hexagon where each point is, and `square(side:)` the square. Their size is in
meters, so project the points first. The grid is always the same, so the cells of two queries fit together:

```swift
let hexagons = try Fountain
    .group { $0.location.transform(to: zone).hexagon(side: 250) }
    .select { ($0.count(), $0.location.transform(to: zone).hexagon(side: 250).transformToWGS84().asGeometry()) }
    .fetchAll(db)
```

`length(upTo:)` measures a line from its start to the closest place to a point, so it sorts what is near a route in the
order in which somebody passes by. `roundedDown(toMultipleOf:)` makes a section for every kilometer:

```swift
let path = route.transform(to: zone)

let fountainsByKilometer = try Fountain
    .where { $0.location.isWithin(meters: 200, of: route) }
    .order { path.length(upTo: $0.location.transform(to: zone)) }
    .fetchAll(db, sectionBy: {
        path.length(upTo: $0.location.transform(to: zone)).roundedDown(toMultipleOf: 1_000)
    })
```

Tables with geometries sync with iCloud through the `SyncEngine` of SQLiteData, like any other table. SQLiteData uploads
each geometry as a file of its own, a `CKAsset`, even if it is only a point.

`isWithin(meters:of:)`, `nearest(_:to:within:by:)` and `spatialIndexIntersects(_:)` need the spatial index of a table,
which `createSpatialIndex(_:)` makes. Without it, or on a view, the database throws an error.

The relations are `intersects(_:)`, `isDisjoint(from:)`, `contains(_:)`, `isWithin(_:)`, `covers(_:)`, `isCovered(by:)`,
`touches(_:)`, `crosses(_:)`, `overlaps(_:)` and `isEqual(to:)`. They do not look in the index. In a join of two tables, look there
first, or every row of one table is compared with every row of the other:

```swift
let fountainsInEachDistrict = try District
    .group(by: \.id)
    .join(Fountain.all) { districts, fountains in
        fountains.location.spatialIndexIntersects(.bounds(of: districts.boundary))
            && districts.boundary.contains(fountains.location)
    }
    .select { districts, fountains in (districts.name, fountains.count()) }
    .fetchAll(db)
```

### Tracks with Time

A line can have a measure in each position. If it is the time, the database knows where somebody was at any moment:

```swift
@Table struct Ride {
    let id: Int
    var path: Geometry<LineStringM>
}

// SpatiaLiteCoreLocation reads the positions of the device: [CLLocation].
let path = Geometry<LineStringM>(locations: locations)

let (place, halfHour, time) = try Ride
    .find(1)
    .select {
        (
            $0.path.point(at: noon).asGeometry(), // noon is a Date
            $0.path.portion(from: noon, to: noon + 1_800).asGeometry(),
            $0.path.transform(to: zone).measure(closestTo: here.transform(to: zone)) // when somebody passed by
        )
    }
    .fetchOne(db) ?? (nil, nil, nil)
```

* A measure is a number. For a time, it is the seconds since 1970: `MeasuredCoordinate(_:date:)` writes it, `date` reads it,
  and `point(at:)` and `portion(from:to:)` take dates. With any other measure, use `point(atMeasure:)` and
  `portion(fromMeasure:toMeasure:)`. The result of `measure(closestTo:)` is always a number.
* `point(at:)` calculates what is between two positions, and `portion(from:to:)` only has the positions of the line.
* The measures have to go up from each position to the next one: `isTrajectory()` checks it. With two positions at the same
  time, `point(at:)` is `nil`.
* `position(number:)` gives one of the positions as it was recorded, the first one is 1. A recursive query can go through all of
  them, for example [to find where somebody stopped](Examples/CaseStudies/Shared/06-Formats-Pauses.swift).
* `simplify(tolerance:)`, and `portion(from:to:)` and `point(at:)` with fractions, also keep the measures. A simplified line
  only has the points that say where it goes, so a stop in the middle of a straight street can disappear, and with it the
  time that it took.
* The functions that cut a line where it crosses something, as `intersection(_:)`, `difference(_:)` or `union()`, give a line
  without measures: where a track crosses itself, somebody was there at two times.
* `geoJSON()`, `kml()` and `gml()` do not write the measures. `NamedGeometry.gpx(_:)` writes them as the time of the track, and
  `fromGPX(_:)` and `fromKML(_:)` read it.
* With `LineStringZM`, each position is an `ElevatedMeasuredCoordinate`, and the results also have the elevation:
  `point(at:)` says where somebody was and how high, and `ascent()` works too.

### GeoJSON

`geoJSON()` writes a geometry, and `fromGeoJSON(_:)` reads all the points, lines and areas of a text, which can be a geometry,
a `Feature` or a whole `FeatureCollection`:

```swift
let track = Geometry<MultiLineString>.fromGeoJSON(try String(contentsOf: url, encoding: .utf8))
try Track.insert { Track.Columns(id: 1, geometry: #sql("\(track)")) }.execute(db)
```

It does not read the `properties`. To save each feature in its own row with its name, divide the file in Swift, as
[this example](Examples/CaseStudies/macOS/12-macOS-ImportGeoJSON.swift) does.

### KML, GPX and GML

`kml()` and `gml()` write a geometry, and `kmlPlacemark(name:description:)` also gives it a name:

```swift
let placemarks = try Fountain
    .select { $0.location.kmlPlacemark(name: "Fountain") }
    .fetchAll(db)
let file = """
    <kml xmlns="http://www.opengis.net/kml/2.2"><Document>\(placemarks.joined())</Document></kml>
    """
```

`fromKML(_:)`, `fromGPX(_:)` and `fromGML(_:)` read all the points, lines and areas of a file, wherever they are in it:

```swift
let track = Geometry<MultiLineString>.fromGPX(try String(contentsOf: url, encoding: .utf8))
try Track.insert { Track.Columns(id: 1, geometry: #sql("\(track)")) }.execute(db)
```

In KML and GPX, a `MultiLineStringM` is the lines [with the time](#tracks-with-time) of each position, and a
`MultiLineStringZM` also has their elevation. `NamedGeometry` reads each place, route or track with its name and its
description, for example to save it in a row of its own:

```swift
@Table struct Hike {
    let id: Int
    var name = ""
    var path: Geometry<MultiLineStringZM>
}

let hikes = NamedGeometry<MultiLineStringZM>.fromGPX(try String(contentsOf: url, encoding: .utf8)) ?? []
try Hike.insert { hikes.map { Hike.Draft(name: $0.name ?? "", path: $0.geometry) } }.execute(db)
```

`NamedGeometry.gpx(_:)` writes a GPX file, for example to share a hike or to send it to a watch. It has the names, the elevation
and the time, and `fromGPX(_:)` reads the same back:

```swift
let hikes = try Hike.fetchAll(db)
let file = NamedGeometry.gpx(hikes.map { NamedGeometry(name: $0.name, geometry: $0.path) }, creator: "My app")
```

`fromGML(_:)` does not read the curves that are not made of straight lines. Do not call the `GeomFromKml` and `GeomFromGml` of
SpatiaLite with a text that comes from outside: they can crash.

### Encoded lines

The services of routes, as Google, OSRM or Valhalla, give each line as a short text. It has 5 decimals, or 6 in Valhalla and in
the `polyline6` of OSRM:

```swift
let path = Geometry<LineString>(encodedPolyline: "_p~iF~ps|U_ulLnnqC_mqNvxq`@") // nil if the text is not right
let text = path?.encodedPolyline()
```

### Routes

If the lines of a table meet at their ends, like the streets of a city, they are a network, and SpatiaLite can find the
way through it without a server. Each line says where it starts and where it ends:

```swift
@Table struct Street {
    let id: Int
    var name = ""
    var startID: Int
    var endID: Int
    var minutes: Double
    var path: Geometry<LineString>

    static let network = network(from: \.startID, to: \.endID, path: \.path, cost: \.minutes, name: \.name)
}

try database.write { db in
    _ = try Street.network.create().fetchOne(db)
}

let fastest = try Street.network.route(from: 1, to: 24).fetchOne(db) // its cost and its path
let steps = try Street.network.steps(from: 1, to: 24).fetchAll(db) // each street, with its name and its cost
let places = try Street.network.reachable(from: 1, within: 10).fetchAll(db) // what is 10 minutes away or less
```

Without a `cost`, the best route is the shortest one, in meters. A table can have several networks, for example
`network("driving", from: …)`, and with `isTwoWay: false` the lines only go from their start to their end.

* The network is a copy of the lines. If they change, call `create()` again, in a transaction: if it fails, the earlier
  network comes back.
* The cost of every line has to be more than 0, and its ends have to be where the other lines of the same place have theirs.
* It is in a table with a name of its own, as `routing_streets_network`, which `create()` replaces and `drop()` removes.

### The 180° meridian

Save the longitudes between -180° and 180°. SpatiaLite measures the ones beyond well, but the searches do not find them.
The searches, the distances and the closest points find what is at the other side of the 180° meridian, and a
`SearchFrame.box` can cross it. Cut the lines and the areas that go through it in two parts, one at each side, as GeoJSON
asks. If you do not, a line from 179° to -179° goes around the whole world for the distances and for the relations.

---

## Locations of the Device

The `SpatiaLiteCoreLocation` product converts between Core Location and the geometries. It only needs Core Location, so it is
the same in an app of UIKit, AppKit or SwiftUI:

```swift
import CoreLocation
import SpatiaLiteCoreLocation
import SpatiaLiteQueries

final class RecorderViewController: UIViewController, @MainActor CLLocationManagerDelegate {
    private var parts: [[CLLocation]] = [[]] // one array for each part, and a pause starts another one

    var path: Geometry<MultiLineStringZM> {
        Geometry(locations: parts)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        parts[parts.count - 1] += locations
    }
}
```

* `Geometry(locations:)` makes a `LineString` or, from an array for each part, a `MultiLineString`. The shapes with `Z` also
  have the elevation, and the ones with `M` the seconds since 1970
* It leaves out the locations that Core Location says are not valid, and the parts that end up with less than two. With `Z`, it
  also leaves out the ones without elevation, because their altitude means nothing
* `locations` is the way back from a line with time, for example for the route of a workout in HealthKit, or to try the
  delegate at home with a walk that is already in the database
* `Geometry<Point>(_:)`, `Coordinate(_:)`, `CLLocation(_:)` and `CLLocationCoordinate2D(_:)` convert one position

---

## Geometries on a Map

The `SpatiaLiteMapKit` product draws the geometries on a map of SwiftUI, from iOS 17, macOS 14, tvOS 17, visionOS 1 and
watchOS 10:

```swift
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SwiftUI

struct TracksMap: View {
    let tracks: [Track]
    let districts: [District]

    var body: some View {
        Map(initialPosition: .showing(tracks.first?.geometry)) {
            MapGeometries(districts, geometry: \.boundary) // District is Identifiable
                .foregroundStyle(.orange.opacity(0.2))
            ForEach(tracks, id: \.id) { track in
                MapGeometry(track.geometry)
                    .stroke(.blue, lineWidth: 5)
                Marker(track.name, coordinate: track.start)
            }
        }
    }
}
```

`MapGeometry` draws all the lines or the areas of a geometry, with their holes. It takes the optional that a function gives, as
`union()` does, and without a geometry it draws nothing. `MapGeometries` draws the ones of all the rows with the same style,
and the rows have to be `Identifiable`.

An `MKMapView` of UIKit or AppKit has the same:

```swift
if let covered {
    mapView.addOverlay(MKMultiPolygon(covered)) // only one overlay, with an MKMultiPolygonRenderer
}
mapView.addOverlay(MKMultiPolyline(track.geometry))
mapView.addAnnotation(MKPointAnnotation(track.start, title: track.name))
if let rect = MKMapRect(containing: track.geometry) {
    mapView.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 40, left: 40, bottom: 40, right: 40), animated: true)
}
```

| A geometry                         | SwiftUI                                  | `MKMapView`                                                  |
| ---------------------------------- | ---------------------------------------- | ------------------------------------------------------------ |
| Lines, one or several              | `MapGeometry`, `MapPolyline` for one     | `MKMultiPolyline`, `MKPolyline`                              |
| Areas, one or several              | `MapGeometry`, `MapPolygon` for one      | `MKMultiPolygon`, `MKPolygon`                                |
| The ones of all the rows           | `MapGeometries`                          | `MKMultiPolyline(tracks.map(\.geometry))`                    |
| A point, or a coordinate           | `Marker`, `Annotation`                   | `MKPointAnnotation`                                          |
| What is around a point             | `MapCircle`                              | `MKCircle`                                                   |
| The part of the map that it needs  | `MapCameraPosition.showing(_:)`          | `MKMapRect(containing:)`, `MKCoordinateRegion(containing:)`  |
| When the map changes               | `onMapCameraChange(for:of:action:)`      | `MapViewChange`                                              |
| What the map shows                 | `onSearchFrameChange(perform:)`          | `MapViewChange` with `SearchFrame.region(mapView.region)`    |

### When the map changes

A map moves many times each second. If a view keeps its region in a `@State`, it updates with every movement, and it makes the
content of the map again. `onMapCameraChange(for:of:action:)` only runs its action when the value that you choose is another
one, as `onScrollGeometryChange` does for a scroll view.

Show the names only when the map is close:

```swift
Map {
    ForEach(fountains) { fountain in
        Marker(fountain.name, coordinate: fountain.location)
    }
    .annotationTitles(isClose ? .automatic : .hidden)
}
.onMapCameraChange(for: Bool.self) { context in
    context.region.span.latitudeDelta < 0.05
} action: { isClose in
    self.isClose = isClose
}
```

Show a button to go back when a route is not on the map any more:

```swift
.onMapCameraChange(for: Bool.self) { [rect = MKMapRect(containing: route.path) ?? .null] context in
    context.rect.intersects(rect)
} action: { isVisible in
    showsBackButton = !isVisible // and the button does: position = .showing(route.path)
}
```

Load only the rows that the map shows. If the map moves again, the task of the earlier frame is cancelled:

```swift
@FetchAll(Fountain.none) private var fountains

Map { … }
    .onSearchFrameChange { frame in
        await withErrorReporting {
            _ = try await $fountains.load(Fountain.where { $0.location.spatialIndexIntersects(frame) })
        }
    }
```

In UIKit or AppKit, the delegate gives the map to a `MapViewChange`, which does the same:

```swift
private lazy var frame = MapViewChange { mapView in
    SearchFrame.region(mapView.region)
} action: { [weak self] frame in
    self?.load(frame)
}

func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
    frame.update(mapView)
}
```

With `mapViewDidChangeVisibleRegion(_:)` it also looks at the map while it moves. Then choose a value that does not change
with every small movement, for example the coordinate in the middle, rounded to some 10 meters.

### Maps with many geometries

`MapGeometry` and `MapGeometries` only convert a geometry when it is another one. If a view updates for any other reason, or if
a query gives the same rows again, the map stays as it is. This is what an update of a view costs on a Mac, with 500 lines:

| Content                                         | Nothing changes | The same rows are loaded again | One row changes |
| ----------------------------------------------- | --------------- | ------------------------------ | --------------- |
| `ForEach` with a `MapPolyline`                  | 45 ms           | 49 ms                          | 50 ms           |
| `MapGeometries`                                 | 4 ms            | 5 ms                           | 54 ms           |

A frame lasts 16 ms, or 8 ms with ProMotion. So use a `ForEach` for the rows that have a style of their own, and
`MapGeometries` for the ones that share it.

### In an app of UIKit

A view controller can have the same queries as a view of SwiftUI. Since iOS 26, UIKit calls `updateProperties()` again when
something that it reads changes, so the screen follows the database:

```swift
final class TracksViewController: UIViewController {
    @FetchAll(Track.all, animation: .default) private var tracks
    private let mapView = MKMapView()

    override func updateProperties() {
        super.updateProperties()
        mapView.removeOverlays(mapView.overlays)
        mapView.addOverlay(MKMultiPolyline(tracks.map(\.geometry)))
    }
}
```

Before iOS 26, use `$tracks.publisher`, and receive it on the main queue.

The app of examples has four cases of UIKit:

* [A map](Examples/CaseStudies/iOS/15-UIKit-MapView.swift): all the rows in one overlay, and only the points that the map shows
* [Choose a point](Examples/CaseStudies/iOS/15-UIKit-PointPicker.swift): ask the database while the map moves, but not with
  every movement
* [Record a walk](Examples/CaseStudies/iOS/15-UIKit-WalkRecorder.swift): from the delegate of a `CLLocationManager` to a line
  that the database measures
* [A list](Examples/CaseStudies/iOS/15-UIKit-NearestList.swift): a `UICollectionView` that follows a query

### From a map to the database

* `SearchFrame.region(_:)` searches what a map shows: the `region` of `onMapCameraChange` or of an `MKMapView`
* `Geometry<LineString>(_:)` and `Geometry<Polygon>(_:)` read an `MKPolyline` and an `MKPolygon`, for example the `polyline`
  of the route that `MKDirections` gives. The `Multi` shapes read an `MKMultiPolyline` and an `MKMultiPolygon`
* Before you save them, cut in two parts the ones that cross [the 180° meridian](#the-180-meridian)
* The maps of MapKit end at 85°, so the latitudes beyond it are read as 85°. To read a GeoJSON without that
  limit, use `fromGeoJSON(_:)` and not `MKGeoJSONDecoder`
* It also has all of `SpatiaLiteCoreLocation`, so there is no need to import both

---

## Case Studies

[Examples/CaseStudies](Examples/CaseStudies/README.md) is an app with 64 small examples, one idea each. 44 of them run on
every platform:

* **Getting started**: set up the database, store geometries, a table that already has the latitude and the longitude,
  remove what is not needed any more
* **Measuring**: distances, lengths, areas and coordinate systems
* **Searching**: places inside a radius, in sections, the nearest ones, the ones that a map shows, when a route leaves the
  map, groups on a map, a heat map, the ones near a route, the area that is closest to each one, the route that a track
  follows, both sides of the 180° meridian, what somebody has in front of them
* **Relationships**: contain, cover, touch, intersect, cross, overlap, equal, disjoint
* **Processing**: buffer and union, clipping, simplifying, the squares of a grid that somebody has explored, an area that
  was drawn wrong, what changes between two versions of an area
* **Formats**: GeoJSON, KML and GML, import a GPX file, elevation, roofs and antennas with their elevation, tracks with
  time, both together, if two people met, the time of arrival at each place, where a track stopped, share a hike without
  saying where you live
* **Networks**: a route in a network of streets, the places that are closest on foot, where two people can meet, the
  closest station, a route with stops, a network for cars and another one on foot, the area where you can walk in some
  minutes

The others use what each platform does best:

| Platform | Cases                                                                   |
| -------- | ----------------------------------------------------------------------- |
| iOS      | Record a track, a compass, follow a route, geofences                    |
| UIKit    | A map, choose a point, record a walk, a list that follows a query       |
| watchOS  | Around me, a compass on the wrist, record a hike with elevation         |
| macOS    | Import GeoJSON files, an SQL console, coordinate reference systems      |
| tvOS     | A read-only database inside the app, a city dashboard, a guided tour    |
| visionOS | Districts in 3D, a track in relief, search with an approximate location |

Open `Examples/CaseStudies/CaseStudies.xcodeproj` to run them.

---

## Package Architecture

The package separates the public Swift API from the underlying native spatial implementation:

```text
spatialite-data
│
├── SpatiaLiteData
│   └── Public Swift API
│
├── SpatiaLiteQueries
│   └── Typed spatial queries for StructuredQueries
│
├── SpatiaLiteCoreLocation
│   └── Geometries from the locations of the device
│
├── SpatiaLiteMapKit
│   └── Geometries on a map
│
└── Internals
    └── Native spatial implementation
```

The `Internals` target contains the implementation details required by the public package and keeps the native spatial dependencies behind the package's public API.

---

## Building From Source

Clone the repository:

```bash
git clone https://github.com/agescura/spatialite-data.git
cd spatialite-data
```

Run the tests on the Mac:

```bash
swift test
```

The `StrictDecoding` trait has a test of its own, which only runs with the trait:

```bash
swift test --traits StrictDecoding
```

Or with Xcode for any other platform:

```bash
xcodebuild test \
    -scheme spatialite-data-Package \
    -destination 'platform=iOS Simulator,name=iPhone 17'
```

The `SpatiaLiteQueries` scheme only runs the SQL and WKB tests, which build without the native library:

```bash
xcodebuild test \
    -scheme SpatiaLiteQueries \
    -destination 'platform=iOS Simulator,name=iPhone 17'
```

The SQL snapshot tests do not run on visionOS and watchOS, because swift-snapshot-testing does not build there.

Every pull request is tested on iOS. macOS, tvOS, visionOS and watchOS, and the `StrictDecoding` trait, are tested before a
release, on a Mac or with the `Other platforms` workflow.

### Native library

The native library is not stored in the repository. Swift Package Manager downloads it from the [GitHub release](https://github.com/agescura/spatialite-data/releases) that `Package.swift` points to, and checks its checksum.

`Scripts/build-native.sh` builds it again. It downloads GEOS, PROJ and SpatiaLite, checks their SHA-256, applies the patches of `Scripts` to SpatiaLite, builds them for every platform, writes `.build/native/SpatiaGIS.xcframework.zip` and prints its checksum. It needs Xcode and CMake:

```bash
Scripts/build-native.sh
```

To publish a new build, attach the archive to a release and update the `url` and `checksum` of the `Internals` target in `Package.swift`.

---

## Project Structure

```text
spatialite-data/
│
├── Package.swift
├── Scripts/
│   ├── build-native.sh
│   └── spatialite-*.patch
├── Sources/
│   ├── SpatiaLiteCoreLocation/
│   ├── SpatiaLiteData/
│   │   └── Resources/proj.db
│   ├── SpatiaLiteMapKit/
│   └── SpatiaLiteQueries/
│
├── Tests/
│   ├── SpatiaLiteCoreLocationTests/
│   ├── SpatiaLiteDataTests/
│   ├── SpatiaLiteMainActorTests/
│   ├── SpatiaLiteMapKitTests/
│   ├── SpatiaLiteQueriesTests/
│   └── SpatiaLiteQueriesIntegrationTests/
│
├── Examples/
│   └── CaseStudies/
│
├── LICENSE
├── THIRD_PARTY_NOTICES.md
└── README.md
```

---

## Versioning

SpatiaLiteData follows [Semantic Versioning](https://semver.org/).

### Current version

**0.8.2**

The project is currently in the `0.x` development phase. APIs and package structure may evolve before a `1.0.0` release.

---

## Roadmap

The project is currently focused on providing a reliable native spatial database foundation for Swift applications.

What is done:

* [x] Example application for every platform
* [x] macOS, tvOS, visionOS and watchOS
* [x] Swift spatial API: relations, measures, shapes, networks, tracks with time, and files in GeoJSON, KML, GPX and GML
* [x] Database lifecycle: create, rename and remove tables with geometries in a migration, repair their indexes, and close the
  database
* [x] Test coverage: every shape is compared with SpatiaLite, and the typed queries with plain SQL
* [x] A page of documentation for each product

What is left before `1.0.0`:

* [ ] Documentation in the Swift Package Index
* [ ] Tests on real devices, and with a real iCloud account
* [ ] Stable `1.0.0` API

The roadmap may evolve as the package matures.

---

## Contributing

Contributions are welcome.

If you find a bug, have a feature request or want to improve the project:

1. Open an issue describing the problem or proposal.
2. Fork the repository.
3. Create a feature branch.
4. Make your changes.
5. Run the test suite.
6. Open a pull request.

For larger changes, opening an issue first is recommended so the proposed approach can be discussed.

---

## License

The Swift code of SpatiaLiteData is released under the **MIT License**.

See [LICENSE](LICENSE) for details.

### Third-Party Software

The native library is linked statically into your app, and its components keep their own licenses, which are not all MIT:
GEOS is LGPL 2.1, and SpatiaLite is MPL 1.1, GPL 2.0 or later, or LGPL 2.1 or later. Check their terms before you
distribute an app. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for all of them.

SpatiaLiteData builds on open-source projects including:

* [SpatiaLite](https://www.gaia-gis.it/fossil/libspatialite/index)
* [SQLite](https://www.sqlite.org/)
* [GEOS](https://libgeos.org/)
* [PROJ](https://proj.org/)
* [SQLiteData](https://github.com/pointfreeco/sqlite-data)
* [StructuredQueries](https://github.com/pointfreeco/swift-structured-queries)

The respective licenses and copyright notices of these projects apply to their corresponding components.

---

## Author

Created and maintained by **[@agescura](https://github.com/agescura)**.

---

<p align="center">
  <strong>SpatiaLiteData</strong><br>
  Spatial SQLite for Swift.
</p>

