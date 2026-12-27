// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "OneLink",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "OneLink", targets: ["OneLink"])],
    dependencies: [
        .package(url: "https://github.com/apple/swift-certificates.git", from: "1.16.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle.git", from: "2.11.0")
    ],
    targets: [
        .target(name: "LinkCore", dependencies: [.product(name: "X509", package: "swift-certificates")]),
        .executableTarget(
            name: "OneLink",
            dependencies: ["LinkCore", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "LinkCoreTests", dependencies: ["LinkCore"])
    ]
)
