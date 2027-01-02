import Dependencies
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to compare two versions of an area, as before saving the \
    changes of somebody else.

    Use the picker to choose a new border for the Eixample. The map shows in green what the \
    district would gain, and in red what it would lose. The list has the hectares, and the places \
    that would change their district.

    To accomplish this, `difference(_:)` is called in both directions: the new area without the \
    old one is what it gains, and the old one without the new one is what it loses. \
    `symmetricDifference(_:)` is all that changes, and `union(_:)` all that was in one of the two. \
    They are `nil` if nothing is left, so two versions of the same area have no changes, even if \
    their first corner is another one.
    """

enum NewBorder: String, CaseIterable {
    case same = "The same from another corner"
    case gains = "With a part of Gràcia"
    case loses = "Without Glòries"
    case both = "Both"

    var boundary: Geometry<Polygon> {
        let gains = self == .gains || self == .both
        let loses = self == .loses || self == .both
        let corners = [
            Coordinate(latitude: 41.3965, longitude: 2.1580),
            gains ? Coordinate(latitude: 41.4040, longitude: 2.1580) : nil,
            Coordinate(latitude: 41.4030, longitude: 2.1700),
            Coordinate(latitude: 41.4114, longitude: 2.1744),
            loses ? nil : Coordinate(latitude: 41.4036, longitude: 2.1870),
            Coordinate(latitude: 41.3910, longitude: 2.1805),
            Coordinate(latitude: 41.3870, longitude: 2.1700),
            Coordinate(latitude: 41.3855, longitude: 2.1640),
            Coordinate(latitude: 41.3752, longitude: 2.1700),
            Coordinate(latitude: 41.3750, longitude: 2.1490),
            Coordinate(latitude: 41.3925, longitude: 2.1435),
            Coordinate(latitude: 41.3965, longitude: 2.1580),
        ]
        return Geometry([corners.compactMap(\.self)])
    }
}

@Selection
struct AreaChange: Equatable {
    let old: Geometry<Polygon>
    let gained: Geometry<Surface>?
    let lost: Geometry<Surface>?
    let squareMetersBefore: Double?
    let squareMetersGained: Double?
    let squareMetersLost: Double?
    let squareMetersChanged: Double?
    let squareMetersInAnyOfThem: Double?
}

extension AreaChange {
    var squareMetersAfter: Double {
        (squareMetersBefore ?? 0) + (squareMetersGained ?? 0) - (squareMetersLost ?? 0)
    }

    /// 1 if both areas are the same, and 0 if they have nothing in common.
    var similarity: Double {
        guard let all = squareMetersInAnyOfThem, all > 0 else { return 1 }
        return 1 - (squareMetersChanged ?? 0) / all
    }
}

extension District {
    // The SQL, where `new` is the new border, `old` is "districts"."boundary", and `area(…)` projects a
    // geometry to a system that keeps the areas, and measures it there:
    //
    // SELECT old AS "old",
    //   ST_Difference(new, old) AS "gained", ST_Difference(old, new) AS "lost",
    //   area(old) AS "squareMetersBefore",
    //   area(ST_Difference(new, old)) AS "squareMetersGained",
    //   area(ST_Difference(old, new)) AS "squareMetersLost",
    //   area(ST_SymDifference(old, new)) AS "squareMetersChanged",
    //   area(ST_Union(old, new)) AS "squareMetersInAnyOfThem"
    // FROM "districts"
    // WHERE (("districts"."id") = (2))
    static func change(id: District.ID, to new: Geometry<Polygon>) -> Select<AreaChange, District, ()> {
        District
            .where { $0.id.eq(id) }
            .select {
                let gained = new.difference($0.boundary)
                let lost = $0.boundary.difference(new)
                return AreaChange.Columns(
                    old: $0.boundary,
                    gained: gained.asGeometry(),
                    lost: lost.asGeometry(),
                    squareMetersBefore: $0.boundary.area(),
                    squareMetersGained: gained.area(),
                    squareMetersLost: lost.area(),
                    squareMetersChanged: $0.boundary.symmetricDifference(new).area(),
                    squareMetersInAnyOfThem: $0.boundary.union(new).area()
                )
            }
    }
}

struct BorderReview: FetchKeyRequest {
    static let eixample: District.ID = 2

    var border = NewBorder.both

    struct Value: Equatable, Sendable {
        var change: AreaChange?
        var gainedPlaces: [Place] = []
        var lostPlaces: [Place] = []
    }

    func fetch(_ db: Database) throws -> Value {
        guard let change = try District.change(id: Self.eixample, to: border.boundary).fetchOne(db)
        else { return Value() }
        return Value(
            change: change,
            gainedPlaces: try places(in: border.boundary, butNotIn: change.old, db),
            lostPlaces: try places(in: change.old, butNotIn: border.boundary, db)
        )
    }

    // To look for the places in what changes is not the same: a place on the border of the district, before
    // and after, is also on the border of what changes.
    //
    // SELECT … FROM "places"
    // WHERE ((ST_CoveredBy("places"."location", area) = 1) AND (NOT (ST_CoveredBy("places"."location", other) = 1)))
    // ORDER BY "places"."name"
    private func places(
        in area: Geometry<Polygon>, butNotIn other: Geometry<Polygon>, _ db: Database
    ) throws -> [Place] {
        try Place
            .where { $0.location.isCovered(by: area) && !$0.location.isCovered(by: other) }
            .order(by: \.name)
            .fetchAll(db)
    }
}

struct ChangesView: View {
    @State private var request = BorderReview()
    @Fetch(BorderReview()) private var value = BorderReview.Value()

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            Section {
                Picker("New border", selection: $request.border)
                Map(initialPosition: .region(.barcelona), interactionModes: []) {
                    MapGeometry(value.change?.old)
                        .foregroundStyle(.gray.opacity(0.2))
                        .stroke(.gray)
                    MapGeometry(value.change?.gained)
                        .foregroundStyle(.green.opacity(0.5))
                    MapGeometry(value.change?.lost)
                        .foregroundStyle(.red.opacity(0.5))
                }
                .mapRow()
            }
            if let change = value.change {
                Section("Area") {
                    LabeledContent("Before", value: change.squareMetersBefore ?? 0, format: .hectares)
                    LabeledContent("Gains", value: change.squareMetersGained ?? 0, format: .hectares)
                    LabeledContent("Loses", value: change.squareMetersLost ?? 0, format: .hectares)
                    LabeledContent("After", value: change.squareMetersAfter, format: .hectares)
                    LabeledContent("What is the same") {
                        Text(change.similarity, format: .percent.precision(.fractionLength(0...1)))
                    }
                }
            }
            Section("Places that change") {
                if value.gainedPlaces.isEmpty && value.lostPlaces.isEmpty {
                    Text("None")
                        .foregroundStyle(.secondary)
                }
                ForEach(value.gainedPlaces) { place in
                    LabeledContent(place.name, value: "Comes in")
                }
                ForEach(value.lostPlaces) { place in
                    LabeledContent(place.name, value: "Goes out")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("What has changed")
        .task(id: request) { await requestChanged() }
    }

    private func requestChanged() async {
        await withErrorReporting {
            _ = try await $value.load(request, animation: .default)
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        ChangesView()
    }
}
