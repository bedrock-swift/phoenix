// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "phoenix",
    products: [
        .library(name: "Phoenix", targets: ["Phoenix"]),
        .executable(name: "phoenix", targets: ["PhoenixCLI"])
    ],
    dependencies: [
        .package(url: "https://github.com/bedrock-swift/waygate.git", revision: "3b434be3cb39a8eccd5e3e371e062b7308f377f4"),
        .package(url: "https://github.com/bedrock-swift/nethernet.git", revision: "5f2a614618a93f3a94d9001c498dd1ecffb6ff04")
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
