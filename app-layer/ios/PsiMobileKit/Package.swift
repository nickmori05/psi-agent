// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PsiMobileKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "PsiMobileKit", targets: ["PsiMobileKit"])
    ],
    dependencies: [
        .package(path: "../../macos/psi-bot")
    ],
    targets: [
        .target(
            name: "PsiMobileKit",
            dependencies: [
                .product(name: "PsiCore", package: "psi-bot")
            ]
        ),
        .testTarget(
            name: "PsiMobileKitTests",
            dependencies: ["PsiMobileKit"]
        )
    ]
)
