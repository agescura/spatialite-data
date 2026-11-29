import SpatiaGIS

final class SpatialiteCache: @unchecked Sendable {
    let pointer: UnsafeMutableRawPointer

    init() throws {
        guard let pointer = spatialite_alloc_connection() else {
            throw SpatialiteError.initializationFailed
        }
        self.pointer = pointer
    }

    deinit {
        spatialite_cleanup_ex(pointer)
    }
}
