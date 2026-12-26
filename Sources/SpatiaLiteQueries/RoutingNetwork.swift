import Foundation
import StructuredQueriesCore

/// A network of lines that meet at their ends, for example the streets of a city, to find the way from one place to
/// another without a server.
///
/// Declare it next to the table, and create it when the table has its rows:
///
/// ```swift
/// extension Street {
///     static let network = Street.network(from: \.startID, to: \.endID, path: \.path, cost: \.minutes, name: \.name)
/// }
///
/// _ = try Street.network.create().fetchOne(db)
/// ```
public struct RoutingNetwork<Node: QueryBindable & _OptionalPromotable, Reference: StoredReference>: Sendable {
    /// The virtual table with the network, as `routing_streets_network`. SpatiaLite keeps its data in another one, whose
    /// name ends in `_data`. Do not give those names to other tables, because `create()` replaces them.
    public let tableName: String
    let lines: String
    let start: String
    let end: String
    let path: String
    let cost: String?
    let name: String?
    let isTwoWay: Bool
}

extension Table {
    /// The network that the lines of the table make. It has to be created before it can be used.
    ///
    /// - Parameters:
    ///   - id: What makes this network different from the others of the same table, for example `"driving"`.
    ///   - start: The place where a line starts, as a number or a text. It has to be the same for all the lines that start
    ///     or end there.
    ///   - end: The place where a line ends.
    ///   - path: The line, from its start to its end.
    ///   - cost: What it costs to go through the line, for example the minutes. It has to be more than 0. Without it, it is
    ///     the length in meters.
    ///   - name: The name of the line, which has to be there in every row.
    ///   - isTwoWay: If the lines also go from their end to their start. If only some of them do, pass `false`, and add
    ///     another row for the way back.
    public static func network<Node: QueryBindable & _OptionalPromotable, Path: SpatialValue>(
        _ id: String = "network",
        from start: KeyPath<TableColumns, TableColumn<Self, Node>>,
        to end: KeyPath<TableColumns, TableColumn<Self, Node>>,
        path: KeyPath<TableColumns, TableColumn<Self, Path>>,
        cost: KeyPath<TableColumns, TableColumn<Self, Double>>? = nil,
        name: KeyPath<TableColumns, TableColumn<Self, String>>? = nil,
        isTwoWay: Bool = true
    ) -> RoutingNetwork<Node, Path.Reference> where Path.Shape: SingleLine, Path.Reference: StoredReference {
        RoutingNetwork(
            tableName: "routing_\(tableName)_\(id)",
            lines: tableName,
            start: columns[keyPath: start].name,
            end: columns[keyPath: end].name,
            path: columns[keyPath: path].name,
            cost: cost.map { columns[keyPath: $0].name },
            name: name.map { columns[keyPath: $0].name },
            isTwoWay: isTwoWay
        )
    }
}

extension RoutingNetwork {
    /// Creates the network, or creates it again if it exists.
    ///
    /// The network is a copy of the lines: if they change, create it again. Do it in a transaction, as the one of
    /// `database.write`. If it fails, for example because a cost is 0, the error says why and the transaction brings the
    /// earlier network back.
    ///
    /// It throws a `RoutingNetworkError` if the table has no lines.
    public func create() -> SQLQueryExpression<RoutingNetworkCreation> {
        func text(_ name: String?) -> QueryFragment {
            name.map { "\(bind: $0)" } ?? "NULL"
        }
        // CreateRouting crashes if the table has no rows. This statement cannot read a table to know it, because SQLite
        // does not drop the earlier network while somebody reads. GetLayerExtent does it on its own, and with a 1 it does
        // not remember the rows that were there before.
        return SQLQueryExpression(
            """
            SELECT CASE WHEN GetLayerExtent(\(bind: lines), \(bind: path), 1) IS NOT NULL THEN CreateRouting(\
            \(bind: "\(tableName)_data"), \(bind: tableName), \(bind: lines), \
            \(bind: start), \(bind: end), \(bind: path), \(text(cost)), \(text(name)), \
            1, \(raw: isTwoWay ? 1 : 0), NULL, NULL, 1) END, \(bind: lines)
            """
        )
    }

    /// Removes the network, and not the lines. It gives `false` if there was none.
    public func drop() -> SQLQueryExpression<Bool> {
        // With a 1, it is not an error that the table does not exist.
        SQLQueryExpression(
            """
            SELECT DropTable(NULL, \(bind: tableName), 1) + DropTable(NULL, \(bind: "\(tableName)_data"), 1) > 0
            """
        )
    }
}

/// That a network was created. It is always `true`, because it throws if it cannot be.
public struct RoutingNetworkCreation: QueryRepresentable {
    public let queryOutput: Bool

    public init(queryOutput: Bool) {
        self.queryOutput = queryOutput
    }

    public init(decoder: inout some QueryDecoder) throws {
        let isCreated = try decoder.decode(Bool.self)
        let table = try decoder.decode(String.self) ?? ""
        guard isCreated == true else { throw RoutingNetworkError(table: table) }
        queryOutput = true
    }
}

/// A network that cannot be created because there are no lines.
public struct RoutingNetworkError: Error, Equatable {
    /// The table without lines.
    public let table: String

    public init(table: String) {
        self.table = table
    }
}

extension RoutingNetworkError: LocalizedError {
    public var errorDescription: String? {
        "There is no network without lines, and the table '\(table)' has none."
    }
}
