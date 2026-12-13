import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        configurationForConnecting session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Benchmark", sessionRole: session.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private static var started = false
    private let label = UILabel()

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        label.textAlignment = .center
        label.text = "PhoneBench · Release"
        label.backgroundColor = .systemBackground
        controller.view = label
        window.rootViewController = controller
        self.window = window
        window.makeKeyAndVisible()
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        guard !Self.started else { return }
        Self.started = true
        UIApplication.shared.isIdleTimerDisabled = true
        label.text = "Running Release benchmark…"
        Task {
            defer { UIApplication.shared.isIdleTimerDisabled = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    guard let spec = Bundle.main.path(forResource: "spec", ofType: "txt") else {
                        throw CocoaError(.fileNoSuchFile)
                    }
                    let id = ProcessInfo.processInfo.environment["BENCHMARK_ID"] ?? "results"
                    let result = URL.documentsDirectory.appending(path: id + ".csv")
                    var csv = ""
                    try runBenchmark(specPath: spec) { csv += $0 + "\n" }
                    try csv.write(to: result, atomically: true, encoding: .utf8)
                }.value
                label.text = "Benchmark complete"
            } catch {
                label.text = "Benchmark failed"
                print(error)
            }
        }
    }
}
