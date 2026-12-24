import StructuredQueriesCore

extension Table {
    /// Adds the column of a geometry to a table that exists.
    ///
    /// The rows that are already in the table have no geometry. If there can be some, declare the property optional.
    public static func addGeometryColumn<Value: SpatialValue>(
        _ column: KeyPath<TableColumns, TableColumn<Self, Value>>
    ) -> SQLQueryExpression<Bool> where Value.Shape: ColumnShape, Value.Reference: StoredReference {
        SQLQueryExpression(
            """
            SELECT AddGeometryColumn(\(bind: tableName), \(bind: columns[keyPath: column].name), \
            \(raw: Value.Reference.srid.rawValue), \(bind: Value.Shape._columnType), \(bind: Value.Shape._dimension))
            """
        )
    }

    /// Adds the spatial index that the searches need to the column of a geometry.
    public static func createSpatialIndex<Value: SpatialValue>(
        _ column: KeyPath<TableColumns, TableColumn<Self, Value>>
    ) -> SQLQueryExpression<Bool> where Value.Shape: ColumnShape, Value.Reference: StoredReference {
        SQLQueryExpression("SELECT CreateSpatialIndex(\(bind: tableName), \(bind: columns[keyPath: column].name))")
    }
}
