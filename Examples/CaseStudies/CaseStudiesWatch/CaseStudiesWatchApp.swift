import Dependencies
import SwiftUI

@main
struct CaseStudiesWatchApp: App {
    init() {
        prepareDependencies {
            try! $0.bootstrapDatabase()
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}
