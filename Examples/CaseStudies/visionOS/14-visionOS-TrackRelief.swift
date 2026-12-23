#if os(visionOS)
    import Dependencies
    import RealityKit
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI

    private let readMe = """
        This case study demonstrates how to draw a route with elevation in three dimensions.

        Open the volume and drag the ribbon to turn it, or pinch with both hands to make it bigger. \
        Use the pickers below it to choose a hike, and how much to simplify it. The heights are three \
        times the real ones: otherwise a hill in a city would look flat.

        To accomplish this, the query projects the `MultiLineStringZ` of the hike to a system in \
        meters, and `ST_SimplifyPreserveTopology` removes the points that are closer to the line than \
        the tolerance. The points that stay keep their elevation. A hike with only one part comes out \
        as a `LineStringZ`, and `CastToMulti` makes it a `MultiLineStringZ` again. Swift moves the points so that the \
        center of the hike is at the origin, because the easting and the northing are too big for the \
        `Float` numbers of RealityKit.
        """

    extension Hike {
        // The SQL for the second hike, simplified by 100 meters:
        //
        // SELECT CastToMulti(
        //   ST_SimplifyPreserveTopology(ST_Transform("hikes"."path", 25831), 100.0)
        // )
        // FROM "hikes"
        // WHERE (("hikes"."id") = (2))
        static func simplifiedPath(
            id: Hike.ID,
            tolerance: Double
        ) -> Select<SpatialGeometry<MultiLineStringZ, ETRS89UTM31N>, Hike, ()> {
            Hike
                .where { $0.id.eq(id) }
                .select {
                    #sql(
                        """
                        CastToMulti(ST_SimplifyPreserveTopology(\
                        ST_Transform(\($0.path), \(raw: ETRS89UTM31N.srid.rawValue)), \(tolerance)))
                        """,
                        as: SpatialGeometry<MultiLineStringZ, ETRS89UTM31N>.self
                    )
                }
        }
    }

    /// A hike in meters, with its center at the origin: `x` is the east, `y` is up and `-z` is the
    /// north.
    struct TrackRelief: Equatable {
        var lines: [[SIMD3<Float>]] = []
        var width: Float = 0

        init(_ path: SpatialGeometry<MultiLineStringZ, ETRS89UTM31N>) {
            // In a system in meters, the longitude is the easting and the latitude the northing.
            let coordinates = path.coordinates.joined().map(\.coordinate)
            let eastings = coordinates.map(\.longitude)
            let northings = coordinates.map(\.latitude)
            guard
                let west = eastings.min(), let east = eastings.max(),
                let south = northings.min(), let north = northings.max()
            else { return }
            width = Float(max(east - west, north - south))
            lines = path.coordinates.map { line in
                line.map { point in
                    SIMD3(
                        Float(point.coordinate.longitude - (west + east) / 2),
                        Float(point.elevation),
                        Float((south + north) / 2 - point.coordinate.latitude)
                    )
                }
            }
        }
    }

    extension MeshDescriptor {
        /// A wall that goes from the ground to every point of the line.
        init(ribbon line: [SIMD3<Float>]) {
            self.init(name: "Ribbon")
            var positions: [SIMD3<Float>] = []
            var normals: [SIMD3<Float>] = []
            var triangles: [UInt32] = []
            for (start, end) in zip(line, line.dropFirst()) {
                let first = UInt32(positions.count)
                positions += [[start.x, 0, start.z], [end.x, 0, end.z], end, start]
                normals += Array(
                    repeating: normalize([start.z - end.z, 0, end.x - start.x]),
                    count: 4
                )
                triangles += [0, 1, 2, 0, 2, 3].map { first + $0 }
            }
            self.positions = MeshBuffer(positions)
            self.normals = MeshBuffer(normals)
            primitives = .triangles(triangles)
        }
    }

    struct TrackReliefScene: SwiftUI.Scene {
        static let id = "A track in relief"

        var body: some SwiftUI.Scene {
            Window(Self.id, id: Self.id) {
                TrackReliefVolume()
            }
            .windowStyle(.volumetric)
            .defaultSize(width: 0.6, height: 0.5, depth: 0.6, in: .meters)
            .restorationBehavior(.disabled)
        }
    }

    struct TrackReliefVolume: View {
        @State private var hikeID: Hike.ID = 1
        @State private var tolerance = 0.0
        @State private var angle = Angle.zero
        @State private var scale = 1.0
        @GestureState private var drag = Angle.zero
        @GestureState private var magnification = 1.0
        @State private var relief = Entity()
        @FetchAll(Hike.order(by: \.id)) private var hikes
        @FetchOne private var path: SpatialGeometry<MultiLineStringZ, ETRS89UTM31N>?

        private var query: Select<SpatialGeometry<MultiLineStringZ, ETRS89UTM31N>, Hike, ()> {
            Hike.simplifiedPath(id: hikeID, tolerance: tolerance)
        }

        var body: some View {
            RealityView { content in
                relief.position.y = -0.15
                relief.components.set(InputTargetComponent())
                relief.components.set(
                    CollisionComponent(shapes: [.generateBox(width: 0.5, height: 0.3, depth: 0.5)])
                )
                content.add(relief)
            } update: { _ in
                relief.transform.rotation = simd_quatf(
                    angle: Float((angle + drag).radians),
                    axis: [0, 1, 0]
                )
                relief.transform.scale = SIMD3(repeating: Float(scale * magnification))
            }
            .gesture(
                DragGesture()
                    .targetedToEntity(relief)
                    .updating($drag) { value, drag, _ in
                        drag = .turn(value.translation)
                    }
                    .onEnded { value in
                        angle += .turn(value.translation)
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .targetedToEntity(relief)
                    .updating($magnification) { value, magnification, _ in
                        magnification = value.magnification
                    }
                    .onEnded { value in
                        scale = min(max(scale * value.magnification, 0.5), 2)
                    }
            )
            .toolbar {
                ToolbarItemGroup(placement: .bottomOrnament) {
                    Picker("Hike", selection: $hikeID) {
                        ForEach(hikes) { hike in
                            Text(hike.name)
                        }
                    }
                    .fixedSize()
                    Picker("Simplify", selection: $tolerance) {
                        ForEach([0.0, 30, 100, 400], id: \.self) { tolerance in
                            Text(tolerance == 0 ? "All the points" : "Simplify \(Int(tolerance)) m")
                        }
                    }
                    .fixedSize()
                    Text("\(path?.coordinates.joined().count ?? 0) points")
                }
            }
            .task(id: query.query) { await queryChanged() }
            .onChange(of: path) { pathChanged() }
        }

        private func queryChanged() async {
            await withErrorReporting {
                _ = try await $path.load(query)
            }
        }

        private func pathChanged() {
            guard let path else { return }
            let track = TrackRelief(path)
            withErrorReporting {
                var material = PhysicallyBasedMaterial()
                material.baseColor.tint = .systemOrange
                material.roughness = 0.7
                material.faceCulling = .none
                let ribbon = ModelEntity(
                    mesh: try .generate(from: track.lines.map { MeshDescriptor(ribbon: $0) }),
                    materials: [material]
                )
                let scale = 0.45 / track.width
                ribbon.scale = [scale, scale * 3, scale]
                relief.children.removeAll()
                relief.addChild(ribbon)
                relief.addChild(
                    ModelEntity(
                        mesh: .generateCylinder(height: 0.004, radius: 0.25),
                        materials: [SimpleMaterial(color: .darkGray, roughness: 1, isMetallic: false)]
                    )
                )
            }
        }
    }

    extension Angle {
        fileprivate static func turn(_ translation: CGSize) -> Angle {
            .degrees(translation.width / 8)
        }
    }

    struct TrackReliefView: View {
        @Environment(\.openWindow) private var openWindow
        @Environment(\.dismissWindow) private var dismissWindow

        var body: some View {
            Form {
                Section {
                    AboutView(readMe: readMe)
                }
                Section {
                    Button("Open the volume", systemImage: "cube") {
                        openWindow(id: TrackReliefScene.id)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("A track in relief")
            .onDisappear { dismissWindow(id: TrackReliefScene.id) }
        }
    }

    #Preview(
        windowStyle: .volumetric,
        traits: .dependencies {
            try $0.bootstrapDatabase()
        }
    ) {
        TrackReliefVolume()
    }
#endif
