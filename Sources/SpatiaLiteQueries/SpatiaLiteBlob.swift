import StructuredQueriesCore

/// The bytes of a geometry as SpatiaLite saves them. Reading them is faster than reading the coordinates.
public struct SpatiaLiteBlob<Shape: GeometryShape, Reference: SpatialReference>: SpatialValue, QueryRepresentable, Sendable {
    public typealias Nullability = NotNull

    /// The bytes, which `Geometry(spatiaLiteBlob:)` reads.
    public let bytes: [UInt8]

    public init(decoder: inout some QueryDecoder) throws {
        guard let bytes = try decoder.decode([UInt8].self) else {
            throw QueryDecodingError.missingRequiredColumn
        }
        self.bytes = bytes
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Nullability == NotNull {
    /// The bytes of the geometry, to read them later or to copy them as they are.
    public func blob() -> SQLQueryExpression<SpatiaLiteBlob<QueryValue.Shape, QueryValue.Reference>> {
        SQLQueryExpression(queryFragment)
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Nullability == Nullable {
    /// The bytes of the geometry, to read them later or to copy them as they are.
    public func blob() -> SQLQueryExpression<SpatiaLiteBlob<QueryValue.Shape, QueryValue.Reference>?> {
        SQLQueryExpression(queryFragment)
    }
}
