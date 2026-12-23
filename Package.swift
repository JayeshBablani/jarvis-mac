// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "JarvisMac",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "JarvisMac", targets: ["JarvisMac"])
    ],
    targets: [
        .executableTarget(
            name: "JarvisMac",
            path: "Sources/JarvisMac"
        )
    ]
)
