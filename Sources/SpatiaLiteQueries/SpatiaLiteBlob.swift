import StructuredQueriesCore

public struct SpatiaLiteBlob<Shape: GeometryShape, Reference: SpatialReference>: SpatialValue, QueryRepresentable, Sendable {
    public typealias Nullability = NotNull

    public let bytes: [UInt8]

    public init(decoder: inout some QueryDecoder) throws {
        guard let bytes = try decoder.decode([UInt8].self) else {
            throw QueryDecodingError.missingRequiredColumn
        }
        self.bytes = bytes
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Nullability == NotNull {
    public func blob() -> SQLQueryExpression<SpatiaLiteBlob<QueryValue.Shape, QueryValue.Reference>> {
        SQLQueryExpression(queryFragment)
    }
}

extension QueryExpression where QueryValue: SpatialValue, QueryValue.Nullability == Nullable {
    public func blob() -> SQLQueryExpression<SpatiaLiteBlob<QueryValue.Shape, QueryValue.Reference>?> {
        SQLQueryExpression(queryFragment)
    }
}
