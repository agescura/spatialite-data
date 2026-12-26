# ``SpatiaLiteData``

SpatiaLite for the databases of GRDB and SQLiteData.

## Overview

Every connection of a database needs the functions of SpatiaLite, and every database needs its tables:

```swift
import SpatiaLiteData
import SQLiteData

var configuration = Configuration()
configuration.installSpatiaLite()
let database = try DatabasePool(path: path, configuration: configuration)
try database.write { db in
    try db.initializeSpatialMetadata(.wgs84)
}
```

After that, a query can use any function of SpatiaLite. To write the queries in Swift and not in strings, use the
`SpatiaLiteQueries` product.

To remove a geometry column in a migration, use `dropGeometryColumn(_:from:)`, and not only `ALTER TABLE`. For a whole table,
use `dropSpatialTable(_:)`.

## Topics

### Creating the tables

- ``ReferenceSystems``

### Errors

- ``SpatiaLiteError``
