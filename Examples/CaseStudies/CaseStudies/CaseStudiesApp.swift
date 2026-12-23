import Dependencies
import SwiftUI

@main
struct CaseStudiesApp: App {
    init() {
        prepareDependencies {
            try! $0.bootstrapDatabase()
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        #if os(visionOS)
            Districts3DScene()
            TrackReliefScene()
        #endif
    }
}
