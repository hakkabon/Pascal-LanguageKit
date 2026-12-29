// swift-tools-version: 6.1
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "Pascal-LanguageKit",
    platforms: [
        .macOS(.v13),
        .iOS(.v14),
    ],
    products: [
        .library(name: "PascalLanguage", targets: ["PascalLanguage"]),
        .library(name: "PascalConformance", targets: ["PascalConformance"]),
        .library(name: "PascalFrontendConformance", targets: ["PascalFrontendConformance"]),
    ],
    dependencies: [
        .package(url: "https://github.com/hakkabon/Grammar.git", .upToNextMinor(from: "0.9.4")),
        .package(url: "https://github.com/hakkabon/Lexer.git", .upToNextMinor(from: "0.12.6")),
        .package(url: "https://github.com/hakkabon/Parser.git", .upToNextMinor(from: "0.12.6")),
        .package(url: "https://github.com/hakkabon/Earley-Parser.git", .upToNextMinor(from: "0.10.9")),
        .package(url: "https://github.com/hakkabon/Incremental-Parsing.git", .upToNextMinor(from: "0.33.2")),
        .package(url: "https://github.com/hakkabon/Language-Tooling.git", .upToNextMinor(from: "0.10.12")),
    ],

    targets: [
        .target(
            name: "PascalLanguage",
            dependencies: [
                .product(name: "Grammar", package: "Grammar"),
                .product(name: "Lexer", package: "Lexer"),
                .product(name: "Parser", package: "Parser"),
                .product(name: "Earley-Parser", package: "Earley-Parser"),
                .product(name: "IncrementalParsing", package: "Incremental-Parsing"),
                .product(name: "LanguageTooling", package: "Language-Tooling"),
                .product(name: "LanguageExperimentProtocol", package: "Language-Tooling"),
            ],
            resources: [.process("Resources")],
        ),
        .target(name: "PascalConformance"),
        .target(
            name: "PascalFrontendConformance",
            dependencies: [
                "PascalLanguage", "PascalConformance",
                .product(name: "IncrementalParsing", package: "Incremental-Parsing"),
            ]
        ),
        .testTarget(
            name: "PascalLanguageTests",
            dependencies: [
                "PascalLanguage", "PascalConformance", "PascalFrontendConformance",
                .product(name: "IncrementalParsing", package: "Incremental-Parsing"),
                .product(name: "LanguageTooling", package: "Language-Tooling"),
            ]
        ),
    ]
)
