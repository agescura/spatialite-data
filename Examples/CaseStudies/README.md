# Case Studies

An app with small examples of [SpatiaLiteData and SpatiaLiteQueries](../../README.md), one idea each, for iPhone,
iPad, Mac, Apple TV, Apple Vision Pro and Apple Watch.

Every screen explains the case and lets you try it. The code of each case is in one file, with the SQL that it
generates in a comment. The data is a small map of Barcelona that the app creates the first time: the districts
have fewer corners than the real ones, and the hikes and the cafés are invented. One case is in Fiji, at the 180°
meridian.

## Run it

Open `CaseStudies.xcodeproj` in Xcode 27 or later, and choose a scheme:

| Scheme             | Platforms                        |
| ------------------ | -------------------------------- |
| `CaseStudies`      | iOS, macOS, tvOS and visionOS 27 |
| `CaseStudiesWatch` | watchOS 27                       |

To run the tests from the terminal, in this folder:

```bash
xcodebuild test \
    -project CaseStudies.xcodeproj \
    -scheme CaseStudies \
    -destination 'platform=macOS,arch=arm64' \
    -skipMacroValidation
```

A simulator has no compass and no altimeter. The cases that need them have a simulated walk. To see the geofences
work, use an iPhone.

## Cases for every platform

| Case                                                                         | What it shows                                                    |
| ---------------------------------------------------------------------------- | ---------------------------------------------------------------- |
| [Set up a spatial database](Shared/01-GettingStarted-Setup.swift)            | Prepare a database that stores and queries geometries            |
| [Store geometries](Shared/01-GettingStarted-GeometryColumns.swift)           | Save geometries in a table and read them back                    |
| [From latitude and longitude](Shared/01-GettingStarted-ExistingTable.swift)  | Add geometries to a table that has two columns of numbers        |
| [Remove geometries](Shared/01-GettingStarted-Removing.swift)                 | Remove an index, a column, a table or a network in a migration   |
| [Distances and lengths](Shared/02-Measuring-DistanceAndLength.swift)         | Measure in meters                                                |
| [Areas and coordinate systems](Shared/02-Measuring-AreaAndProjection.swift)  | Measure areas, and store geometries in another coordinate system |
| [What is near me?](Shared/03-Searching-Nearby.swift)                         | Find the places inside a radius                                  |
| [Places in sections](Shared/03-Searching-Sections.swift)                     | Group the places by their distance, direction or district        |
| [Nearest neighbours](Shared/03-Searching-Nearest.swift)                      | Find the closest places, however far away they are               |
| [Only what the map shows](Shared/03-Searching-VisibleRegion.swift)           | Load only the places of the visible region                       |
| [When the map changes](Shared/03-Searching-MapChanges.swift)                 | Know when a route leaves the map, without updating the view      |
| [Across the 180° meridian](Shared/03-Searching-Meridian180.swift)            | Search where the longitude goes from 180° to -180°               |
| [Groups on a map](Shared/03-Searching-Clusters.swift)                        | Show how many photos there are in each part of a map             |
| [Heat map](Shared/03-Searching-HexagonGrid.swift)                            | Group the photos in hexagons of the same size                    |
| [What is on the way?](Shared/03-Searching-OnTheWay.swift)                    | Find the places near a route, in the order of the route          |
| [Which place serves each area?](Shared/03-Searching-ServiceAreas.swift)      | Divide a map by the closest place                                |
| [Which route is it?](Shared/03-Searching-SimilarRoutes.swift)                | Know which route somebody followed, from their track             |
| [What is in front of me?](Shared/03-Searching-FieldOfView.swift)             | Find the places that a camera or a person sees                   |
| [Contain, cover, touch, intersect](Shared/04-Relationships-Predicates.swift) | Compare the spatial relationships                                |
| [Cross, overlap, equal, disjoint](Shared/04-Relationships-Crossings.swift)   | Compare shapes with the other relationships                      |
| [The area you have walked](Shared/05-Processing-BufferAndUnion.swift)        | Turn routes into the area that they cover                        |
| [The squares you have explored](Shared/05-Processing-ExploredSquares.swift)  | Count the squares of a grid where somebody has been              |
| [Clip a route with a district](Shared/05-Processing-Clipping.swift)          | Cut a route with a border                                        |
| [Simplify and compress](Shared/05-Processing-Simplify.swift)                 | Make a recorded route smaller                                    |
| [Repair a drawn area](Shared/05-Processing-RepairAreas.swift)                | Find what is wrong in an area, and repair it                     |
| [What has changed?](Shared/05-Processing-Changes.swift)                      | Compare two versions of an area, and what they gain and lose     |
| [Read and write GeoJSON](Shared/06-Formats-GeoJSON.swift)                    | Read GeoJSON with any geometry, and write it again               |
| [Read and write KML and GML](Shared/06-Formats-KML.swift)                    | Read files of Google Earth, and write the places for it          |
| [Import a GPX file](Shared/06-Formats-GPX.swift)                             | Save each track of a file in a row, with its name                |
| [Elevation profile](Shared/06-Formats-Elevation.swift)                       | Store routes with elevation, and draw their profile              |
| [Where can a drone fly?](Shared/06-Formats-DroneFlight.swift)                | Store roofs and antennas with elevation, and how far they are    |
| [Where and when](Shared/06-Formats-TimedTrack.swift)                         | Store the time of each point, and know where somebody was        |
| [Where, when and how high](Shared/06-Formats-TimedHike.swift)                | Store the elevation and the time of each point together          |
| [Did we cross paths?](Shared/06-Formats-CrossedPaths.swift)                  | Know when two people were closest to each other                  |
| [When will I arrive?](Shared/06-Formats-ArrivalTimes.swift)                  | Know at what time a ride will pass by each place                 |
| [Where did it stop?](Shared/06-Formats-Pauses.swift)                         | Find the stops of a recorded track, and its speed                |
| [Share a hike](Shared/06-Formats-Sharing.swift)                              | Write a GPX file and a short text, without where you live        |
| [Find a route](Shared/07-Networks-Routing.swift)                             | Find the way in a network of streets, without a server           |
| [Closest on foot](Shared/07-Networks-ClosestOnFoot.swift)                    | Sort places by the minutes that it takes to walk there           |
| [Where do we meet?](Shared/07-Networks-MeetingPoint.swift)                   | Find the best corner for two people to meet                      |
| [Which station is the closest?](Shared/07-Networks-ClosestStation.swift)     | Divide a city between its stations, along the streets            |
| [A route with stops](Shared/07-Networks-Stops.swift)                         | Visit several places, and draw the walk as one line              |
| [By car or on foot](Shared/07-Networks-ThereAndBack.swift)                   | Have two networks of the same streets, with their directions     |
| [How far can I walk?](Shared/07-Networks-WalkingArea.swift)                  | Draw the area where you can walk in 5, 10 and 15 minutes         |

