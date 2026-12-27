// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FinanzVault",
    platforms: [.macOS(.v26), .iOS(.v26)],
    // The iPhone and iPad app (ios/project.yml) uses this library.
    products: [.library(name: "FinanzVaultKit", targets: ["FinanzVaultKit"])],
    targets: [
        // Rules and data logic with no SwiftUI, so tests run without the app.
        .target(name: "FinanzVaultKit"),
        .executableTarget(
            name: "FinanzVault",
            dependencies: ["FinanzVaultKit"],
            // App code runs on the main thread unless you say otherwise.
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        // The Mac widgets. An extension starts in the system's own main function.
        .executableTarget(
            name: "FinanzVaultWidget",
            dependencies: ["FinanzVaultKit"],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"], .when(platforms: [.macOS]))]
        ),
        .testTarget(name: "FinanzVaultKitTests", dependencies: ["FinanzVaultKit"]),
    ]
)
