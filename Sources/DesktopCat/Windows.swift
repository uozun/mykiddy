import AppKit
import CatCore

/// 覗けるかもしれないウィンドウを読む。
/// 読むのは**四角だけ**（`kCGWindowBounds`・層・持ち主のプロセス番号・透明度）＝題名・中身は読まない（画面収録の許可は要らない）・外へは何も送らない。
/// 画面に出ている・ふつうの層（0＝メニューバー・Dock・通知等は除く）・自分（DesktopCat）以外・透明でない・小さすぎないもの。
/// 並び＝前から順（`CGWindowListCopyWindowInfo` の並び）・上の縁の見えている区間＝それより前のウィンドウがその線を覆っている所を除いた x の区間。
enum WindowList {
    /// 小さすぎるウィンドウ（ツールチップ・ポップオーバーの影等）は数えない。
    static let minSide: CGFloat = 60
    /// 縁の線がこの幅の内で前のウィンドウに覆われていたら、そこは隠れていると見る。
    static let hideBand: CGFloat = 2

    /// 1回の読み取り＝前から順の四角（AppKit の向き）と、その持ち主のプロセス番号。
    struct Scan {
        var frames: [CGRect] = []
        var owners: [pid_t] = []
        /// そのプロセスのいちばん前のウィンドウ（ミュージックのウィンドウ・縁の見えている区間は要らない）。
        func front(of pid: pid_t) -> PeekWindow? {
            owners.firstIndex(of: pid).map { PeekWindow(frame: frames[$0]) }
        }
    }

    static func scan() -> Scan {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return Scan() }
        // CG の座標＝主画面の左上が原点・y は下へ → AppKit＝主画面の左下が原点・y は上へ。
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let me = ProcessInfo.processInfo.processIdentifier
        var out = Scan()
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let owner = info[kCGWindowOwnerPID as String] as? Int32, owner != me,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  let b = info[kCGWindowBounds as String] as? NSDictionary,
                  let cg = CGRect(dictionaryRepresentation: b as CFDictionary),
                  cg.width >= minSide, cg.height >= minSide else { continue }
            out.frames.append(CGRect(x: cg.minX, y: top - cg.maxY, width: cg.width, height: cg.height))
            out.owners.append(owner)
        }
        return out
    }

    static func peekWindows(_ scan: Scan) -> [PeekWindow] {
        let frames = scan.frames
        return frames.indices.map { i in
            let f = frames[i]
            var edges: [ClosedRange<CGFloat>] = [f.minX...f.maxX]
            for g in frames[..<i] where g.minY <= f.maxY + hideBand && g.maxY >= f.maxY - hideBand {
                edges = edges.flatMap { e -> [ClosedRange<CGFloat>] in
                    guard g.minX < e.upperBound, g.maxX > e.lowerBound else { return [e] }
                    var rest: [ClosedRange<CGFloat>] = []
                    if g.minX > e.lowerBound { rest.append(e.lowerBound...g.minX) }
                    if g.maxX < e.upperBound { rest.append(g.maxX...e.upperBound) }
                    return rest
                }
            }
            return PeekWindow(frame: f, edges: edges)
        }
    }

    /// `[windows]` の行（DESKTOPCAT_DEBUG=1）：前から `limit` 枚の四角と縁の見えている区間。
    static func describe(_ windows: [PeekWindow], limit: Int = 4) -> String {
        let shown = windows.prefix(limit).map { w -> String in
            let f = w.frame
            let edges = w.edges.map { String(format: "%.0f–%.0f", $0.lowerBound, $0.upperBound) }.joined(separator: ",")
            return String(format: "(%.0f,%.0f %.0f×%.0f 縁 %@)", f.minX, f.minY, f.width, f.height, edges.isEmpty ? "なし" : edges)
        }
        return "[windows] \(windows.count) 枚・前から " + shown.joined(separator: " ") + (windows.count > limit ? " …" : "")
    }
}