## Cases for one platform

The ones of UIKit run on an iPhone or an iPad.

| Platform | Case                                                                   | What it shows                                                      |
| -------- | ---------------------------------------------------------------------- | ------------------------------------------------------------------ |
| iOS      | [Record a track](iOS/10-iOS-RecordTrack.swift)                         | Record where you walk, while the database measures it              |
| iOS      | [Compass to the nearest place](iOS/10-iOS-Compass.swift)               | Point an arrow at the closest place                                |
| iOS      | [Follow a route](iOS/10-iOS-FollowRoute.swift)                         | See how much is left, and when you leave the route                 |
| iOS      | [Geofences without the limit of 20](iOS/10-iOS-Geofences.swift)        | Watch the closest places, out of thousands                         |
| UIKit    | [A map of UIKit](iOS/15-UIKit-MapView.swift)                           | Show geometries on an `MKMapView`, and load only what it shows     |
| UIKit    | [Choose a point on the map](iOS/15-UIKit-PointPicker.swift)            | Say what is in the middle of a map while it moves                  |
| UIKit    | [Record with a location manager](iOS/15-UIKit-WalkRecorder.swift)      | Turn the locations of a delegate into a line with time             |
| UIKit    | [A list that follows a query](iOS/15-UIKit-NearestList.swift)          | Show the closest places in a `UICollectionView`                    |
| watchOS  | [Around me](watchOS/11-watchOS-AroundMe.swift)                         | See what is close with a glance at the wrist                       |
| watchOS  | [Compass to the next place](watchOS/11-watchOS-Compass.swift)          | Visit many places one after another                                |
| watchOS  | [Record a hike](watchOS/11-watchOS-RecordHike.swift)                   | Record the elevation, and keep only the points that matter         |
| macOS    | [Import GeoJSON files](macOS/12-macOS-ImportGeoJSON.swift)             | Import files with any geometry, and sort them by a measure         |
| macOS    | [SQL console](macOS/12-macOS-SQLConsole.swift)                         | Run any SQL, without the danger of changing the database           |
| macOS    | [Coordinate reference systems](macOS/12-macOS-ReferenceSystems.swift)  | Find the right system for a place, and see what the wrong one does |
| tvOS     | [A database inside the app](tvOS/13-tvOS-BundledDatabase.swift)        | Read a finished database that comes with the app                   |
| tvOS     | [City dashboard](tvOS/13-tvOS-Dashboard.swift)                         | Show the totals of an area as you move with the remote             |
| tvOS     | [Guided tour](tvOS/13-tvOS-GuidedTour.swift)                           | Move the camera of a map along a line                              |
| visionOS | [Districts in 3D](visionOS/14-visionOS-Districts3D.swift)              | Turn polygons into blocks, with a height that comes from a query   |
| visionOS | [A track in relief](visionOS/14-visionOS-TrackRelief.swift)            | Draw a route with elevation in three dimensions                    |
| visionOS | [Approximate location](visionOS/14-visionOS-ApproximateLocation.swift) | Search around a position that is not exact                         |

## The database of the tvOS case

`tvOS/Fountains.db` is made on the Mac by the small package in `DatabaseGenerator`. To make it again, in this
folder:

```bash
swift run --package-path DatabaseGenerator
```
