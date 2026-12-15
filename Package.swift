// swift-tools-version:6.0
// APRSCore: the APRS protocol layer, ported from APRS++'s `core/` module (plain Swift, no UIKit),
// so it builds and tests on the Mac with `swift test`.
import PackageDescription

let package = Package(
    name: "APRSCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "APRSCore", targets: ["APRSCore"])],
    targets: [
        .target(name: "APRSCore"),
        .testTarget(
            name: "APRSCoreTests",
            dependencies: ["APRSCore"],
            resources: [.copy("Resources/uvpro-beacon-22050.raw")]
        ),
    ],
    swiftLanguageModes: [.v5]
)
