// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Missho",
    platforms: [.macOS(.v13)],
    targets: [
        // 画面を持たない部分。試験できるよう、アプリと分けておく
        .target(name: "MisshoCore"),
        // メニューバーのアプリ。build.sh が、絵と言語ファイルを添えて MisshoM.app にする
        .executableTarget(name: "MisshoM", dependencies: ["MisshoCore"], path: "Sources/MisshoApp"),
        // 試験用の入れ物。この Mac の中だけで待ち受け、~ の下のファイルには触れない
        .executableTarget(name: "link-trial", dependencies: ["MisshoCore"]),
        .testTarget(name: "MisshoCoreTests", dependencies: ["MisshoCore"]),
    ]
)
