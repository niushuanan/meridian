// swift-tools-version: 6.0
import PackageDescription

// The data modules use explicit fields and Codable. Keep reflection for SwiftUI's dynamic properties.
let modelSettings: [SwiftSetting] = [
    .unsafeFlags(["-Xfrontend", "-disable-reflection-metadata"], .when(configuration: .release))
]

let package = Package(
    name: "Meridian",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Meridian", targets: ["Resident"]),
        .executable(name: "MeridianDashboard", targets: ["Dashboard"]),
        .executable(name: "meridian", targets: ["MeridianCLI"]),
        .executable(name: "meridian-verify", targets: ["Verify"])
    ],
    targets: [
        .target(name: "Instrument", swiftSettings: modelSettings),
        .target(name: "MenuPanel", dependencies: ["Instrument"], swiftSettings: modelSettings),
        .target(name: "WorkbenchCore", dependencies: ["Instrument"], swiftSettings: modelSettings),
        .executableTarget(name: "Resident", dependencies: ["Instrument", "MenuPanel"], swiftSettings: modelSettings),
        .executableTarget(name: "Dashboard", dependencies: ["Instrument", "MenuPanel", "WorkbenchCore"]),
        .executableTarget(name: "MeridianCLI", dependencies: ["Instrument", "WorkbenchCore"], swiftSettings: modelSettings),
        .executableTarget(name: "Verify", dependencies: ["Instrument", "WorkbenchCore"])
    ])
