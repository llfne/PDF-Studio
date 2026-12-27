// swift-tools-version:5.9
// ZIPFoundation 0.9.21 (e7048f0569f0ba37df26f8357f560b9d25e9a284).
// Only the Apple Compression target is needed by the iOS client.
import PackageDescription
let package = Package(
    name: "ZIPFoundation", platforms: [.iOS(.v16)],
    products: [.library(name: "ZIPFoundation", targets: ["ZIPFoundation"])],
    targets: [.target(name: "ZIPFoundation", resources: [.copy("Resources/PrivacyInfo.xcprivacy")])]
)
