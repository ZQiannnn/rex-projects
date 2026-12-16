// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RexProjects",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path:".build/ghost/native/libghostty-spm")
    ],
    targets: [
        .executableTarget(name:"RexProjects", dependencies:[
            .product(name:"GhosttyTerminal", package:"libghostty-spm")
        ], path:"Sources", swiftSettings:[.swiftLanguageMode(.v5)])
    ]
)
