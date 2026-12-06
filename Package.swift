// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FuelPilotCore",
    products: [.library(name: "FuelMath", targets: ["FuelMath"])],
    targets: [
        .target(
            name: "FuelMath",
            path: "FuelPilotIOS/FuelPilotIOS",
            exclude: [
                "AppAttest.entitlements", "AppAttestation.swift", "CarPlaySceneDelegate.swift",
                "RouteStopsView.swift", "ContentView.swift", "Entitlements.plist", "FuelPilotIOSApp.swift", "PriceAlertService.swift",
                "FuelPilotModels.swift", "FuelPilotShortcuts.swift", "Info-CarPlay.plist",
                "Info.plist", "LocationManager.swift",
            ],
            sources: ["FuelMath.swift", "NavigationJournal.swift", "RouteLibrary.swift", "PriceAlertEvaluator.swift"]
        ),
        .testTarget(name: "FuelMathTests", dependencies: ["FuelMath"], path: "tests/FuelMathTests"),
    ]
)
