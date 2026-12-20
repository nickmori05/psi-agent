// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "PsiMacOS",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(name: "PsiCore", targets: ["PsiCore"]),
        .executable(name: "PsiApp", targets: ["PsiApp"]),
        .executable(name: "PsiSmoke", targets: ["PsiSmoke"])
    ],
    targets: [
        .target(
            name: "PsiCore"
        ),
        .executableTarget(
            name: "PsiApp",
            dependencies: ["PsiCore"]
        ),
        .executableTarget(
            name: "PsiSmoke",
            dependencies: ["PsiCore"]
        ),
        .testTarget(
            name: "PsiCoreTests",
            dependencies: ["PsiCore"]
        )
    ]
)
