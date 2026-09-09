// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "FuelPilotCore", products: [.library(name: "FuelMath", targets: ["FuelMath"])], targets: [.target(name: "FuelMath", path: "FuelPilotIOS/FuelPilotIOS", sources: ["FuelMath.swift"]), .testTarget(name: "FuelMathTests", dependencies: ["FuelMath"], path: "tests/FuelMathTests")])
