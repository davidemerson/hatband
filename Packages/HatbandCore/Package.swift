// swift-tools-version: 6.2
import PackageDescription

// The package's own code builds without a warning, and stays that way;
// dependencies are left to their authors.
let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
    name: "HatbandCore",
    platforms: [.iOS("26.0"), .macOS("15.0")],
    products: [
        .library(name: "HatbandCore", targets: ["HatbandCore"]),
    ],
    dependencies: [
        // Apple's CryptoKit API for Linux. Linked only on Linux; the app links CryptoKit.
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0"),
    ],
    targets: [
        .target(
            name: "HatbandCore",
            dependencies: [
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
            ],
            swiftSettings: strict
        ),
        .testTarget(
            name: "HatbandCoreTests",
            dependencies: ["HatbandCore"],
            swiftSettings: strict
        ),
        // Writes spec/vectors/cards.json; run through scripts/gen-vectors.sh.
        .executableTarget(
            name: "hatband-vectors",
            dependencies: ["HatbandCore"],
            swiftSettings: strict
        ),
    ]
)
