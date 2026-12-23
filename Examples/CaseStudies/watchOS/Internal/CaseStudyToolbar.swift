import SwiftUI

extension View {
    /// For the screens that do not scroll: the text goes behind a button, and another button
    /// simulates a walk.
    func caseStudyToolbar(readMe: String, isSimulated: Binding<Bool>) -> some View {
        toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    ScrollView {
                        Text(LocalizedStringKey(readMe))
                    }
                } label: {
                    Label("About this case study", systemImage: "info")
                }
            }
            ToolbarItem(placement: .bottomBar) {
                Toggle("Simulate a walk", systemImage: "figure.walk", isOn: isSimulated)
                    .toggleStyle(.button)
                    .labelStyle(.iconOnly)
            }
        }
    }
}
