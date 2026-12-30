// swift-tools-version: 5.9
import PackageDescription

// The native AR code, with no Flutter dependency, so the ArcSite iOS app can link it directly as a Swift package.
// The Flutter plugin (../arcsite_reality.podspec) compiles the same sources together with ../Classes.
let package = Package(
    name: "ArcSiteRealityKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "ArcSiteRealityKit", targets: ["ArcSiteRealityKit"]),
    ],
    targets: [
        .target(
            name: "ArcSiteRealityKit",
            resources: [
                .process("Resources/ARFence.xcassets"),
                .process("Resources/ARCommon.xcassets"),
                .copy("Resources/FenceKit"),
                .copy("Resources/PrivacyInfo.xcprivacy"),
            ]
        ),
        .testTarget(
            name: "ArcSiteRealityKitTests",
            dependencies: ["ArcSiteRealityKit"]
        ),
    ]
)
