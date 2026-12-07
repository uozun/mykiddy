import AppKit
import CatCore

/// ミュージック.app が再生中か・最前面か。
/// 再生中か＝ミュージックが Mac の中へ出す再生の状態の通知（`com.apple.Music.playerInfo` の `Player State`）を聞くだけ
/// ＝許可は要らない・外へは何も送らない（⚠️ Apple の公開資料には無い形＝macOS の更新で変わりうる）。
/// 起動した時に鳴っている曲は、次の通知（曲が変わる・止める・また再生する）まで分からない＝そのまま。
@MainActor
final class MusicWatch {
    static let bundleID = "com.apple.Music"
    private(set) var playing = false
    /// 曲に BPM があればそれ（通知に入っていた時だけ・無ければ nil＝`MusicEdge` の既定のテンポ）。
    private(set) var tempo: Double?
    private var observer: NSObjectProtocol?

    init() {
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.Music.playerInfo"), object: nil, queue: .main) { note in
            let state = note.userInfo?["Player State"] as? String
            let bpm = (note.userInfo?["BPM"] as? NSNumber)?.doubleValue
            MainActor.assumeIsolated { [weak self] in
                self?.playing = state == "Playing"
                // （ありえない値は使わない）
                self?.tempo = bpm.flatMap { $0 >= 40 && $0 <= 240 ? $0 : nil }
            }
        }
    }

    /// 最前面のアプリがミュージックなら、そのプロセス番号（ウィンドウをそのアプリに絞る）。
    var frontmost: pid_t? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == Self.bundleID else { return nil }
        return app.processIdentifier
    }

    /// 頭脳へ渡すもの＝再生中で最前面で、ウィンドウがある時だけ。why＝nil の時のわけ（`[music]` の行）。
    func edge(_ scan: WindowList.Scan) -> (edge: MusicEdge?, why: String) {
        guard playing else { return (nil, "止まっている") }
        guard let pid = frontmost else { return (nil, "最前面でない") }
        guard let w = scan.front(of: pid) else { return (nil, "ウィンドウが無い") }
        return (tempo.map { MusicEdge(window: w, tempo: $0) } ?? MusicEdge(window: w), "")
    }

    static func describe(_ edge: MusicEdge?, why: String) -> String {
        guard let e = edge else { return "[music] なし（\(why)）" }
        let f = e.window.frame
        return String(format: "[music] 再生中・最前面 (%.0f,%.0f %.0f×%.0f) テンポ %.0f", f.minX, f.minY, f.width, f.height, e.tempo)
    }
}
