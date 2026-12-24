public enum SpatialiteError: Error, Hashable {
    case invalidConnection
    case initializationFailed
    /// SpatiaLite could not create its tables. It writes the reason in the console.
    case metadataNotCreated
    /// SpatiaLite does not know the EPSG code.
    case unknownReferenceSystem(Int)
}
