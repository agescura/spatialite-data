import Foundation

/// What can go wrong when SpatiaLite starts, or when a geometry column changes.
public enum SpatiaLiteError: Error, Hashable {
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

extension SpatiaLiteError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidConnection: "The connection to the database is closed."
        case .initializationFailed: "SpatiaLite could not reserve its memory."
        case .metadataNotCreated: "SpatiaLite could not create its tables. The console has the reason."
        case .projDatabaseNotOpened(let path): "The file '\(path)' is not a proj.db, or it does not exist."
        case .geometryColumnNotChanged(let function, let table, let column):
            "\(function) failed for the column '\(column)' of the table '\(table)'. The console has the reason."
        case .unknownReferenceSystem(let srid): "SpatiaLite does not know the reference system EPSG:\(srid)."
        }
    }
}
