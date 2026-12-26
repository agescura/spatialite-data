/// What can go wrong when SpatiaLite starts.
public enum SpatialiteError: Error, Hashable {
    /// The connection to the database is closed.
    case invalidConnection
    /// SpatiaLite could not reserve its memory.
    case initializationFailed
    /// SpatiaLite could not create its tables. It writes the reason in the console.
    case metadataNotCreated
    /// The file at the path is not a `proj.db`, or there is none.
    case projDatabaseNotOpened(String)
    /// A function of SpatiaLite could not change a geometry column or its spatial index. It writes the reason in the console.
    case geometryColumnNotChanged(function: String, table: String, column: String)
    /// SpatiaLite does not know the EPSG code.
    case unknownReferenceSystem(Int)
}
