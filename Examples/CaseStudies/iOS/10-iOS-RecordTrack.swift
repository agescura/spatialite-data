#if os(iOS)
    import Dependencies
    import IssueReporting
    import MapKit
    import SpatiaLiteQueries
    import SQLiteData
    import SwiftUI

    private let readMe = """
        This case study demonstrates how to record where you walk, with pauses, while the database \
        measures it.

        Tap Record and walk, or simulate a walk to try it at home. The length and the map change \
        with every position. Tap Pause, walk somewhere else and tap Record again: the track has a \
        new part, and the way between both parts does not count. The track is saved all the time, so \
        nothing is lost if the app stops. You can lock the iPhone, and it keeps recording.

        To accomplish this, `CLLocationUpdate.liveUpdates` gives the positions, and \
        `CLBackgroundActivitySession` keeps them coming in the background. The track is a \
        `Geometry<MultiLineString>`, with one line for each part. `length()` adds them up in the \
        database, and `@FetchOne` observes the result.
        """

    @Table
    struct Track: Identifiable, Equatable {
        let id: Int
        var path: Geometry<MultiLineString>
    }

    extension Track {
        static func createTable(_ db: Database) throws {
            try #sql(
                """
                CREATE TABLE "tracks" (
                    "id" INTEGER PRIMARY KEY NOT NULL
                )
                """
            )
            .execute(db)
            _ = try Track.addGeometryColumn(\.path).fetchOne(db)
        }
    }

    @Selection
    struct RecordedTrack: Equatable {
        var path: Geometry<MultiLineString>
        var length: Double
    }

    extension Track {
        // The SQL:
        //
        // SELECT "tracks"."path" AS "path", ST_Length("tracks"."path", 1) AS "length"
        // FROM "tracks"
        static var recorded: Select<RecordedTrack, Track, ()> {
            Track.select {
                RecordedTrack.Columns(path: $0.path, length: $0.path.length())
            }
        }
    }

    @Observable
    final class RecordTrackModel {
        var isRecording = false
        var isSimulated = false
        private(set) var isDenied = false

        @ObservationIgnored @FetchOne(Track.recorded, animation: .default) var track
        @ObservationIgnored @Dependency(\.defaultDatabase) private var database
        @ObservationIgnored @Dependency(LocationClient.self) private var location

        func recordButtonTapped() {
            isRecording.toggle()
        }

        func deleteButtonTapped() {
            isRecording = false
            withErrorReporting {
                try database.write { db in
                    try Track.delete().execute(db)
                }
            }
        }

        func recordingChanged() async {
            guard isRecording else { return }
            isDenied = false
            do {
                try await record()
                isRecording = false
            } catch is CancellationError {
            } catch LocationError.denied {
                isRecording = false
                isDenied = true
            } catch {
                isRecording = false
                reportIssue(error)
            }
        }

        private func record() async throws {
            let location = isSimulated ? .simulated(.walk) : location
            let previousParts = try await database.read { db in
                try Track.find(1).select(\.path).fetchOne(db)?.coordinates ?? []
            }
            var part: [Coordinate] = []

            for try await position in location.positions(true) where position.accuracy <= 30 {
                part.append(position.coordinate)
                // A line needs two points.
                guard part.count > 1 else { continue }
                let track = Track(id: 1, path: Geometry(previousParts + [part]))
                try await database.write { db in
                    try Track.upsert { track }.execute(db)
                }
            }
            try Task.checkCancellation()
        }
    }

    struct RecordTrackView: View {
        @State private var model = RecordTrackModel()

        var body: some View {
            Form {
                Section {
                    AboutView(readMe: readMe)
                }
                Section {
                    Button(
                        model.isRecording ? "Pause" : "Record",
                        systemImage: model.isRecording ? "pause.fill" : "record.circle"
                    ) {
                        model.recordButtonTapped()
                    }
                    Toggle("Simulate a walk", isOn: $model.isSimulated)
                        .disabled(model.isRecording)
                } footer: {
                    if model.isDenied {
                        Text("Allow the location of this app in Settings, or simulate a walk.")
                    }
                }
                if let track = model.track {
                    Section("Track") {
                        LabeledContent("Length", value: meters(track.length))
                        LabeledContent("Parts", value: "\(track.path.coordinates.count)")
                        LabeledContent("Points", value: "\(track.path.coordinates.joined().count)")
                        Map {
                            ForEach(track.path.coordinates.map { MapCoordinates($0) }, id: \.self) { part in
                                MapPolyline(coordinates: part.coordinates)
                                    .stroke(.blue, lineWidth: 5)
                            }
                        }
                        .frame(height: .mapHeight)
                        .listRowInsets(EdgeInsets())
                        Button("Delete", role: .destructive) {
                            model.deleteButtonTapped()
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Record a track")
            .task(id: model.isRecording) { await model.recordingChanged() }
        }

        private func meters(_ length: Double) -> String {
            "\(length.formatted(.number.precision(.fractionLength(0)))) m"
        }
    }

    #Preview(
        traits: .dependencies {
            try $0.bootstrapDatabase()
        }
    ) {
        NavigationStack {
            RecordTrackView()
        }
    }
#endif
