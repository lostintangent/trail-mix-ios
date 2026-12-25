// swift-tools-version: 6.4
import PackageDescription

let mainActor: [SwiftSetting] = [.defaultIsolation(MainActor.self)]

let package = Package(
    name: "TrailMix",
    platforms: [.iOS("27.2"), .macOS("27.0")],
    products: [
        .library(name: "Mailroom", targets: ["Mailroom"]),
        .library(name: "Mailbox", targets: ["Mailbox"]),
    ],
    targets: [
        .target(name: "Mailroom", path: "Sources/Shared/Mailroom"),
        .target(
            name: "Mailbox", dependencies: ["Mailroom"], path: "Sources/Features/Mailbox",
            resources: [.process("Resources")], swiftSettings: mainActor),
        .testTarget(
            name: "MailroomTests", dependencies: ["Mailroom"], path: "Tests/Shared/MailroomTests",
            resources: [.copy("Fixtures/push-interop.json")]),
        .testTarget(
            name: "MailboxTests", dependencies: ["Mailbox"], path: "Tests/Features/MailboxTests", resources: [.copy("Fixtures/Mailbox.json")],
            swiftSettings: mainActor),
    ]
)
