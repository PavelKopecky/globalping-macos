// swift-tools-version: 6.0
import PackageDescription

let package = Package(
	name: "GlobalpingKit",
	platforms: [
		.macOS(.v15),
	],
	products: [
		.library(name: "GlobalpingKit", targets: ["GlobalpingKit"]),
	],
	targets: [
		.target(
			name: "GlobalpingKit",
			// Location names from the globalping.io website (`src/assets/json`).
			resources: [.process("Resources")]
		),
		.executableTarget(
			name: "globalping-smoke",
			dependencies: ["GlobalpingKit"]
		),
		.testTarget(
			name: "GlobalpingKitTests",
			dependencies: ["GlobalpingKit"],
			resources: [.copy("Fixtures")]
		),
	]
)
