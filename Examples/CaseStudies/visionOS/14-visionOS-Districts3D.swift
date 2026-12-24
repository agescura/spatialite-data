#if os(visionOS)
    import Dependencies
    import RealityKit
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI

    private let readMe = """
        This case study demonstrates how to turn polygons into blocks, with a height that comes from \
        a query.

        Open the volume and walk around it, or move it. Use the picker below it to choose what the \
        height means: the places in each district, the places per square kilometer, or the area. The \
        highest block is always the same height, and the others are in proportion.

        To accomplish this, the query projects each boundary to a system in meters, counts the places \
        that it `contains`, and divides them by its `area()`. `spatialIndexIntersects(_:)` finds the \
        places around each district, so that the query does not compare every place with all of them. \
        The `coordinates` of the polygon become a path, which `MeshResource(extruding:)` turns into a \
        block that is one meter high. Another query only scales the blocks, so the change is animated.
        """

    enum BlockValue: String, CaseIterable {
        case places = "Places"
        case density = "Places per km²"
        case area = "Area in km²"
    }

    @Selection
    struct DistrictBlock: Identifiable, Equatable {
        let id: District.ID
        let name: String
        let boundary: SpatialGeometry<SpatiaLiteQueries.Polygon, ETRS89UTM31N>
        let value: Double
    }

    extension District {
        // The SQL for the places per square kilometer:
        //
        // SELECT "districts"."id" AS "id", "districts"."name" AS "name",
        //   ST_Transform("districts"."boundary", 25831) AS "boundary",
        //   (
        //     SELECT count(*)
        //     FROM "places"
        //     WHERE ((("places"."rowid" IN (
        //       SELECT "pkid" FROM (SELECT "districts"."boundary" AS "frame")
        //       CROSS JOIN "idx_places_location"
        //       WHERE "xmin" <= MbrMaxX("frame") + 1e-12 AND "xmax" >= MbrMinX("frame") - 1e-12
        //       AND "ymin" <= MbrMaxY("frame") + 1e-12 AND "ymax" >= MbrMinY("frame") - 1e-12
        //     ) AND "places"."rowid" IS NOT NULL)) AND (
        //       ST_Contains("districts"."boundary", "places"."location") = 1
        //     ))
        //   ) / (ST_Area(ST_Transform("districts"."boundary", 32631)) / 1000000) AS "value"
        // FROM "districts"
        // ORDER BY "districts"."id"
        static func blocks(_ value: BlockValue) -> Select<DistrictBlock, District, ()> {
            let srid = SRID.utm(around: Center.catalunya.coordinate)
            return
                District
                .order(by: \.id)
                .select { districts in
                    let places = Place
                        .where {
                            $0.location.spatialIndexIntersects(.bounds(of: districts.boundary))
                                && districts.boundary.contains($0.location)
                        }
                        .count()
                    let area = districts.boundary.transform(to: srid).area()
                    let squareKilometers = #sql("\(area) / 1000000", as: Double.self)
                    let blockValue =
                        switch value {
                        case .places: #sql("CAST((\(places)) AS REAL)", as: Double.self)
                        case .density: #sql("(\(places)) / (\(squareKilometers))", as: Double.self)
                        case .area: squareKilometers
                        }
                    return DistrictBlock.Columns(
                        id: districts.id,
                        name: districts.name,
                        boundary: #sql(
                            "ST_Transform(\(districts.boundary), \(raw: ETRS89UTM31N.srid.rawValue))"
                        ),
                        value: blockValue
                    )
                }
        }
    }

    /// The districts in the meters of the volume, with the center of the city at the origin.
    struct CityModel {
        static let width = 0.5
        static let highest = 0.12

        private var center = CGPoint.zero
        private var scale = 0.0
        private var highestValue = 0.0

        init(_ blocks: [DistrictBlock]) {
            // In a system in meters, the longitude is the easting and the latitude the northing.
            let coordinates = blocks.flatMap { $0.boundary.coordinates.joined() }
            let eastings = coordinates.map(\.longitude)
            let northings = coordinates.map(\.latitude)
            guard
                let west = eastings.min(), let east = eastings.max(),
                let south = northings.min(), let north = northings.max()
            else { return }
            center = CGPoint(x: (west + east) / 2, y: (south + north) / 2)
            scale = Self.width / max(east - west, north - south)
            highestValue = blocks.map(\.value).max() ?? 0
        }

        func outline(_ block: DistrictBlock) -> SwiftUI.Path {
            SwiftUI.Path { path in
                for ring in block.boundary.coordinates {
                    path.addLines(
                        ring.map {
                            CGPoint(
                                x: ($0.longitude - center.x) * scale,
                                y: ($0.latitude - center.y) * scale
                            )
                        }
                    )
                    path.closeSubpath()
                }
            }
        }

        /// A district without places is still a thin plate.
        func height(_ block: DistrictBlock) -> Double {
            guard highestValue > 0 else { return 0.002 }
            return max(block.value / highestValue * Self.highest, 0.002)
        }
    }

    struct Districts3DScene: SwiftUI.Scene {
        static let id = "Districts in 3D"

        var body: some SwiftUI.Scene {
            Window(Self.id, id: Self.id) {
                Districts3DVolume()
            }
            .windowStyle(.volumetric)
            .defaultSize(width: 0.6, height: 0.5, depth: 0.6, in: .meters)
            .restorationBehavior(.disabled)
        }
    }

    struct Districts3DVolume: View {
        @State private var value = BlockValue.places
        @State private var city = Entity()
        @FetchAll private var blocks: [DistrictBlock]

        var body: some View {
            RealityView { content in
                // Leaning towards the viewer, so the blocks at the front do not hide the others.
                city.orientation = simd_quatf(angle: .pi / 7, axis: [1, 0, 0])
                city.position.y = -0.08
                content.add(city)
            }
            .toolbar {
                ToolbarItem(placement: .bottomOrnament) {
                    Picker("Height", selection: $value) {
                        ForEach(BlockValue.allCases, id: \.self) { value in
                            Text(value.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 480)
                }
            }
            .task(id: value) { await valueChanged() }
            .onChange(of: blocks) { blocksChanged() }
        }

        private func valueChanged() async {
            await withErrorReporting {
                _ = try await $blocks.load(District.blocks(value))
            }
        }

        private func blocksChanged() {
            let model = CityModel(blocks)
            for block in blocks {
                withErrorReporting {
                    let outline = model.outline(block)
                    let height = Float(model.height(block))
                    let name = "\(block.id)"
                    if let entity = city.findEntity(named: name) {
                        entity.move(to: .block(height: height), relativeTo: city, duration: 0.5)
                    } else {
                        let entity = try ModelEntity.block(outline, color: .district(block.id))
                        entity.name = name
                        entity.transform = .block(height: height)
                        city.addChild(entity)
                    }
                    let label = city.findEntity(named: "\(name) label") ?? Entity()
                    label.name = "\(name) label"
                    label.components.set(ViewAttachmentComponent(rootView: BlockLabel(block: block)))
                    label.components.set(BillboardComponent())
                    let bounds = outline.boundingRect
                    var transform = Transform.identity
                    transform.translation = [Float(bounds.midX), height + 0.03, Float(-bounds.midY)]
                    if label.parent == nil {
                        label.transform = transform
                        city.addChild(label)
                    } else {
                        label.move(to: transform, relativeTo: city, duration: 0.5)
                    }
                }
            }
        }
    }

    struct BlockLabel: View {
        let block: DistrictBlock

        var body: some View {
            VStack {
                Text(block.name)
                    .font(.headline)
                Text(block.value.formatted(.number.precision(.fractionLength(0...2))))
            }
            .padding(12)
            .glassBackgroundEffect()
        }
    }

    extension ModelEntity {
        /// A block that is one meter high. Its transform gives it the real height.
        static func block(_ outline: SwiftUI.Path, color: UIColor) throws -> ModelEntity {
            var options = MeshResource.ShapeExtrusionOptions()
            options.extrusionMethod = .linear(depth: 1)
            return ModelEntity(
                mesh: try MeshResource(extruding: outline, extrusionOptions: options),
                materials: [SimpleMaterial(color: color, roughness: 0.6, isMetallic: false)]
            )
        }
    }

    extension Transform {
        /// The path is extruded towards the viewer, and this puts it on the floor, with the north at
        /// the back.
        static func block(height: Float) -> Transform {
            Transform(
                scale: [1, 1, height],
                rotation: simd_quatf(angle: -.pi / 2, axis: [1, 0, 0]),
                translation: [0, height / 2, 0]
            )
        }
    }

    extension UIColor {
        fileprivate static func district(_ id: District.ID) -> UIColor {
            let colors: [UIColor] = [.systemOrange, .systemTeal, .systemIndigo]
            return colors[id % colors.count]
        }
    }

    struct Districts3DView: View {
        @Environment(\.openWindow) private var openWindow
        @Environment(\.dismissWindow) private var dismissWindow

        var body: some View {
            Form {
                Section {
                    AboutView(readMe: readMe)
                }
                Section {
                    Button("Open the volume", systemImage: "cube") {
                        openWindow(id: Districts3DScene.id)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Districts in 3D")
            .onDisappear { dismissWindow(id: Districts3DScene.id) }
        }
    }

    #Preview(
        windowStyle: .volumetric,
        traits: .dependencies {
            try $0.bootstrapDatabase()
        }
    ) {
        Districts3DVolume()
    }
#endif
