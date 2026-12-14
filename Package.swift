// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FlowBetter",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "ObjCGuard", path: "Sources/ObjCGuard"),
        .executableTarget(name: "FlowBetter", dependencies: ["ObjCGuard"], path: "Sources/FlowBetter")
    ]
)
