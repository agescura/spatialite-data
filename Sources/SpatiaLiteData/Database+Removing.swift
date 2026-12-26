import GRDB

// These functions take names and not key paths, because a migration that removes a column cannot depend on a type that has
// lost it.
extension Database {
    /// Removes a geometry column from a table, with its spatial index and its data.
    ///
    /// Do not remove it only with `ALTER TABLE`: the triggers of SpatiaLite would still be there, and no row could be
    /// inserted. If that has already happened, this function repairs the table.
    ///
    /// It gives `false` if the table does not have the column.
    @discardableResult
    public func dropGeometryColumn(_ column: String, from table: String) throws -> Bool {
        guard let geometry = try geometryColumn(column, of: table) else { return false }
        let (quotedTable, quotedColumn) = (table.quotedDatabaseIdentifier, column.quotedDatabaseIdentifier)
        try inSavepoint {
            // GRDB does not know the column if a function of SpatiaLite has just added it.
            clearSchemaCache()
            if try !columns(in: table).contains(where: { $0.name.lowercased() == column.lowercased() }) {
                // DiscardGeometryColumn does nothing without the column.
                try execute(sql: "ALTER TABLE \(quotedTable) ADD COLUMN \(quotedColumn) BLOB")
            }
            try dropSpatialIndex(of: column, in: table)
            try forget(geometry)
            _ = try Row.fetchAll(self, sql: "SELECT DiscardGeometryColumn(?, ?)", arguments: [table, column])
            clearSchemaCache()
            try execute(sql: "ALTER TABLE \(quotedTable) DROP COLUMN \(quotedColumn)")
            return .commit
        }
        return true
    }

    /// Removes the spatial index of a geometry column. The searches that need it throw from then on.
    ///
    /// It gives `false` if the column does not have the index.
    @discardableResult
    public func dropSpatialIndex(of column: String, in table: String) throws -> Bool {
        guard let geometry = try geometryColumn(column, of: table) else { return false }
        try inSavepoint {
            if geometry.isIndexed {
                _ = try Row.fetchAll(self, sql: "SELECT DisableSpatialIndex(?, ?)", arguments: [table, column])
            }
            // SpatiaLite leaves the table of the index there, without any use.
            try drop(geometry.index)
            return .commit
        }
        return geometry.isIndexed
    }

    /// Removes a table that has geometry columns, with all its rows and its spatial indexes.
    ///
    /// Do not remove it only with `DROP TABLE`: SpatiaLite would still know its geometry columns, and another table with the
    /// same name could not have them. If that has already happened, this function removes what is left.
    ///
    /// It gives `false` if there is nothing to remove.
    @discardableResult
    public func dropSpatialTable(_ table: String) throws -> Bool {
        let geometries = try geometryColumns(of: table)
        var isDropped = !geometries.isEmpty
        try inSavepoint {
            for geometry in geometries { try forget(geometry) }
            if try drop(table) { isDropped = true }
            for geometry in geometries {
                try drop(geometry.index)
                try execute(
                    sql: "DELETE FROM geometry_columns WHERE f_table_name = ? AND f_geometry_column = ?",
                    arguments: [geometry.table, geometry.name]
                )
            }
            return .commit
        }
        return isDropped
    }

    // With a 1, it is not an error that the table does not exist.
    @discardableResult
    private func drop(_ table: String) throws -> Bool {
        defer { clearSchemaCache() }
        return try Bool.fetchOne(self, sql: "SELECT DropTable(NULL, ?, 1)", arguments: [table]) == true
    }

    // The foreign keys do this, but a migration does not have them, and then it fails because of these rows.
    private func forget(_ geometry: GeometryColumn) throws {
        for name in ["statistics", "field_infos", "time", "auth"] where try tableExists("geometry_columns_\(name)") {
            try execute(
                sql: "DELETE FROM geometry_columns_\(name) WHERE f_table_name = ? AND f_geometry_column = ?",
                arguments: [geometry.table, geometry.name]
            )
        }
    }

    private func geometryColumn(_ column: String, of table: String) throws -> GeometryColumn? {
        try geometryColumns(of: table).first { $0.name.lowercased() == column.lowercased() }
    }

    private func geometryColumns(of table: String) throws -> [GeometryColumn] {
        try Row.fetchAll(
            self,
            sql: """
                SELECT f_table_name, f_geometry_column, spatial_index_enabled FROM geometry_columns
                WHERE lower(f_table_name) = lower(?)
                """,
            arguments: [table]
        )
        .map { GeometryColumn(table: $0[0], name: $0[1], isIndexed: $0[2] == 1) }
    }
}

/// A column that SpatiaLite knows. It writes the names in lowercase.
private struct GeometryColumn {
    let table: String
    let name: String
    let isIndexed: Bool

    var index: String { "idx_\(table)_\(name)" }
}
