import SpatiaLiteQueries
import StructuredQueries

// The tables of more than one suite. SpatialSQLTests does not build for visionOS and watchOS, so they cannot be there.

@Table struct Zone {
    let id: Int
    var geometry: Geometry<Polygon>
}

@Table("savedSpots") struct SavedSpot: Identifiable, Equatable {
    let id: Int
    var name = ""
    var geometry: Geometry<Point>
}
