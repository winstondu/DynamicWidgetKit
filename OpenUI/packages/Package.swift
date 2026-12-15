// swift-tools-version:6.4
import PackageDescription

let package = Package(
    name: "openui-app",
    platforms: [.iOS(.v17), .macOS(.v14)],
    dependencies: [.package(path: "..")],
    targets: []
)
