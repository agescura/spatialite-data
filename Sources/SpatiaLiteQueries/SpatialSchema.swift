import Foundation
import StructuredQueriesCore

extension Table {
    /// Adds the column of a geometry to a table that exists.
    ///
    /// The rows that are already in the table have no geometry. If there can be some, declare the property optional.
    ///
    /// It gives `false` if the table already has the column, and throws a `SpatialSchemaError` if it cannot be added.
    public static func addGeometryColumn<Value: SpatialValue>(
        _ column: KeyPath<TableColumns, TableColumn<Self, Value>>
    ) -> SQLQueryExpression<SpatialSchemaChange> where Value.Shape: ColumnShape, Value.Reference: StoredReference {
        let name = columns[keyPath: column].name
        let srid: QueryFragment = "\(raw: Value.Reference.srid.rawValue)"
        return schemaChange(
            "AddGeometryColumn",
            """
            \(bind: tableName), \(bind: name), \(srid), \(bind: Value.Shape._columnType), \(bind: Value.Shape._dimension)
            """,
            isDone: #""srid" = \#(srid) AND "geometry_type" = \#(raw: Value.Shape._wkbType)"#,
            column: name
        )
    }

    /// Adds the spatial index that the searches need to the column of a geometry.
    ///
    /// It gives `false` if the column already has the index, and throws a `SpatialSchemaError` if it cannot be created.
    public static func createSpatialIndex<Value: SpatialValue>(
        _ column: KeyPath<TableColumns, TableColumn<Self, Value>>
    ) -> SQLQueryExpression<SpatialSchemaChange> where Value.Shape: ColumnShape, Value.Reference: StoredReference {
        let name = columns[keyPath: column].name
        return schemaChange(
            "CreateSpatialIndex",
            "\(bind: tableName), \(bind: name)",
            isDone: #""spatial_index_enabled" = 1"#,
            column: name
        )
    }

    // SpatiaLite answers 0 or -1 if it cannot do the change, and also 0 if there is nothing to do.
    private static func schemaChange(
        _ function: String, _ arguments: QueryFragment, isDone: QueryFragment, column: String
    ) -> SQLQueryExpression<SpatialSchemaChange> {
        SQLQueryExpression(
            """
            SELECT CASE \
            WHEN EXISTS (\
            SELECT 1 FROM "geometry_columns" \
            WHERE "f_table_name" = lower(\(bind: tableName)) AND "f_geometry_column" = lower(\(bind: column)) \
            AND \(isDone)\
            ) THEN 0 \
            WHEN \(raw: function)(\(arguments)) = 1 THEN 1 \
            END, \(bind: function), \(bind: tableName), \(bind: column)
            """
        )
    }
}

/// If a change in the schema was needed: `false` if it was already done.
public struct SpatialSchemaChange: QueryRepresentable {
    public let queryOutput: Bool

    public init(queryOutput: Bool) {
        self.queryOutput = queryOutput
    }

    public init(decoder: inout some QueryDecoder) throws {
        let isNeeded = try decoder.decode(Bool.self)
        let function = try decoder.decode(String.self) ?? ""
        let table = try decoder.decode(String.self) ?? ""
        let column = try decoder.decode(String.self) ?? ""
        guard let isNeeded else { throw SpatialSchemaError(function: function, table: table, column: column) }
        queryOutput = isNeeded
    }
}

/// A geometry column that cannot be added, or a spatial index that cannot be created.
///
/// The table or the column may not exist, or the table may have a column with the same name and another type. SpatiaLite
/// writes the reason in the console.
public struct SpatialSchemaError: Error, Equatable {
    /// The function of SpatiaLite, as `AddGeometryColumn`.
    public let function: String
    /// The table that had to change.
    public let table: String
    /// The column that had to change.
    public let column: String

    public init(function: String, table: String, column: String) {
        self.function = function
        self.table = table
        self.column = column
    }
}

extension SpatialSchemaError: LocalizedError {
    public var errorDescription: String? {
        "\(function) failed for the column '\(column)' of the table '\(table)'. The console has the reason."
    }
}
