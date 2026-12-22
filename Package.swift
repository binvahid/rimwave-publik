// swift-tools-version: 6.0
import PackageDescription
import Foundation

// Some standalone Command Line Tools builds omit this search path when
// compiling a package's tests. Full Xcode supplies its own Testing plugin.
let testingPlugins = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
let needsPluginPath = FileManager.default.fileExists(atPath: testingPlugins + "/libTestingMacros.dylib")
    && !FileManager.default.fileExists(atPath: "/Applications/Xcode.app")

let package = Package(
    name: "Rimwave",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Rimwave"),
        .testTarget(name: "RimwaveTests", dependencies: ["Rimwave"],
                    swiftSettings: needsPluginPath ? [.unsafeFlags(["-plugin-path", testingPlugins])] : [])
    ],
    swiftLanguageModes: [.v5]
)
