public enum SpatialiteError: Error {
    case invalidConnection
    case initializationFailed
    /// SpatiaLite could not create its tables. It writes the reason in the console.
    case metadataNotCreated
}
