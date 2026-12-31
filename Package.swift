// swift-tools-version: 6.0
// rife.cpp for apps on Apple's systems: swift/README.md. SwiftPM wants this file at the top of the repository; everything else of the package is in swift/
import PackageDescription

// The engine, built by swift/build.sh in the workflow `swift`. RIFE_XCFRAMEWORK: the path, from here, of one that you have built yourself
let engine: Target =
  if let path = Context.environment["RIFE_XCFRAMEWORK"] {
    .binaryTarget(name: "CRife", path: path)
  } else {
    .binaryTarget(
      name: "CRife", url: "https://github.com/playeriv65/rife.cpp/releases/download/swift-20261231/CRife.xcframework.zip",
      checksum: "0b2b9ffadafec17674618bd8aafa5caf71a6a7a71a35a15d5e2ba17daf613cfb")
  }

let package = Package(
  name: "rife.cpp",
  platforms: [.macOS(.v13), .iOS(.v16), .macCatalyst(.v16), .tvOS(.v16), .visionOS(.v1)],
  products: [.library(name: "Rife", targets: ["Rife"])],
  targets: [
    engine,
    .target(
      name: "Rife", dependencies: ["CRife"], path: "swift/Sources/Rife", resources: [.process("PrivacyInfo.xcprivacy")],
      linkerSettings: [
        .linkedLibrary("c++"), .linkedFramework("Metal"), .linkedFramework("Foundation"), .linkedFramework("IOKit", .when(platforms: [.macOS])),
      ]),
    .testTarget(name: "RifeTests", dependencies: ["Rife"], path: "swift/Tests", exclude: ["expected.py"]),
  ],
  swiftLanguageModes: [.v6]
)
