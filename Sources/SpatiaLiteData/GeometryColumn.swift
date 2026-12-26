import GRDB

/// A column that SpatiaLite knows. It writes the names in lowercase.
struct GeometryColumn {
    let table: String
    let name: String
    let isIndexed: Bool
    let srid: Int?
    /// The code of the shape, with 1,000 more if it has elevation, 2,000 with measures, and 3,000 with both. The databases of
    /// the versions of SpatiaLite before 4.0 do not have it.
    let type: Int?

    var index: String { "idx_\(table)_\(name)" }
}

extension Database {
    func geometryColumn(_ column: String, of table: String) throws -> GeometryColumn? {
        try geometryColumns(of: table).first { $0.name.lowercased() == column.lowercased() }
    }

    func geometryColumns(of table: String) throws -> [GeometryColumn] {
        try Row.fetchAll(self, sql: "SELECT * FROM geometry_columns WHERE lower(f_table_name) = lower(?)", arguments: [table])
            .map(GeometryColumn.init)
    }

    // It answers -1 if it cannot create the index.
    func createSpatialIndex(of column: String, in table: String) throws {
        let isCreated = try Bool.fetchOne(self, sql: "SELECT CreateSpatialIndex(?, ?) = 1", arguments: [table, column])
        guard isCreated == true else {
            throw SpatiaLiteError.geometryColumnNotChanged(function: "CreateSpatialIndex", table: table, column: column)
        }
    }

    // With a 1, it is not an error that the table does not exist.
    @discardableResult
    func drop(_ table: String) throws -> Bool {
        defer { clearSchemaCache() }
        return try Bool.fetchOne(self, sql: "SELECT DropTable(NULL, ?, 1)", arguments: [table]) == true
    }

    // The foreign keys do this, but a migration does not have them, and then it fails because of these rows.
    func forget(_ geometry: GeometryColumn) throws {
        for name in ["statistics", "field_infos", "time", "auth"] where try tableExists("geometry_columns_\(name)") {
            try execute(
                sql: "DELETE FROM geometry_columns_\(name) WHERE f_table_name = ? AND f_geometry_column = ?",
                arguments: [geometry.table, geometry.name]
            )
        }
    }
}

extension GeometryColumn {
    init(_ row: Row) {
        self.init(
            table: row["f_table_name"],
            name: row["f_geometry_column"],
            isIndexed: row["spatial_index_enabled"] == 1,
            srid: row["srid"],
            type: row.hasColumn("geometry_type") ? row["geometry_type"] : nil
        )
    }
}
