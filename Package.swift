// swift-tools-version: 6.0
// rife.cpp for apps on macOS and iOS: swift/README.md. SwiftPM wants this file at the top of the repository; everything else of the package is in swift/
import PackageDescription

// The engine, built by swift/build.sh in the workflow `swift`. RIFE_XCFRAMEWORK: the path, from here, of one that you have built yourself
let engine: Target =
  if let path = Context.environment["RIFE_XCFRAMEWORK"] {
    .binaryTarget(name: "CRife", path: path)
  } else {
    .binaryTarget(
      name: "CRife", url: "https://github.com/playeriv65/rife.cpp/releases/download/swift-20261230/CRife.xcframework.zip",
      checksum: "4b12f11894125d067c3bf12e246ca9a345239199639e0d1e3e71b4ee69146ca4")
  }

let package = Package(
  name: "rife.cpp",
  platforms: [.macOS(.v13), .iOS(.v16)],
  products: [.library(name: "Rife", targets: ["Rife"])],
  targets: [
    engine,
    .target(
      name: "Rife", dependencies: ["CRife"], path: "swift/Sources/Rife",
      linkerSettings: [
        .linkedLibrary("c++"), .linkedFramework("Metal"), .linkedFramework("Foundation"), .linkedFramework("IOKit", .when(platforms: [.macOS])),
      ]),
    .testTarget(name: "RifeTests", dependencies: ["Rife"], path: "swift/Tests", exclude: ["expected.py"]),
  ],
  swiftLanguageModes: [.v6]
)
