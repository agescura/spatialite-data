import StructuredQueriesCore

// The virtual table only takes the conditions that it knows. With any other one, even a LIMIT, it gives no rows. That is
// why its rows are read first and filtered later.
extension RoutingNetwork {
    /// The cheapest route from one place to another. There is none if they are not connected, if the network does not have
    /// one of them, or if both are the same.
    ///
    /// A place can also come from a query, as `Corner.nearest(1, to: here, within: 200, by: \.location).select(\.id)`.
    public func route<Start: QueryExpression, End: QueryExpression>(
        from start: Start, to end: End
    ) -> SQLQueryExpression<NetworkRoute<Reference>>
    where
        Start.QueryValue: _OptionalPromotable, Start.QueryValue._Optionalized == Node._Optionalized,
        End.QueryValue: _OptionalPromotable, End.QueryValue._Optionalized == Node._Optionalized
    {
        // The geometry says in M how much it costs to get to each of its points.
        SQLQueryExpression(
            """
            \(rows("Role", "Cost", "Geometry", where: #""NodeFrom" = (\#(start)) AND "NodeTo" = (\#(end))"#)) \
            SELECT "Cost", CastToXY("Geometry") FROM "rows" WHERE "Role" = 'Route'
            """
        )
    }

    /// The lines of the cheapest route from one place to another, in the order in which somebody takes them.
    public func steps<Start: QueryExpression, End: QueryExpression>(
        from start: Start, to end: End
    ) -> SQLQueryExpression<NetworkStep<Node>>
    where
        Start.QueryValue: _OptionalPromotable, Start.QueryValue._Optionalized == Node._Optionalized,
        End.QueryValue: _OptionalPromotable, End.QueryValue._Optionalized == Node._Optionalized
    {
        // Without names, the table does not have the column.
        let name: QueryFragment = name == nil ? "NULL" : #""Name""#
        return SQLQueryExpression(
            """
            \(rows(
                "Role", "RouteRow", "LinkRowid", "NodeFrom", "NodeTo", "Cost", as: name,
                where: #""NodeFrom" = (\#(start)) AND "NodeTo" = (\#(end))"#
            )) \
            SELECT "LinkRowid", "NodeFrom", "NodeTo", "Cost", "name" FROM "rows" WHERE "Role" = 'Link' ORDER BY "RouteRow"
            """
        )
    }

    /// The places that are not farther than a cost from another one, the closest first. The place itself is not there.
    public func reachable<Start: QueryExpression>(
        from start: Start, within cost: Double
    ) -> SQLQueryExpression<NetworkPlace<Node, Reference>>
    where Start.QueryValue: _OptionalPromotable, Start.QueryValue._Optionalized == Node._Optionalized {
        // If there are none, it gives a solution without a place.
        SQLQueryExpression(
            """
            \(rows("Role", "NodeTo", "Cost", "Geometry", where: #""NodeFrom" = (\#(start)) AND "Cost" <= \#(cost)"#)) \
            SELECT "NodeTo", "Cost", "Geometry" FROM "rows" \
            WHERE "Role" = 'Solution' AND "NodeTo" IS NOT NULL ORDER BY "Cost", "NodeTo"
            """
        )
    }

    private func rows(_ columns: String..., as name: QueryFragment? = nil, where condition: QueryFragment) -> QueryFragment {
        var names = columns.map { "\(quote: $0)" as QueryFragment }
        if let name { names.append(#"\#(name) AS "name""#) }
        return """
            WITH "rows" AS MATERIALIZED (SELECT \(names.joined(separator: ", ")) FROM \(quote: tableName) WHERE \(condition))
            """
    }
}

/// A route through a network.
public struct NetworkRoute<Reference: StoredReference>: QueryRepresentable, Hashable, Sendable {
    public typealias QueryOutput = Self

    /// What it costs to go through all its lines.
    public var cost: Double
    /// All its lines, as only one.
    public var path: SpatialGeometry<LineString, Reference>

    public init(cost: Double, path: SpatialGeometry<LineString, Reference>) {
        self.cost = cost
        self.path = path
    }

    public init(decoder: inout some QueryDecoder) throws {
        cost = try decoder.required(Double.self)
        path = try decoder.required(SpatialGeometry<LineString, Reference>.self)
    }
}

/// One of the lines of a route.
public struct NetworkStep<Node: QueryRepresentable>: QueryRepresentable {
    public typealias QueryOutput = Self

    /// The `rowid` of the line in its table. It is the primary key, if that is an integer.
    public var rowID: Int
    /// The place where the step starts. If somebody goes through the line from its end, it is the end.
    public var start: Node.QueryOutput
    /// The place where the step ends.
    public var end: Node.QueryOutput
    /// What it costs to go through the line.
    public var cost: Double
    /// The name of the line, if the network has names.
    public var name: String?

    public init(rowID: Int, start: Node.QueryOutput, end: Node.QueryOutput, cost: Double, name: String?) {
        self.rowID = rowID
        self.start = start
        self.end = end
        self.cost = cost
        self.name = name
    }

    public init(decoder: inout some QueryDecoder) throws {
        rowID = try decoder.required(Int.self)
        start = try decoder.required(Node.self)
        end = try decoder.required(Node.self)
        cost = try decoder.required(Double.self)
        name = try decoder.decode(String.self)
    }
}

extension NetworkStep: Equatable where Node.QueryOutput: Equatable {}
extension NetworkStep: Hashable where Node.QueryOutput: Hashable {}
extension NetworkStep: Sendable where Node.QueryOutput: Sendable {}

/// A place of a network that somebody can get to.
public struct NetworkPlace<Node: QueryRepresentable, Reference: StoredReference>: QueryRepresentable {
    public typealias QueryOutput = Self

    /// The place, as the lines that start or end there name it.
    public var node: Node.QueryOutput
    /// What it costs to get there.
    public var cost: Double
    /// Where it is.
    public var location: SpatialGeometry<Point, Reference>

    public init(node: Node.QueryOutput, cost: Double, location: SpatialGeometry<Point, Reference>) {
        self.node = node
        self.cost = cost
        self.location = location
    }

    public init(decoder: inout some QueryDecoder) throws {
        node = try decoder.required(Node.self)
        cost = try decoder.required(Double.self)
        location = try decoder.required(SpatialGeometry<Point, Reference>.self)
    }
}

extension NetworkPlace: Equatable where Node.QueryOutput: Equatable {}
extension NetworkPlace: Hashable where Node.QueryOutput: Hashable {}
extension NetworkPlace: Sendable where Node.QueryOutput: Sendable {}

extension QueryDecoder {
    fileprivate mutating func required<Value: QueryRepresentable>(_ type: Value.Type) throws -> Value.QueryOutput {
        try Value(decoder: &self).queryOutput
    }
}
