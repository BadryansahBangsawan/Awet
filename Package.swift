// swift-tools-version:5.9
import PackageDescription

// Builds with the Command Line Tools alone; there is no Xcode project.
// Run tests with scripts/test.sh: plain `swift test` skips every test here and still exits 0.
let package = Package(
    name: "Awet",
    defaultLocalization: "id",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Awet", targets: ["AwetApp"]),
        .executable(name: "awet-helper", targets: ["AwetHelper"]),
        .executable(name: "awet-cooler", targets: ["AwetCoolerGuard"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        // Shared contracts, formatting, strings, resources. Depends on nothing.
        .target(name: "AwetCore"),
        // Battery reading, charge control, hold engine, helper protocol.
        .target(name: "AwetBattery", dependencies: ["AwetCore"]),
        // Root daemon. Only thing that writes charge keys.
        .executableTarget(name: "AwetHelper", dependencies: ["AwetBattery"]),
        // Scanning, cleaning, uninstalling. Everything internal except the services.
        .target(name: "AwetEngine", dependencies: ["AwetCore"]),
        // CPU, GPU, memory, temperature, power, processes.
        .target(name: "AwetMonitor", dependencies: ["AwetCore"]),
        // SSD health, bytes written per disk and app, safe eject.
        .target(name: "AwetStorage", dependencies: ["AwetCore"]),
        // The FunCooler: its commands, the guard's rules, dew, places, the service.
        .target(name: "AwetCooler", dependencies: ["AwetCore"]),
        // Holds the connection to the cooler and turns it off when Awet is gone.
        .executableTarget(name: "AwetCoolerGuard", dependencies: ["AwetCooler"]),
        // Work setups: opening, closing, window places, triggers.
        .target(name: "AwetSetups", dependencies: ["AwetCore"]),
        // Claude Code and Codex: quota, sessions, prompts.
        .target(name: "AwetAgents", dependencies: ["AwetCore"]),
        // Design system: colours, type, tanks, vessels, controls.
        .target(name: "AwetUI", dependencies: ["AwetCore"]),
        // Main window rooms, onboarding, menu bar panel.
        .target(name: "AwetScreens", dependencies: ["AwetCore", "AwetUI"]),
        // Notch island and desktop mascot.
        .target(name: "AwetIsland", dependencies: ["AwetCore", "AwetUI"]),
        // Composition root: wires services to screens, updater, menu bar.
        .executableTarget(
            name: "AwetApp",
            dependencies: [
                "AwetCore", "AwetBattery", "AwetEngine", "AwetMonitor", "AwetAgents",
                "AwetStorage", "AwetSetups", "AwetCooler",
                "AwetUI", "AwetScreens", "AwetIsland",
                .product(name: "Sparkle", package: "Sparkle"),
            ]
        ),
        .testTarget(name: "AwetCoreTests", dependencies: ["AwetCore"]),
        .testTarget(name: "AwetBatteryTests", dependencies: ["AwetBattery"]),
        .testTarget(name: "AwetEngineTests", dependencies: ["AwetEngine"]),
        .testTarget(name: "AwetMonitorTests", dependencies: ["AwetMonitor"]),
        .testTarget(name: "AwetStorageTests", dependencies: ["AwetStorage"]),
        .testTarget(name: "AwetCoolerTests", dependencies: ["AwetCooler"]),
        .testTarget(name: "AwetSetupsTests", dependencies: ["AwetSetups"]),
        .testTarget(name: "AwetAgentsTests", dependencies: ["AwetAgents"]),
        .testTarget(name: "AwetUITests", dependencies: ["AwetUI"]),
        .testTarget(name: "AwetScreensTests", dependencies: ["AwetScreens"]),
        .testTarget(name: "AwetIslandTests", dependencies: ["AwetIsland"]),
        .testTarget(name: "AwetAppTests", dependencies: ["AwetApp"]),
    ]
)
