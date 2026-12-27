import Dependencies
import MapKit
import SpatiaLiteMapKit
import SpatiaLiteQueries
import SQLiteData
import SwiftUI

private let readMe = """
    This case study demonstrates how to know when something changes on a map, without updating the \
    view with every movement.

    Move the map until the route is out of it, or use the buttons, and a button takes you back. The \
    numbers say how many times the map moved, and how many times the view updated.

    To accomplish this, `onMapCameraChange(for:of:action:)` asks a question each time that the map \
    moves: is the route on the map? The action only runs when the answer is another one, as \
    `onScrollGeometryChange` does for a scroll view. `MapCameraPosition.showing(_:)` is the position \
    where the whole route fits.
    """

extension Route {
    static let rambla = Route.find(3)
}

struct MapChangesView: View {
    @FetchOne(Route.rambla) private var route
    @State private var position = MapCameraPosition.automatic
    @State private var isRouteVisible = true
    @State private var updates = 0
    @State private var movements = Movements()

    private var interactionModes: MapInteractionModes {
        #if os(tvOS) || os(watchOS)
            []
        #else
            .all
        #endif
    }

    var body: some View {
        Form {
            Section {
                AboutView(readMe: readMe)
            }
            if let route {
                Section {
                    map(of: route)
                    Button("Back to the route", systemImage: "arrow.uturn.backward") {
                        withAnimation { position = .showing(route.path) }
                    }
                    .disabled(isRouteVisible)
                    ForEach(Center.allCases, id: \.self) { center in
                        Button(center.rawValue) {
                            withAnimation { position = .region(center.region) }
                        }
                    }
                }
            }
            Section {
                LabeledContent("The route is on the map", value: isRouteVisible ? "Yes" : "No")
                LabeledContent("The map moved", value: times(movements.count))
                LabeledContent("The view updated", value: times(updates))
            } footer: {
                Text("The numbers are the ones of the last time that the view updated.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("When the map changes")
    }

    private func map(of route: Route) -> some View {
        // It is the same for all the movements, so it is calculated before them.
        let rect = MKMapRect(containing: route.path) ?? .null
        return Map(position: $position, interactionModes: interactionModes) {
            MapGeometry(route.path)
                .stroke(.blue, lineWidth: 5)
        }
        .onMapCameraChange(for: Bool.self) { context in
            context.rect.intersects(rect)
        } action: { isVisible in
            isRouteVisible = isVisible
            updates += 1
        }
        .onMapCameraChange(frequency: .continuous) { movements.count += 1 }
        .frame(height: .mapHeight)
        .listRowInsets(EdgeInsets())
    }

    private func times(_ count: Int) -> String {
        count == 1 ? "Once" : "\(count) times"
    }
}

/// It is a class that is not observable, so counting does not update the view.
private final class Movements {
    var count = 0
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    NavigationStack {
        MapChangesView()
    }
}
