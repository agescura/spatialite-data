import StructuredQueriesCore

// SQLite calculates an expression again in every place where the SQL has it. Some functions use a geometry several
// times, for example to check it before they measure it, and it can be slow to calculate, like the projection of a long
// line. What has to be calculated in every row goes in a subquery, and the function reads it from there. The subquery
// has no FROM, because SQLite puts the expressions of the others back in the query around them.
//
// The rest stays in its place. A column is already calculated. And a function of values, like the projection of a
// route, is calculated only once in the whole query, but in the subquery SQLite would make a copy of it for every row.
func calculatingOnce(
    _ geometry: QueryFragment,
    _ other: QueryFragment,
    in function: (_ geometry: QueryFragment, _ other: QueryFragment) -> QueryFragment
) -> QueryFragment {
    let sql = function(geometry, other)
    guard !geometry.needsTheRowsOfTheQuery, !other.needsTheRowsOfTheQuery, !sql.isCalculatedOnceToSort else {
        return sql
    }
    var columns: [QueryFragment] = []
    func once(_ expression: QueryFragment, as name: String) -> QueryFragment {
        guard expression.isCalculatedInEveryRow else { return expression }
        columns.append("\(expression) AS \(quote: name)")
        return "\(quote: name)"
    }
    let sqlWithNames = function(once(geometry, as: "g1"), once(other, as: "g2"))
    return columns.isEmpty ? sql : "(SELECT \(sqlWithNames) FROM (SELECT \(columns.joined(separator: ", "))))"
}

func calculatingOnce(
    _ geometry: QueryFragment,
    in function: (_ geometry: QueryFragment) -> QueryFragment
) -> QueryFragment {
    calculatingOnce(geometry, "") { geometry, _ in function(geometry) }
}

extension QueryFragment {
    // The name of a column is always in quotes, and a value never has them.
    fileprivate var isCalculatedInEveryRow: Bool {
        let sql = prepare { _ in "?" }.sql
        return sql.contains("\"") && sql.contains("(")
    }

    // An aggregate without a column, like count(*), and a window function, like lag(…) OVER (…), are about the rows of
    // the query where they are, and the subquery has only one row.
    fileprivate var needsTheRowsOfTheQuery: Bool {
        let letters = UInt8(ascii: "a")...UInt8(ascii: "z")
        return prepare { _ in "?" }.sql.utf8.split { !letters.contains($0 | 0x20) }.contains {
            ["count", "sum", "total", "avg", "over"].contains(Substring($0).lowercased())
        }
    }

    // SQLite calculates only once a function that is in the SELECT and in the ORDER BY, but not if it has values or
    // subqueries. This is better than one call less in every row, unless the call is a projection, which is slow.
    fileprivate var isCalculatedOnceToSort: Bool {
        let (sql, values) = prepare { _ in "?" }
        return values.isEmpty && !sql.contains("SELECT") && !sql.contains("ST_Transform(")
    }
}
