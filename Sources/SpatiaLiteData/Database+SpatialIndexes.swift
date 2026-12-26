import GRDB

/// The spatial index of a geometry column.
public struct SpatialIndex: Hashable, Sendable {
    /// The table, in lowercase, as SpatiaLite writes it.
    public let table: String
    /// The geometry column, in lowercase.
    public let column: String

    public init(table: String, column: String) {
        self.table = table
        self.column = column
    }
}

extension Database {
    /// The spatial indexes that do not have the same as their tables, so a search can leave out a row.
    ///
    /// SpatiaLite keeps an index up to date with triggers, but some changes go around them. For example, SQLite does not
    /// call them for the row that an `INSERT OR REPLACE` removes.
    ///
    /// It reads all the rows of the tables that have an index.
    public func damagedSpatialIndexes() throws -> [SpatialIndex] {
        try indexedColumns().filter(isDamaged).map { SpatialIndex(table: $0.table, column: $0.name) }
    }

    /// Creates again the spatial indexes that do not have the same as their tables, and gives which ones they are.
    @discardableResult
    public func repairSpatialIndexes() throws -> [SpatialIndex] {
        let damaged = try indexedColumns().filter(isDamaged)
        try inSavepoint {
            for geometry in damaged {
                try dropSpatialIndex(of: geometry.name, in: geometry.table)
                try createSpatialIndex(of: geometry.name, in: geometry.table)
            }
            return .commit
        }
        return damaged.map { SpatialIndex(table: $0.table, column: $0.name) }
    }

    // A table that somebody removed or renamed only with SQL has no rows to compare.
    private func indexedColumns() throws -> [GeometryColumn] {
        try Row.fetchAll(self, sql: "SELECT * FROM geometry_columns WHERE spatial_index_enabled = 1 ORDER BY 1, 2")
            .map(GeometryColumn.init)
            .filter { geometry in
                try tableExists(geometry.table)
                    && columns(in: geometry.table).contains { $0.name.lowercased() == geometry.name.lowercased() }
            }
    }

    // CheckSpatialIndex of SpatiaLite only looks if the rows are there, and not if they are in the right place, and it does
    // not answer if there is no index. The numbers of the index have less precision, so its rectangles are a bit bigger. But
    // the triggers round the coordinates first, so here is the same margin as in the searches.
    private func isDamaged(_ geometry: GeometryColumn) throws -> Bool {
        guard try tableExists(geometry.index) else { return true }
        let (table, index) = (geometry.table.quotedDatabaseIdentifier, geometry.index.quotedDatabaseIdentifier)
        let column = "t.\(geometry.name.quotedDatabaseIdentifier)"
        return try Bool.fetchOne(
            self,
            sql: """
                SELECT (SELECT count(*) FROM \(table) AS t WHERE \(column) IS NOT NULL) <> (SELECT count(*) FROM \(index))
                OR EXISTS (
                    SELECT 1 FROM \(table) AS t LEFT JOIN \(index) AS i ON i.pkid = t.rowid
                    WHERE \(column) IS NOT NULL AND NOT ifnull(
                        i.xmin <= MbrMinX(\(column)) + 1e-7 AND i.xmax >= MbrMaxX(\(column)) - 1e-7
                        AND i.ymin <= MbrMinY(\(column)) + 1e-7 AND i.ymax >= MbrMaxY(\(column)) - 1e-7,
                        0
                    )
                )
                """
        ) == true
    }
}
