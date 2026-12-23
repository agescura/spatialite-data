#if os(macOS)
    import Dependencies
    import Foundation
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI

    private let readMe = """
        This case study demonstrates that the coordinates and the measures depend on the coordinate \
        reference system, and how to find the right one.

        Search by name or by number, for example “UTM 31N” or “3857”, and select a system. The panel \
        on the right shows where Plaça de Catalunya is in that system, and how far Casa Batlló is \
        when you measure in it. Compare it with the distance on the ground: 25831 is made for \
        Catalonia and is almost right, while 3857, the one of the maps on the web, adds a third.

        To accomplish this, the table `spatial_ref_sys`, which SpatiaLite fills with more than 6,000 \
        systems, is a `@Table` like any other. The system is only known when you select it, so \
        `ST_Transform` is written with `#sql`. When you know the system as you write the code, \
        conform a type to `StoredReference`, like `ETRS89UTM31N` in the case study about areas. Then \
        `SpatialGeometry<Point, ETRS89UTM31N>` has its coordinates in 25831, and the compiler does \
        not let you mix it with the others.
        """

    @Table("spatial_ref_sys")
    struct ReferenceSystem: Identifiable, Equatable {
        @Column("srid", primaryKey: true)
        let id: Int
        @Column("ref_sys_name")
        let name: String
        @Column("proj4text")
        let definition: String
    }

    extension ReferenceSystem {
        // The SQL for "UTM 31N":
        //
        // SELECT "spatial_ref_sys"."srid", "spatial_ref_sys"."ref_sys_name",
        //   "spatial_ref_sys"."proj4text"
        // FROM "spatial_ref_sys"
        // WHERE ((("spatial_ref_sys"."ref_sys_name" LIKE '%UTM%'))
        //   OR ((CAST("spatial_ref_sys"."srid" AS TEXT)) = ('UTM')))
        //   AND ((("spatial_ref_sys"."ref_sys_name" LIKE '%31N%'))
        //   OR ((CAST("spatial_ref_sys"."srid" AS TEXT)) = ('31N')))
        // ORDER BY "spatial_ref_sys"."srid"
        static func searching(_ text: String) -> SelectOf<ReferenceSystem> {
            text
                .split(separator: " ")
                .reduce(ReferenceSystem.order(by: \.id)) { query, word in
                    query.where {
                        $0.name.like("%\(word)%") || $0.id.cast(as: String.self).eq(String(word))
                    }
                }
        }

        var unit: String {
            if definition.contains("+proj=longlat") { return "°" }
            let unit = definition.split(separator: " ").first { $0.hasPrefix("+units=") }
            return unit.map { String($0.dropFirst("+units=".count)) } ?? ""
        }
    }

    @Selection
    struct SystemMeasure: Equatable {
        let x: Double?
        let y: Double?
        let distance: Double?
        let distanceOnTheGround: Double
        /// The `longitude` has the meters to the east, and the `latitude` the meters to the north.
        let official: SpatialGeometry<SpatiaLiteQueries.Point, ETRS89UTM31N>
    }

    extension Place {
        // The SQL for the system 3857:
        //
        // SELECT ST_X(ST_Transform("places"."location", 3857)) AS "x",
        //   ST_Y(ST_Transform("places"."location", 3857)) AS "y",
        //   ST_Distance(ST_Transform("places"."location", 3857),
        //     ST_Transform("otherPlaces"."location", 3857)) AS "distance",
        //   ST_Distance("places"."location", "otherPlaces"."location", 1) AS "distanceOnTheGround",
        //   ST_Transform("places"."location", 25831) AS "official"
        // FROM "places"
        // JOIN "places" AS "otherPlaces" ON ("otherPlaces"."id") = (5)
        // WHERE (("places"."id") = (1))
        static func measured(
            from id: Place.ID,
            to otherID: Place.ID,
            in system: ReferenceSystem.ID
        ) -> some Statement<SystemMeasure> {
            Place
                .where { $0.id.eq(id) }
                .join(Place.as(OtherPlace.self).all) { $1.id.eq(otherID) }
                .select { place, other in
                    SystemMeasure.Columns(
                        x: #sql("ST_X(ST_Transform(\(place.location), \(system)))"),
                        y: #sql("ST_Y(ST_Transform(\(place.location), \(system)))"),
                        distance: #sql(
                            """
                            ST_Distance(ST_Transform(\(place.location), \(system)), \
                            ST_Transform(\(other.location), \(system)))
                            """
                        ),
                        distanceOnTheGround: place.location.distance(to: other.location),
                        official: #sql("ST_Transform(\(place.location), \(raw: ETRS89UTM31N.srid.rawValue))")
                    )
                }
        }
    }

    private enum OtherPlace: AliasName {}

    @Observable
    final class ReferenceSystemsModel {
        var searchText = ""
        var selection: ReferenceSystem.ID? = 3857

        @ObservationIgnored @FetchAll var systems: [ReferenceSystem]
        @ObservationIgnored @FetchOne var measure: SystemMeasure?

        var selected: ReferenceSystem? {
            systems.first { $0.id == selection }
        }

        func searchTextChanged() async {
            await withErrorReporting {
                _ = try await $systems.load(ReferenceSystem.searching(searchText))
            }
        }

        func selectionChanged() async {
            guard let selection else { return }
            await withErrorReporting {
                _ = try await $measure.load(Place.measured(from: 1, to: 5, in: selection))
            }
        }
    }

    struct ReferenceSystemsView: View {
        @State private var model = ReferenceSystemsModel()
        @State private var isInspectorPresented = true

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                AboutView(readMe: readMe)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding()
                Table(model.systems, selection: $model.selection) {
                    TableColumn("Number") { Text(verbatim: "\($0.id)") }
                        .width(60)
                    TableColumn("Name", value: \.name)
                    TableColumn("Definition", value: \.definition)
                }
            }
            .inspector(isPresented: $isInspectorPresented) {
                if let system = model.selected, let measure = model.measure {
                    inspector(system, measure)
                } else {
                    ContentUnavailableView("Select a system", systemImage: "globe")
                }
            }
            .toolbar {
                Button("Measures", systemImage: "sidebar.trailing") { isInspectorPresented.toggle() }
            }
            .searchable(text: $model.searchText, prompt: "Name or number")
            .navigationTitle("Coordinate reference systems")
            .task(id: model.searchText) { await model.searchTextChanged() }
            .task(id: model.selection) { await model.selectionChanged() }
        }

        private func inspector(_ system: ReferenceSystem, _ measure: SystemMeasure) -> some View {
            Form {
                Section(system.name) {
                    LabeledContent("x", value: text(measure.x, unit: system.unit))
                    LabeledContent("y", value: text(measure.y, unit: system.unit))
                    LabeledContent("Distance", value: text(measure.distance, unit: system.unit))
                }
                Section("On the ground") {
                    LabeledContent("Distance", value: text(measure.distanceOnTheGround, unit: "m"))
                }
                Section("On the official map") {
                    LabeledContent("x", value: text(measure.official.coordinates.longitude, unit: "m"))
                    LabeledContent("y", value: text(measure.official.coordinates.latitude, unit: "m"))
                }
            }
            .formStyle(.grouped)
        }

        private func text(_ value: Double?, unit: String) -> String {
            guard let value else { return "Out of the system" }
            return "\(value.formatted(.number.precision(.fractionLength(unit == "°" ? 5 : 0)))) \(unit)"
        }
    }

    #Preview(
        traits: .dependencies {
            try $0.bootstrapDatabase()
        }
    ) {
        NavigationStack {
            ReferenceSystemsView()
        }
    }
#endif
