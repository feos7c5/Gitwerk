// swift-tools-version: 5.9
// Assembled by run.sh: the app's Git and server logic without its user interface, plus the tests.
import PackageDescription

let package = Package(
    name: "GitwerkTests",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/ibrahimcetin/libgit2.git", exact: "1.9.2")],
    targets: [
        .target(name: "GitwerkCore", dependencies: [.product(name: "libgit2", package: "libgit2")]),
        .testTarget(name: "GitwerkCoreTests", dependencies: ["GitwerkCore"]),
    ]
)
