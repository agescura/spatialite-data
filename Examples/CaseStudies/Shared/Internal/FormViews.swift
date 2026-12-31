import SwiftUI

extension Picker
where
    Label == Text, SelectionValue: CaseIterable & RawRepresentable<String>, SelectionValue.AllCases: RandomAccessCollection,
    Content == ForEach<SelectionValue.AllCases, SelectionValue, Text>
{
    /// All the cases of an enum, with their own texts.
    init(_ title: some StringProtocol, selection: Binding<SelectionValue>) {
        self.init(title, selection: selection) {
            ForEach(SelectionValue.allCases, id: \.self) { value in
                Text(value.rawValue)
            }
        }
    }
}

/// A text for a program: a file, or the result of a query.
struct CodeText: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.caption.monospaced())
            .focusableOnTV()
    }
}

extension View {
    /// The remote of an Apple TV only scrolls to what can have the focus, as a button. A chart or a long text cannot, without
    /// this.
    func focusableOnTV() -> some View {
        #if os(tvOS)
            focusable()
        #else
            self
        #endif
    }
}
