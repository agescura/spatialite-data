import Dependencies
import SwiftUI

struct RootView: View {
    var body: some View {
        NavigationStack {
            Form {
                Section("Searching") {
                    NavigationLink("What is near me?") {
                        NearbyView()
                    }
                }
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
