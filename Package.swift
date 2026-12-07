// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "mykiddy",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "MyKiddy", targets: ["DesktopCat"])],
    targets: [
        // 猫の頭脳（状態遷移・カーソルを押す判断）。AppKit に依存しない。
        .target(name: "CatCore"),
        // アプリ本体（透明ウィンドウ・描画・カーソル移動・メニュー）。
        .executableTarget(name: "DesktopCat", dependencies: ["CatCore"]),
        // 画面なしで頭脳を走らせて検算する。`swift run CatSim`
        .executableTarget(name: "CatSim", dependencies: ["CatCore"]),
    ]
)
