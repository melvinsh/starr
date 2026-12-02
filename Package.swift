// swift-tools-version: 6.1
import PackageDescription

let package = Package(
  name: "Starr",
  platforms: [.macOS(.v15)],
  products: [.executable(name: "Starr", targets: ["Starr"])],
  dependencies: [
    .package(url: "https://github.com/superuser404notfound/AetherEngine", exact: "7.78.0"),
    .package(url: "https://github.com/groue/GRDB.swift", exact: "7.12.1"),
  ],
  targets: [
    .target(name: "StarrCore", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
    .executableTarget(name: "Starr", dependencies: ["StarrCore", .product(name: "AetherEngine", package: "AetherEngine")]),
    .testTarget(name: "StarrCoreTests", dependencies: ["StarrCore"], resources: [.copy("Fixtures")]),
  ],
  swiftLanguageModes: [.v6]
)
