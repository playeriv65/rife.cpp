// swift-tools-version: 6.0
// rife.cpp for apps on Apple's systems: swift/README.md. SwiftPM wants this file at the top of the repository; everything else of the package is in swift/
import PackageDescription

// The engine, built by swift/build.sh in the workflow `swift`. RIFE_XCFRAMEWORK: the path, from here, of one that you have built yourself
let engine: Target =
  if let path = Context.environment["RIFE_XCFRAMEWORK"] {
    .binaryTarget(name: "CRife", path: path)
  } else {
    .binaryTarget(
      name: "CRife", url: "https://github.com/playeriv65/rife.cpp/releases/download/swift-20270102/CRife.xcframework.zip",
      checksum: "c4e12d5e4e43a66fa9c0cbb29af14a71543e6e7bdadd468d8ce3ef3285540028")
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
