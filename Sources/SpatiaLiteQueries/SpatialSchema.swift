import StructuredQueriesCore

extension Table {
    public static func addGeometryColumn<Shape: ColumnShape, Reference: StoredReference>(
        _ column: KeyPath<TableColumns, TableColumn<Self, SpatialGeometry<Shape, Reference>>>
    ) -> SQLQueryExpression<Bool> {
        SQLQueryExpression(
            """
            SELECT AddGeometryColumn(\(bind: tableName), \(bind: columns[keyPath: column].name), \
            \(raw: Reference.srid.rawValue), \(bind: Shape._columnType), \(bind: Shape._dimension))
            """
        )
    }

    public static func createSpatialIndex<Shape: ColumnShape, Reference: StoredReference>(
        _ column: KeyPath<TableColumns, TableColumn<Self, SpatialGeometry<Shape, Reference>>>
    ) -> SQLQueryExpression<Bool> {
        SQLQueryExpression("SELECT CreateSpatialIndex(\(bind: tableName), \(bind: columns[keyPath: column].name))")
    }
}
