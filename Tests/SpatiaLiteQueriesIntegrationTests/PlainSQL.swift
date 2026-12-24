import GRDB
import SQLiteData
import Testing

/// The plain SQL answers what the typed query promises. It is not a copy of the SQL the library generates.
func expectSameRows<each Value: QueryRepresentable>(
    _ query: some StructuredQueriesCore.Statement<(repeat each Value)>,
    _ sql: String,
    in database: any DatabaseReader,
    sourceLocation: SourceLocation = #_sourceLocation
) throws where repeat (each Value).QueryOutput: DatabaseValueConvertible {
    let typedRows = try database.read { db in
        try query.fetchAll(db).map { (row: (repeat (each Value).QueryOutput)) in
            var values: [DatabaseValue] = []
            repeat values.append((each row).databaseValue)
            return values
        }
    }
    let plainRows = try database.read { try Row.fetchAll($0, sql: sql) }
    let columns = try #require(plainRows.first, sourceLocation: sourceLocation).columnNames
    for (index, column) in columns.enumerated() {
        let typed = typedRows.map { $0[index] }
        let plain = plainRows.map { Array($0.databaseValues)[index] }
        #expect(typed.elementsEqual(plain, by: isClose), "\(column)", sourceLocation: sourceLocation)
        #expect(plain.contains { !$0.isNull }, "\(column)", sourceLocation: sourceLocation)
    }
}

private func isClose(_ lhs: DatabaseValue, _ rhs: DatabaseValue) -> Bool {
    if case .double(let lhs) = lhs.storage, case .double(let rhs) = rhs.storage {
        return abs(lhs - rhs) < 1e-6
    }
    return lhs == rhs
}
