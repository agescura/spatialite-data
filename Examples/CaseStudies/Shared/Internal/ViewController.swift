#if os(iOS)
    import SwiftUI

    /// A view controller of UIKit in a view of SwiftUI, if nothing in the view changes it.
    struct ViewController<Controller: UIViewController>: UIViewControllerRepresentable {
        let make: () -> Controller

        func makeUIViewController(context: Context) -> Controller {
            make()
        }

        func updateUIViewController(_ controller: Controller, context: Context) {}
    }

    extension UIView {
        /// Puts a vertical stack in all the view.
        func fill(with stack: UIStackView) {
            stack.axis = .vertical
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: topAnchor),
                stack.bottomAnchor.constraint(equalTo: bottomAnchor),
                stack.leadingAnchor.constraint(equalTo: leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            ])
        }
    }
#endif
