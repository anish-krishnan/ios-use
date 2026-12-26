// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "QuoteLab",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "QuoteLab", targets: ["QuoteLab"]),
               .executable(name: "compare-demo", targets: ["CompareDemo"])],
    targets: [
        .target(name: "QuoteLab"),
        .executableTarget(name: "CompareDemo", dependencies: ["QuoteLab"]),
        .testTarget(name: "QuoteLabTests", dependencies: ["QuoteLab"])
    ]
)
