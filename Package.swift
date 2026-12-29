// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "TornilGPUMonitor",
  platforms: [.macOS(.v14)],
  products: [
    .executable(name: "TornilGPUMonitor", targets: ["TornilGPUMonitor"])
  ],
  targets: [
    .executableTarget(
      name: "TornilGPUMonitor",
      linkerSettings: [
        .linkedFramework("AppKit"),
        .linkedFramework("IOKit"),
        .linkedFramework("Metal"),
        .linkedFramework("Network")
      ])
  ]
)
