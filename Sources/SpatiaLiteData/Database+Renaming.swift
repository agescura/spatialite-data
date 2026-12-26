import GRDB

// These functions also take names, for the same reason as the ones that remove a column.
extension Database {
    /// Gives another name to a table that has geometry columns, and keeps their spatial indexes.
    ///
    /// Do not rename it only with `ALTER TABLE`: SpatiaLite would still know the old name, and the searches would not find
    /// the index. If that has already happened, this function repairs the table.
    ///
    /// The foreign keys of the other tables, the views and the triggers follow the new name, also in a migration, where GRDB
    /// has no foreign keys.
    ///
    /// A network of its lines has the name of the table in its own, so create it again.
    ///
    /// It gives `false` if there is no table with the old name.
    @discardableResult
    public func renameSpatialTable(_ table: String, to newName: String) throws -> Bool {
        let geometries = try geometryColumns(of: table)
        var isRenamed = false
        try inSavepoint {
            clearSchemaCache()
            if !geometries.isEmpty, try !tableExists(table), try tableExists(newName) {
                // SpatiaLite needs the table to remove its triggers. The views can still have the old name, and then only this
                // way works.
                try rename(newName, to: table, onlyTheTable: true)
            }
            guard try tableExists(table) else { return .commit }
            for geometry in geometries { try discard(geometry) }
            try rename(table, to: newName, onlyTheTable: false)
            for geometry in geometries { try recover(geometry, table: newName, column: geometry.name) }
            isRenamed = true
            return .commit
        }
        return isRenamed
    }

    /// Gives another name to a geometry column, and keeps its spatial index.
    ///
    /// Do not rename it only with `ALTER TABLE`: SpatiaLite would still know the old name, and the searches would not find
    /// the index. If that has already happened, this function repairs the column.
    ///
    /// It gives `false` if the table does not have the column.
    @discardableResult
    public func renameGeometryColumn(_ column: String, to newName: String, in table: String) throws -> Bool {
        guard let geometry = try geometryColumn(column, of: table) else { return false }
        try inSavepoint {
            clearSchemaCache()
            let names = try Set(columns(in: table).map { $0.name.lowercased() })
            if !names.contains(column.lowercased()), names.contains(newName.lowercased()) {
                try rename(newName, to: column, in: table)
            }
            try discard(geometry)
            try rename(column, to: newName, in: table)
            try recover(geometry, table: table, column: newName)
            return .commit
        }
        return true
    }

    // The SQLite of Apple only changes the name of the table, unless this pragma says another thing.
    private func rename(_ table: String, to newName: String, onlyTheTable: Bool) throws {
        let isLegacy = try Bool.fetchOne(self, sql: "PRAGMA legacy_alter_table") ?? false
        try execute(sql: "PRAGMA legacy_alter_table = \(onlyTheTable)")
        defer { try? execute(sql: "PRAGMA legacy_alter_table = \(isLegacy)") }
        try execute(sql: "ALTER TABLE \(table.quotedDatabaseIdentifier) RENAME TO \(newName.quotedDatabaseIdentifier)")
        clearSchemaCache()
    }

    private func rename(_ column: String, to newName: String, in table: String) throws {
        try execute(
            sql: """
                ALTER TABLE \(table.quotedDatabaseIdentifier) \
                RENAME COLUMN \(column.quotedDatabaseIdentifier) TO \(newName.quotedDatabaseIdentifier)
                """
        )
        clearSchemaCache()
    }

    // RenameTable and RenameColumn of SpatiaLite do all of this, but they fail in a transaction that has foreign keys, and
    // without them, the references of the other tables keep the old name.
    private func discard(_ geometry: GeometryColumn) throws {
        try dropSpatialIndex(of: geometry.name, in: geometry.table)
        try forget(geometry)
        let isDiscarded = try Bool.fetchOne(
            self, sql: "SELECT DiscardGeometryColumn(?, ?)", arguments: [geometry.table, geometry.name]
        )
        guard isDiscarded == true else {
            throw SpatiaLiteError.geometryColumnNotChanged(
                function: "DiscardGeometryColumn", table: geometry.table, column: geometry.name
            )
        }
    }

    private func recover(_ geometry: GeometryColumn, table: String, column: String) throws {
        let isRecovered = try Bool.fetchOne(
            self,
            sql: "SELECT RecoverGeometryColumn(?, ?, ?, ?, ?)",
            arguments: [table, column, geometry.srid, geometry.shape, geometry.dimensions]
        )
        guard isRecovered == true else {
            throw SpatiaLiteError.geometryColumnNotChanged(function: "RecoverGeometryColumn", table: table, column: column)
        }
        guard geometry.isIndexed else { return }
        try createSpatialIndex(of: column, in: table)
    }
}

extension GeometryColumn {
    fileprivate var shape: String? {
        let shapes = [
            "GEOMETRY", "POINT", "LINESTRING", "POLYGON", "MULTIPOINT", "MULTILINESTRING", "MULTIPOLYGON", "GEOMETRYCOLLECTION",
        ]
        guard let type, shapes.indices.contains(type % 1_000) else { return nil }
        return shapes[type % 1_000]
    }

    fileprivate var dimensions: String? {
        let dimensions = ["XY", "XYZ", "XYM", "XYZM"]
        guard let type, dimensions.indices.contains(type / 1_000) else { return nil }
        return dimensions[type / 1_000]
    }
}
