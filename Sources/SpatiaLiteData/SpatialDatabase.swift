import Dependencies
import GRDB
import SQLiteData

/// A database with the functions of SpatiaLite. For `@FetchAll` and `@FetchOne`, set the `defaultDatabase` of
/// SQLiteData instead, with a `Configuration` where you call `installSpatiaLite()`.
public final class SpatialDatabase: @unchecked Sendable {
    private let dbQueue: DatabaseQueue

    /// Opens the file, or creates it if it does not exist.
    public init(path: String, configuration: Configuration = Configuration()) throws {
        var configuration = configuration
        configuration.installSpatiaLite()
        self.dbQueue = try DatabaseQueue(path: path, configuration: configuration)
    }

    /// The database, for a migrator or for `defaultDatabase`.
    public var writer: any DatabaseWriter {
        dbQueue
    }

    /// Reads from the database.
    public func read<T>(
        _ body: (Database) throws -> T
    ) throws -> T {
        try dbQueue.read(body)
    }

    /// Changes the database in a transaction. If the closure throws, nothing changes.
    public func write<T>(
        _ body: (Database) throws -> T
    ) throws -> T {
        try dbQueue.write(body)
    }
}

private enum SpatialDatabaseKey: DependencyKey {
    static let liveValue: SpatialDatabase? = nil
}

extension DependencyValues {
    @available(*, deprecated, message: "Use 'defaultDatabase', the one that '@FetchAll' and '@FetchOne' read.")
    public var spatialDatabase: SpatialDatabase? {
        get { self[SpatialDatabaseKey.self] }
        set { self[SpatialDatabaseKey.self] = newValue }
    }
}
