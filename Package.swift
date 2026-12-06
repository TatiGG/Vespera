// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "PlatenMac", platforms: [.macOS(.v13)], products: [.executable(name: "PlatenMac", targets: ["PlatenMac"])], targets: [.executableTarget(name: "PlatenMac", resources: [.process("Resources")]), .testTarget(name: "PlatenMacTests", dependencies: ["PlatenMac"])])

