import Dependencies
import SwiftUI

struct RootView: View {
    var body: some View {
        NavigationStack {
            Form {
                Section("Getting Started") {
                    NavigationLink("Set up a spatial database") {
                        SetupView()
                    }
                    NavigationLink("Store geometries") {
                        GeometryColumnsView()
                    }
                    NavigationLink("From latitude and longitude") {
                        ExistingTableView()
                    }
                    NavigationLink("Remove geometries") {
                        RemovingView()
                    }
                }
                Section("Measuring") {
                    NavigationLink("Distances and lengths") {
                        DistanceAndLengthView()
                    }
                    NavigationLink("Areas and coordinate systems") {
                        AreaAndProjectionView()
                    }
                }
                Section("Searching") {
                    NavigationLink("What is near me?") {
                        NearbyView()
                    }
                    NavigationLink("Places in sections") {
                        SectionsView()
                    }
                    NavigationLink("Nearest neighbours") {
                        NearestView()
                    }
                    NavigationLink("Only what the map shows") {
                        VisibleRegionView()
                    }
                    NavigationLink("When the map changes") {
                        MapChangesView()
                    }
                    NavigationLink("Across the 180° meridian") {
                        Meridian180View()
                    }
                    NavigationLink("Groups on a map") {
                        ClustersView()
                    }
                    NavigationLink("Heat map") {
                        HexagonGridView()
                    }
                    NavigationLink("What is on the way?") {
                        OnTheWayView()
                    }
                    NavigationLink("Which place serves each area?") {
                        ServiceAreasView()
                    }
                    NavigationLink("Which route is it?") {
                        SimilarRoutesView()
                    }
                    NavigationLink("What is in front of me?") {
                        FieldOfViewView()
                    }
                }
                Section("Relationships") {
                    NavigationLink("Contain, cover, touch, intersect") {
                        PredicatesView()
                    }
                    NavigationLink("Cross, overlap, equal, disjoint") {
                        CrossingsView()
                    }
                }
                Section("Processing") {
                    NavigationLink("The area you have walked") {
                        BufferAndUnionView()
                    }
                    NavigationLink("The squares you have explored") {
                        ExploredSquaresView()
                    }
                    NavigationLink("Clip a route with a district") {
                        ClippingView()
                    }
                    NavigationLink("Simplify and compress") {
                        SimplifyView()
                    }
                    NavigationLink("Repair a drawn area") {
                        RepairAreasView()
                    }
                    NavigationLink("What has changed?") {
                        ChangesView()
                    }
                }
                Section("Formats") {
                    NavigationLink("Read and write GeoJSON") {
                        GeoJSONView()
                    }
                    NavigationLink("Read and write KML and GML") {
                        KMLView()
                    }
                    NavigationLink("Import a GPX file") {
                        GPXView()
                    }
                    NavigationLink("Elevation profile") {
                        ElevationView()
                    }
                    NavigationLink("Where can a drone fly?") {
                        DroneFlightView()
                    }
                    NavigationLink("Where and when") {
                        TimedTrackView()
                    }
                    NavigationLink("Where, when and how high") {
                        TimedHikeView()
                    }
                    NavigationLink("Did we cross paths?") {
                        CrossedPathsView()
                    }
                    NavigationLink("When will I arrive?") {
                        ArrivalTimesView()
                    }
                    NavigationLink("Where did it stop?") {
                        PausesView()
                    }
                    NavigationLink("Share a hike") {
                        SharingView()
                    }
                }
                Section("Networks") {
                    NavigationLink("Find a route") {
                        RoutingView()
                    }
                    NavigationLink("Closest on foot") {
                        ClosestOnFootView()
                    }
                    NavigationLink("Where do we meet?") {
                        MeetingPointView()
                    }
                    NavigationLink("Which station is the closest?") {
                        ClosestStationView()
                    }
                    NavigationLink("A route with stops") {
                        StopsView()
                    }
                    NavigationLink("By car or on foot") {
                        ThereAndBackView()
                    }
                    NavigationLink("How far can I walk?") {
                        WalkingAreaView()
                    }
                }
                #if os(iOS)
                    Section("iOS") {
                        NavigationLink("Record a track") {
                            RecordTrackView()
                        }
                        NavigationLink("Compass to the nearest place") {
                            CompassView()
                        }
                        NavigationLink("Follow a route") {
                            FollowRouteView()
                        }
                        NavigationLink("Geofences without the limit of 20") {
                            GeofencesView()
                        }
                    }
                    Section("UIKit") {
                        NavigationLink("A map of UIKit") {
                            MapViewView()
                        }
                        NavigationLink("Choose a point on the map") {
                            PointPickerView()
                        }
                        NavigationLink("Record with a location manager") {
                            WalkRecorderView()
                        }
                        NavigationLink("A list that follows a query") {
                            NearestListView()
                        }
                    }
                #endif
                #if os(watchOS)
                    Section("watchOS") {
                        NavigationLink("Around me") {
                            AroundMeView()
                        }
                        NavigationLink("Compass to the next place") {
                            WristCompassView()
                        }
                        NavigationLink("Record a hike") {
                            RecordHikeView()
                        }
                    }
                #endif
                #if os(macOS)
                    Section("macOS") {
                        NavigationLink("Import GeoJSON files") {
                            ImportGeoJSONView()
                        }
                        NavigationLink("SQL console") {
                            SQLConsoleView()
                        }
                        NavigationLink("Coordinate reference systems") {
                            ReferenceSystemsView()
                        }
                    }
                #endif
                #if os(tvOS)
                    Section("tvOS") {
                        NavigationLink("A database inside the app") {
                            BundledDatabaseView()
                        }
                        NavigationLink("City dashboard") {
                            DashboardView()
                        }
                        NavigationLink("Guided tour") {
                            GuidedTourView()
                        }
                    }
                #endif
                #if os(visionOS)
                    Section("visionOS") {
                        NavigationLink("Districts in 3D") {
                            Districts3DView()
                        }
                        NavigationLink("A track in relief") {
                            TrackReliefView()
                        }
                        NavigationLink("Approximate location") {
                            ApproximateLocationView()
                        }
                    }
                #endif
            }
            .formStyle(.grouped)
            .navigationTitle("Case Studies")
        }
    }
}

#Preview(
    traits: .dependencies {
        try $0.bootstrapDatabase()
    }
) {
    RootView()
}
