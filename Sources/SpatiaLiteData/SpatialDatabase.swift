import Dependencies
import GRDB
import SQLiteData

public final class SpatialDatabase: @unchecked Sendable {
    private let dbQueue: DatabaseQueue

    public init(path: String, configuration: Configuration = Configuration()) throws {
        var configuration = configuration
        configuration.installSpatiaLite()
        self.dbQueue = try DatabaseQueue(path: path, configuration: configuration)
    }

    public var writer: any DatabaseWriter {
        dbQueue
    }

    public func read<T>(
        _ body: (Database) throws -> T
    ) throws -> T {
        try dbQueue.read(body)
    }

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
