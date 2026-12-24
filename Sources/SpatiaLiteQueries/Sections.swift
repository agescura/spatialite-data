import StructuredQueriesCore

extension QueryExpression where QueryValue: _OptionalPromotable, QueryValue._Optionalized == Double? {
    /// The smallest of these numbers that is not less than this one, or `NULL` if there is none. It groups the rows in
    /// sections: with 250 and 1,000 meters, a place at 180 meters goes with the ones at 250 or less.
    public func roundedUp(to limits: [Double]) -> SQLQueryExpression<Double?> {
        guard !limits.isEmpty else { return SQLQueryExpression("NULL") }
        let cases = limits.sorted().map { limit in "WHEN \"value\" <= \(limit) THEN \(limit)" as QueryFragment }
        // A distance is slow, and the subquery calculates it only once.
        return SQLQueryExpression(
            "(SELECT CASE \(cases.joined(separator: " ")) END FROM (SELECT \(self) AS \"value\"))"
        )
    }
}
