import SpatiaLiteQueries
import SQLiteData

@Table struct Track: Identifiable, Equatable {
    let id: Int
    var name = ""
    var geometry: Geometry<MultiLineString>
}

@Table("savedSpots") struct SavedSpot: Identifiable, Equatable {
    let id: Int
    var name = ""
    var geometry: Geometry<Point>
}

@Selection struct TrackShape: Equatable {
    let id: Int
    let geoJSON: String
}
