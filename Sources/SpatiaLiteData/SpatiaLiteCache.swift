import SpatiaGIS

final class SpatiaLiteCache: @unchecked Sendable {
    let pointer: UnsafeMutableRawPointer

    init() throws {
        guard let pointer = spatialite_alloc_connection() else {
            throw SpatiaLiteError.initializationFailed
        }
        self.pointer = pointer
    }

    deinit {
        spatialite_cleanup_ex(pointer)
    }
}
