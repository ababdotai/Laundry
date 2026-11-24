// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Laundry", platforms: [.macOS("26.0")],
                      targets: [.executableTarget(name: "Laundry"),
                                .testTarget(name: "LaundryTests", dependencies: ["Laundry"], path: "Tests/Swift")])
