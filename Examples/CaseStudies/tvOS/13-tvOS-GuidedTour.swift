#if os(tvOS)
    import Dependencies
    import MapKit
    import SpatiaLiteMapKit
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI

    private let readMe = """
        This case study demonstrates how to move the camera of a map along a line, at a constant \
        speed.

        Choose a tour, and the camera follows it on its own, looking ahead. Press Play/Pause on the \
        remote to stop it and to continue.

        To accomplish this, `points(every:)` divides the line into points that are 50 meters apart. \
        It needs meters, so `transform(to:)` projects the line first, and `transformToWGS84()` takes \
        the points back to the coordinates of the map. The tour around a district follows its \
        `exteriorRing()`. A clock moves the camera to the next point every second.
        """

    enum Tour: CaseIterable {
        case rambla
        case ciutatVella

        var title: String {
            switch self {
            case .rambla: "La Rambla and the port"
            case .ciutatVella: "Around Ciutat Vella"
            }
        }
    }

    extension Route {
        // The SQL for La Rambla, where `line` is ST_Transform("routes"."path", 32631):
        //
        // SELECT ST_Transform((SELECT CASE WHEN ST_Length("g1") / 50.0 BETWEEN 1 AND 34000000
        //   THEN CastToXY(Line_Interpolate_Equidistant_Points("g1", 50.0)) END FROM (SELECT line AS "g1")), 4326)
        // FROM "routes"
        // WHERE (("routes"."id") = (3))
        static func stops(
            id: Route.ID,
            every meters: Double
        ) -> Select<Geometry<MultiPoint>?, Route, ()> {
            Route
                .where { $0.id.eq(id) }
                .select { $0.path.stops(every: meters) }
        }
    }

    extension District {
        // The SQL for Ciutat Vella, where `line` is
        // ST_Transform(ST_ExteriorRing("districts"."boundary"), 32631):
        //
        // SELECT ST_Transform((SELECT CASE WHEN ST_Length("g1") / 50.0 BETWEEN 1 AND 34000000
        //   THEN CastToXY(Line_Interpolate_Equidistant_Points("g1", 50.0)) END FROM (SELECT line AS "g1")), 4326)
        // FROM "districts"
        // WHERE (("districts"."id") = (1))
        static func stops(
            id: District.ID,
            every meters: Double
        ) -> Select<Geometry<MultiPoint>?, District, ()> {
            District
                .where { $0.id.eq(id) }
                .select { $0.boundary.exteriorRing().stops(every: meters) }
        }
    }

    extension QueryExpression
    where
        QueryValue: SpatialValue,
        QueryValue.Shape == LineString,
        QueryValue.Reference == WGS84
    {
        fileprivate func stops(every meters: Double) -> SQLQueryExpression<Geometry<MultiPoint>?> {
            transform(to: SRID.utm(around: Center.catalunya.coordinate))
                .points(every: meters)
                .transformToWGS84()
                .asGeometry()
        }
    }

    @Observable
    final class GuidedTourModel {
        var tour = Tour.rambla
        private(set) var isPlaying = true
        private(set) var stops: [Coordinate] = []
        private(set) var step = 0

        @ObservationIgnored @Dependency(\.continuousClock) private var clock
        @ObservationIgnored @Dependency(\.defaultDatabase) private var database

        /// The direction to the next stop. At the end, the camera keeps looking the same way.
        var heading: Double {
            guard stops.count > 1 else { return 0 }
            let start = min(step, stops.count - 2)
            return stops[start].bearing(to: stops[start + 1]) ?? 0
        }

        func tourChanged() async {
            await withErrorReporting {
                let tour = tour
                let geometry = try await database.read { db in
                    switch tour {
                    case .rambla: try Route.stops(id: 3, every: 50).fetchOne(db)
                    case .ciutatVella: try District.stops(id: 1, every: 50).fetchOne(db)
                    }
                }
                stops = geometry??.coordinates ?? []
                step = 0
                isPlaying = true
            }
        }

        func playPauseButtonTapped() {
            if !isPlaying, step == stops.count - 1 {
                step = 0
            }
            isPlaying.toggle()
        }

        func playingChanged() async {
            while isPlaying {
                do {
                    try await clock.sleep(for: .seconds(1))
                } catch {
                    return
                }
                if step + 1 < stops.count {
                    step += 1
                } else if !stops.isEmpty {
                    isPlaying = false
                }
            }
        }
    }

    struct GuidedTourView: View {
        @State private var model = GuidedTourModel()
        @State private var position = MapCameraPosition.region(.barcelona)

        var body: some View {
            HStack {
                Form {
                    Section {
                        AboutView(readMe: readMe)
                    }
                    Section {
                        Picker("Tour", selection: $model.tour) {
                            ForEach(Tour.allCases, id: \.self) { tour in
                                Text(tour.title)
                            }
                        }
                        Button(
                            model.isPlaying ? "Pause" : "Play",
                            systemImage: model.isPlaying ? "pause.fill" : "play.fill"
                        ) {
                            model.playPauseButtonTapped()
                        }
                    } footer: {
                        Text("Point \(min(model.step + 1, model.stops.count)) of \(model.stops.count)")
                    }
                }
                Map(position: $position, interactionModes: []) {
                    MapGeometry(Geometry<LineString>(model.stops))
                        .stroke(.orange, lineWidth: 8)
                }
                .mapStyle(.standard(elevation: .realistic))
                .clipShape(.rect(cornerRadius: 24))
            }
            .navigationTitle("Guided tour")
            .onPlayPauseCommand { model.playPauseButtonTapped() }
            .onChange(of: model.step) { moveCamera() }
            .onChange(of: model.stops) { moveCamera() }
            .task(id: model.tour) { await model.tourChanged() }
            .task(id: model.isPlaying) { await model.playingChanged() }
        }

        private func moveCamera() {
            guard model.stops.indices.contains(model.step) else { return }
            withAnimation(.linear(duration: 1)) {
                position = .camera(
                    MapCamera(
                        centerCoordinate: CLLocationCoordinate2D(model.stops[model.step]),
                        distance: 700,
                        heading: model.heading,
                        pitch: 60
                    )
                )
            }
        }
    }

    #Preview(
        traits: .dependencies {
            try $0.bootstrapDatabase()
        }
    ) {
        NavigationStack {
            GuidedTourView()
        }
    }
#endif
