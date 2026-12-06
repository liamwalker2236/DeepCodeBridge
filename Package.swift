// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DeepCodeBridge",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "DeepCodeBridge", targets: ["DeepCodeBridge"])
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.99.0")
    ],
    targets: [
        .executableTarget(
            name: "DeepCodeBridge",
            dependencies: [
                .product(name: "SwiftTerm", package: "SwiftTerm")
            ],
            path: "Sources/DeepCodeBridge",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny")
            ],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("Security"),
                .linkedFramework("Network"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "DeepCodeBridgeTests",
            dependencies: ["DeepCodeBridge"],
            path: "Tests/DeepCodeBridgeTests"
        )
    ]
)
