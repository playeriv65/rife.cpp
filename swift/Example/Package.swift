// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "frames",
  platforms: [.macOS(.v13)],
  dependencies: [.package(name: "rife.cpp", path: "../..")],  // yours: .package(url: "https://github.com/playeriv65/rife.cpp", from: "<version>")
  targets: [.executableTarget(name: "frames", dependencies: [.product(name: "Rife", package: "rife.cpp")])]
)
