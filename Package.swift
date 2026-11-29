// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "phoenix",
    products: [
        .library(name: "Phoenix", targets: ["Phoenix"]),
        .executable(name: "phoenix", targets: ["PhoenixCLI"])
    ],
    dependencies: [
        .package(url: "https://github.com/bedrock-swift/waygate.git", revision: "c4d7324dbe83a012d6e80412747233c82b83b325"),
        .package(url: "https://github.com/bedrock-swift/nethernet.git", revision: "821f98e735904c3d32c7d5eaad02528907f26d29")
    ],
    targets: [
        .target(name: "Phoenix", dependencies: [.product(name: "WayGate", package: "waygate")]),
        .executableTarget(name: "PhoenixCLI", dependencies: [
            "Phoenix",
            .product(name: "WayGate", package: "waygate"),
            .product(name: "NetherNet", package: "nethernet")
        ]),
        .testTarget(name: "PhoenixTests", dependencies: ["Phoenix", .product(name: "WayGate", package: "waygate")])
    ]
)
