import SwiftUI

struct AboutView: View {
    let readMe: String

    var body: some View {
        #if os(tvOS)
            text
        #elseif os(watchOS)
            NavigationLink("About this case study") {
                ScrollView {
                    text
                }
            }
        #else
            DisclosureGroup("About this case study") {
                text
            }
        #endif
    }

    private var text: some View {
        Text(LocalizedStringKey(readMe))
    }
}
