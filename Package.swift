// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SwiftyTerm",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.99.4"),
    ],
    targets: [
        .executableTarget(
            name: "SwiftyTerm",
            dependencies: [.product(name: "SwiftTerm", package: "SwiftTerm")],
            resources: [.copy("ShellIntegration")]
        ),
    ]
)
