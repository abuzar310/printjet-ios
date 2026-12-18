// swift-tools-version: 6.0

import PackageDescription

// PrintJet for iPhone. Built and installed with xtool (https://github.com/xtool-org/xtool):
// the single library product below is the app.
let package = Package(
    name: "PrintJet",
    platforms: [
        .iOS(.v17),
    ],
    products: [
        .library(name: "PrintJet", targets: ["PrintJet"]),
    ],
    targets: [
        .target(
            name: "PrintJet",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
