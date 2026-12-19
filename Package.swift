// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ShiyueCore", platforms: [.macOS(.v13), .iOS(.v17)],
    targets: [
        .target(name: "NativeReader", path: "Shiyue/Native", linkerSettings: [
            .linkedLibrary("sqlite3"), .linkedLibrary("z"),
            .linkedLibrary("iconv", .when(platforms: [.iOS, .macOS])),
            .linkedLibrary("crypto", .when(platforms: [.linux]))
        ]),
        .target(name: "ReaderCore", dependencies: ["NativeReader"], path: "Shiyue/Core"),
        .testTarget(name: "ReaderTests", dependencies: ["ReaderCore"], path: "Tests",
                    resources: [.copy("Fixtures")])
    ]
)
