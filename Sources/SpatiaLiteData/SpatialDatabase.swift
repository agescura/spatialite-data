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

    /// Reads from the database, without stopping the thread while it waits.
    public func read<T: Sendable>(
        _ body: @escaping @Sendable (Database) throws -> T
    ) async throws -> T {
        try await dbQueue.read(body)
    }

    /// Changes the database in a transaction, without stopping the thread while it waits. If the closure throws, nothing
    /// changes.
    public func write<T: Sendable>(
        _ body: @escaping @Sendable (Database) throws -> T
    ) async throws -> T {
        try await dbQueue.write(body)
    }

    /// Closes the file, for example to move it or to replace it with a copy. After that, it can no longer be used.
    ///
    /// Without it, the file closes when nobody has the database.
    public func close() throws {
        try dbQueue.close()
    }
}
