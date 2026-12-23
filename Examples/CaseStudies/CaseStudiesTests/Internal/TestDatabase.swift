import Dependencies
import Foundation
import SQLiteData

@testable import CaseStudies

/// Reads from a new database, which is deleted at the end.
@discardableResult
func withDatabase<Value>(_ operation: (Database) throws -> Value) throws -> Value {
    try withDatabaseWriter { database in
        try database.read(operation)
    }
}

/// Uses a new database, which is deleted at the end.
@discardableResult
func withDatabaseWriter<Value>(
    _ operation: (any DatabaseWriter) throws -> Value
) throws -> Value {
    try withDependencies {
        try $0.bootstrapDatabase()
    } operation: {
        @Dependency(\.defaultDatabase) var database
        defer { delete(database) }
        return try operation(database)
    }
}

/// Uses a new database, which is deleted at the end.
@discardableResult
func withDatabaseWriter<Value>(
    _ operation: (any DatabaseWriter) async throws -> Value
) async throws -> Value {
    try await withDependencies {
        try $0.bootstrapDatabase()
    } operation: {
        @Dependency(\.defaultDatabase) var database
        defer { delete(database) }
        return try await operation(database)
    }
}

/// Each test creates its own file in the temporary directory, and nothing else deletes it. The test
/// fails if the database cannot be closed, because then a query has left a statement open.
private func delete(_ database: any DatabaseWriter) {
    let path = database.path
    guard path.hasPrefix(URL.temporaryDirectory.path(percentEncoded: false))
    else { return }

    withErrorReporting {
        try database.close()
        for suffix in ["", "-wal", "-shm"] where FileManager.default.fileExists(atPath: path + suffix) {
            try FileManager.default.removeItem(atPath: path + suffix)
        }
    }
}
