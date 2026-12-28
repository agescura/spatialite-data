#if os(iOS)
    import Testing
    import UIKit

    /// Shows a view controller on the screen, because UIKit does not update what nobody sees.
    @MainActor
    func withWindow<Controller: UIViewController>(
        _ controller: Controller,
        _ operation: (Controller) async throws -> Void
    ) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await operation(controller)
    }

    /// Waits until something happens. After some seconds it stops, and then the test says what is missing.
    @MainActor
    func wait(until isDone: () -> Bool) async {
        for _ in 0..<500 where !isDone() {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
#endif
