// swift-tools-version:5.10
// Eingebettete Kopie von swift-nio-ssh (Fork von Joannis Orlandos, Tag 0.4.0, Apache 2.0)
// mit einer kleinen Erweiterung: eigene Schlüsseltypen können einen abweichenden
// Algorithmus-Namen für die Anmeldung angeben (nötig für RSA mit rsa-sha2-512).
import PackageDescription

let package = Package(
    name: "GitwerkSSH",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "NIOSSH", targets: ["NIOSSH"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.81.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", "1.0.0"..<"4.0.0"),
        .package(url: "https://github.com/apple/swift-atomics.git", from: "1.0.2"),
    ],
    targets: [
        .target(
            name: "NIOSSH",
            dependencies: [
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOConcurrencyHelpers", package: "swift-nio"),
                .product(name: "NIOFoundationCompat", package: "swift-nio"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "Atomics", package: "swift-atomics"),
            ]
        )
    ]
)
