import AppKit
import CatCore

/// 確かめ用：動いている猫をコマ送りの絵にする（`DESKTOPCAT_FILM=/path/out.png`）。止め絵（DESKTOPCAT_SHEET）では
/// 分からない「つなぎ・向きの変え方・しっぽの遅れ」を見る。
/// - `FILM_CLIP=walk`＝その動きの1周期を FILM_COUNT コマに分けて、向きごとに1段ずつ描く
///   （`FILM_HEADINGS=0,1.57`＝向きを選ぶ・`FILM_ZOOM=2`＝コマを大きく描く）
/// - 無ければ、頭脳を仮想のカーソルで走らせる。`FILM_FROM`（秒）から `FILM_STEP`（秒）おきに FILM_COUNT コマ。
///   `FILM_SCENE=idle`（カーソルを動かさない）／`push`（1回だけ右の端の近くへ動かして止めたまま＝端まで押して飽きる所）／`play`（ときどき動かす・既定）／`chase`（止めずに動かし続ける＝PawCheck の
///   追いかける検算と同じ）／`circle`（猫のまわりで回し続ける＝PAWCHECK_SCENE=circle と同じ）。`FILM_POKE=秒`（idle で、その秒に1回だけカーソルを動かす＝寝ている所を起こす）。`FILM_SEED`＝頭脳の乱数の種（chase はカーソルの種も）。
///   動きが変わった時刻を標準出力に出す＝先に FILM_COUNT=0 で流して、見たい所の時刻を探す（`FILM_UNTIL`＝流す秒・既定 120）。
///   回す回数はアプリと同じ（既定）＝少ない回数でのコマ飛びがそのまま絵に出る（コマの間は前の絵のまま）。
///   つなぎ（立つ⇄座る・寝る）ごとにコマ数と1コマの跳びを出す（`FILM_TICKS=1` で1コマずつ）。
///   `FILM_RATE=60`＝その回数で回す（なめらかに撮る）・`FILM_RATE=brain`＝頭脳の推奨のまま（つなぎの間も上げない＝比べる用）。
/// - `FILM_FRIEND=1`＝2匹（friend）で頭脳どおりに走らせる＝アプリの `makeCats` と同じ作り方（子猫が兄・マンチカンが弟・
///   `asElder`／`asYounger` を掛けて `CatFriends` を通す）。1コマ＝2匹の真ん中を中心に、画面の上の `FILM_SPAN`（幅・既定 560pt）の範囲を
///   そのままの大きさで（奥＝画面の上の猫ほど後ろ・アプリと同じ）。カーソルの動かし方（FILM_SCENE・FILM_POKE）・FILM_SEED・FILM_RATE は1匹と同じ
///   （circle は兄のまわりで回す・追いかけっこは `FILM_SCENE=idle` で放っておくと出る＝途中で動かすのは `FILM_POKE`）。標準出力＝2匹のこと（`★ 譲る（0→1・チョンと渡す）`・横取り・並んで眺める・追いかけっこ（始め・入れ替わる・おしまい・カーソルが動いてやめた・目線で見る→うずうず）＝`CatFriends.Output.event`）と、
///   `FILM_WINDOW=x,y,幅,高さ`＝仮のウィンドウ（AppKit の向き・1440×900 の中）＝`CatFriends.step` に渡して枠を描き、カーソルは 1〜4 秒おきに、ウィンドウの上で2回（2匹を引き連れる）→上から中へ入れて中で3回、をくり返す
///   （2匹で上の縁から覗く）＝最後に「縁で覗いていた」の行（描いた両前足の先の真ん中と縁の線の高さのずれ）。
///   `FILM_MUSIC=始め秒,終わり秒`（終わりは無くてもよい）＝その間ミュージックが最前面で再生中のつもりで `CatFriends.step(…, music:)` に渡す
///   ＝ウィンドウは `FILM_MUSIC_WINDOW=x,y,幅,高さ`（既定 420,220,600,420）・テンポは `FILM_TEMPO`（既定＝`MusicEdge` の既定）・鳴っている間は枠を描く・
///   最後に「ゆらゆらしていた」の行（猫ごとのうなずき・両耳の真ん中の上下の振れ・2匹のうなずきの相関）。カーソルの動かし方は FILM_SCENE のまま。
///   猫ごとの動きの変わり目（兄／弟）＝くわえて運ぶ（carry）・ついて行く場面もここで探す・人がカーソルを動かした時刻（猫が弾いたのと見分ける）。
///   絵の印＝赤い点がカーソル・輪が見る先（`CatPose.lookAt`＝水色が兄・黄緑が弟）・コマの2行目に直前 2 秒の ★・「間」は画面の上（かっこ内は床の上＝`friendGap` と比べる方）。
///   ⚠️ 時刻は回す回数で変わる（頭脳の dt が変わる）＝FILM_COUNT=0 で探す時と撮る時で FILM_RATE をそろえる。
///   弟が兄のしっぽをチョンチョンした回は、最後に「しっぽを突いたコマ」の行（描いた前足の先と、兄の描いたしっぽの先のずれ・前足の伸び具合）を出す。
/// - `FILM_WALK=秒`（絵は書かない）＝足の運び（FILM_CLIP・既定 carry）で向きごとにまっすぐ歩かせ、アプリと同じ回数で、頭（Head_0・耳）の
///   体に対する1コマの動き・カクッ（前のコマの動きとの差）・口先とカーソルのずれ・首の角度を出す（既定＝16の向き・FILM_TICKS=1 で1コマずつ）。
/// - 赤い点＝カーソルの所（頭脳を走らせた時）・前足の先／口先（FILM_CLIP のチョン・くわえる動き）。
@MainActor
enum Film {
    /// 1コマに切り出す範囲（CatRenderer.viewSize の中）。
    private static let crop = CGRect(x: 30, y: 55, width: 260, height: 215)

    /// 1コマ＝猫の絵（足元がコマの anchor からどれだけずれているか）・文字・カーソルの所・見る先（anchor からの差）。
    private struct Cell {
        var layers: [(image: CGImage, at: CGVector)]
        var label: String
        var mark: CGVector?
        var looks: [(at: CGVector, color: CGColor)] = []
        /// 仮のウィンドウ（FILM_WINDOW・anchor からの差の四角）＝猫より先に描く（アプリの猫はいちばん前に描く）。
        var window: CGRect?
        /// FILM_FRIEND の仮のウィンドウ（何枚も）と画面の枠（anchor からの差の四角）。
        var frames: [CGRect] = []
        var screen: CGRect?
    }

    /// 頭脳を走らせる時の仮想のカーソル（FILM_SCENE の動かし方）。
    private struct Pointer {
        let idle: Bool
        // push＝1回だけ右の端の近くへ動かして、あとは止めたまま（端まで押して飽きる所＝そっぽを向く向き直りを見る）。
        let push: Bool
        // FILM_POKE＝（idle で）その秒に1回だけカーソルを動かす＝寝ている所を起こす。
        let poke: Double?
        // chase＝カーソルを止めずに動かし続ける（PawCheck の追いかける検算と同じ動かし方）。
        var restless: RestlessCursor?
        // circle＝カーソルを猫のまわりで回し続ける（OrbitCursor＝PawCheck の PAWCHECK_SCENE=circle と同じ回し方）。
        var orbit: OrbitCursor?
        var rng = SeededRNG(seed: 11)
        var point = CGPoint(x: 700, y: 450)
        // FILM_WINDOW＝ウィンドウの上で2回動かして2匹を引き連れる→上から中へ入れて中で3回→また上へ、をくり返す（play のまま）。
        let area: CGRect?
        var areaMoves = 0
        var move: (from: CGPoint, to: CGPoint, start: Double, length: Double)?
        var nextMove: Double
        /// この tick に人（仮想のカーソル）が動かし始めた（play・push・poke の時だけ＝chase・circle は動かし続ける）。
        var started = false

        init(env: [String: String]) {
            idle = env["FILM_SCENE"] == "idle"
            push = env["FILM_SCENE"] == "push"
            poke = env["FILM_POKE"].flatMap(Double.init)
            let seed = env["FILM_SEED"].flatMap(UInt64.init) ?? 1
            restless = env["FILM_SCENE"] == "chase" ? RestlessCursor(seed: seed) : nil
            orbit = env["FILM_SCENE"] == "circle" ? OrbitCursor(seed: seed) : nil
            nextMove = poke ?? 3.0
            area = Film.window(env)?.frame.insetBy(dx: 20, dy: 20)
            if let a = area { point = CGPoint(x: a.midX, y: min(a.maxY + 170, 860)) }
        }

        mutating func step(now t: Double, dt: Double, cat: CGPoint) {
            started = false
            if orbit != nil {
                orbit!.step(now: t, dt: dt, cat: cat)
                point = orbit!.point
            } else if restless != nil {
                restless!.step(now: t, dt: dt)
                point = restless!.point
            } else if !idle || poke != nil {
                if move == nil, t >= nextMove {
                    let to = push ? CGPoint(x: 1300, y: 300)
                        : area.map { a -> CGPoint in
                            defer { areaMoves += 1 }
                            // （上の2回＝ウィンドウの幅の内で縁より上・中の3回＝ウィンドウの中）
                            if areaMoves % 5 < 2 {
                                return CGPoint(x: .random(in: a.minX...a.maxX, using: &rng), y: .random(in: min(a.maxY + 120, 840)...min(a.maxY + 220, 870), using: &rng))
                            }
                            return CGPoint(x: .random(in: a.minX...a.maxX, using: &rng), y: .random(in: a.minY...a.maxY, using: &rng))
                        }
                        ?? CGPoint(x: .random(in: 100...1340, using: &rng), y: .random(in: 100...800, using: &rng))
                    move = (point, to, t, .random(in: 0.4...1.2, using: &rng))
                    started = true
                }
                if let m = move {
                    let u = min(1, (t - m.start) / m.length)
                    point = CGPoint(x: (m.from.x + (m.to.x - m.from.x) * u).rounded(.down),
                                    y: (m.from.y + (m.to.y - m.from.y) * u).rounded(.up))
                    if u >= 1 {
                        move = nil
                        // （FILM_WINDOW＝ウィンドウの中で作業している人＝間を短く）
                        nextMove = push || poke != nil ? .infinity : t + (area != nil ? .random(in: 1...4, using: &rng) : .random(in: 2...14, using: &rng))
                    }
                }
            }
        }

        /// 猫が動かした先へ。
        mutating func warp(to w: CGPoint) {
            point = CGPoint(x: w.x.rounded(.down), y: w.y.rounded(.up))
            restless?.warp(to: w)
        }
    }

    /// FILM_WINDOW=x,y,幅,高さ（AppKit の向き＝左下が原点・1440×900 の画面の中）＝仮のウィンドウ（2匹で覗く）。
    nonisolated static func window(_ env: [String: String]) -> PeekWindow? {
        guard let v = env["FILM_WINDOW"]?.split(separator: ",").compactMap({ Double($0) }), v.count == 4 else { return nil }
        return PeekWindow(frame: CGRect(x: v[0], y: v[1], width: v[2], height: v[3]))
    }

    /// FILM_MUSIC＝ミュージックが鳴っている間（始め・終わり）・そのウィンドウ・テンポ。
    nonisolated static func music(_ env: [String: String]) -> (from: Double, until: Double, edge: MusicEdge)? {
        guard let v = env["FILM_MUSIC"]?.split(separator: ",").compactMap({ Double($0) }), let from = v.first else { return nil }
        let r = env["FILM_MUSIC_WINDOW"]?.split(separator: ",").compactMap { Double($0) } ?? []
        let frame = r.count == 4 ? CGRect(x: r[0], y: r[1], width: r[2], height: r[3]) : CGRect(x: 420, y: 220, width: 600, height: 420)
        let tempo = env["FILM_TEMPO"].flatMap(Double.init)
        let edge = tempo.map { MusicEdge(window: PeekWindow(frame: frame), tempo: $0) } ?? MusicEdge(window: PeekWindow(frame: frame))
        return (from, v.count > 1 ? v[1] : .infinity, edge)
    }

    static func run(to path: String) {
        guard let cat = loadCat(tuning: CatTuning()) else { return }
        let env = ProcessInfo.processInfo.environment
        if let seconds = env["FILM_WALK"].flatMap(Double.init) {
            walk(cat, seconds: seconds, env: env)
            return
        }
        let count = env["FILM_COUNT"].flatMap(Int.init) ?? 32
        let cols = env["FILM_COLS"].flatMap(Int.init) ?? 8
        if env["FILM_FRIEND"].map({ $0 != "0" }) ?? false {
            guard let munchkin = loadCat(tuning: CatTuning(), name: "munchkin", override: false) else {
                print("マンチカンのモデルが読めない")
                return
            }
            let span = env["FILM_SPAN"].flatMap(Double.init).map { CGFloat($0) } ?? 560
            let size = CGSize(width: span, height: (span * 0.65).rounded())
            // 2匹の真ん中の足元＝コマの横の真ん中・縦は1匹の時の切り出しと同じ余白（下 60pt・上 155pt）の間の真ん中。
            let anchor = CGPoint(x: size.width / 2, y: 60 + (size.height - crop.height) / 2)
            let cells = friends([cat, munchkin], env: env, count: count, anchor: anchor)
            write(cells, size: size, anchor: anchor, cols: cols, env: env, to: path)
            return
        }
        var cells: [Cell] = []
        if let name = env["FILM_CLIP"], let action = CatAction(rawValue: name) {
            let headings = env["FILM_HEADINGS"].map { $0.split(separator: ",").compactMap { Double($0) }.map { CGFloat($0) } }
                ?? [0, -CGFloat.pi / 2, CGFloat.pi * 0.75]
            for heading in headings {
                for k in 0..<count {
                    var pose = CatPose(position: .zero)
                    pose.action = action
                    pose.heading = heading
                    let u = Double(k) / Double(count)
                    pose.actionTime = u * cat.model.duration(action)
                    pose.gaitPhase = u * 2 * .pi
                    pose.pawExtension = action.isPaw ? CGFloat(u) : 0
                    if action.isPaw {
                        // 頭脳と同じく、構えた所（tapReach・使う前足の前 tapLane）のカーソルへ前足を合わせる。
                        let t = tuned(for: cat)
                        pose.pawTip = floorOffset(screenHeading: heading, forward: t.tapReach,
                                                  right: action.isLeftPaw ? -t.tapLane : t.tapLane, tilt: t.floorTilt)
                    }
                    if action == .cling {
                        pose.pawTip = floorStep(screenHeading: heading, length: tuned(for: cat).clingReach, tilt: CatTuning().floorTilt)
                    }
                    if action.isCarry { pose.pawTip = tuned(for: cat).carryMouth(heading) }
                    if action == .carryPick {
                        // 拾う＝体ごと沈めて口先を床へ・起きる（0→1→0）
                        pose.pawExtension = CGFloat(1 - abs(1 - 2 * u))
                        pose.pawTip = tuned(for: cat).carryMouth(heading, pick: pose.pawExtension)
                    }
                    cat.reset()
                    for i in 0..<20 { cat.update(pose, now: Double(i) * 0.05) }
                    let mark = action.isPaw || action.isCarry || action == .carryPick ? pose.pawTip : nil
                    if let image = cat.snapshot(scale: 2) {
                        cells.append(Cell(layers: [(image, .zero)], label: String(format: "%.2f", u), mark: mark))
                    }
                }
            }
        } else {
            let from = env["FILM_FROM"].flatMap(Double.init) ?? 0
            let step = env["FILM_STEP"].flatMap(Double.init) ?? 1.0 / 15
            var pointer = Pointer(env: env)
            let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900)]
            var brain = CatBrain(start: CGPoint(x: 300, y: 300), now: 0,
                                 seed: env["FILM_SEED"].flatMap(UInt64.init) ?? 7, tuning: tuned(for: cat))
            var t = 0.0
            // 既定＝アプリと同じ回数で回す（頭脳の推奨・つなぎの間は描く側が上げる）＝コマ飛びが絵に出る。
            // ⚠️ 前は既定が 60回/秒＝アプリよりなめらかに映り、寝る間 4回/秒の「カクカク」を見逃した。
            // FILM_RATE=60 など数字＝その回数で回す・brain＝比べる用に頭脳の推奨のまま（つなぎの間も上げない）。
            let fixedRate = env["FILM_RATE"].flatMap(Double.init)
            let appRate = fixedRate == nil
            let brainRate = env["FILM_RATE"] == "brain"
            var rate = fixedRate ?? 60
            var trans: (start: Double, ticks: Int, maxStep: Float, sum: Float, bone: String, at: Double)?
            var last: (CatMode, CatAction)?
            let end = count > 0 ? from + step * Double(count) : (env["FILM_UNTIL"].flatMap(Double.init) ?? 120)
            var shot = 0
            while t < end {
                t += 1.0 / rate
                pointer.step(now: t, dt: 1.0 / rate, cat: brain.pose.position)
                let out = brain.step(now: t, pointer: pointer.point, screens: screens)
                if let w = out.warp { pointer.warp(to: w) }
                cat.update(out.pose, now: t)
                if appRate {
                    rate = brainRate ? out.frameRate : cat.frameRate(brain: out.frameRate)
                    // つなぎの間の1コマの跳び（骨の目印がいちばん動いた距離）を出す。
                    if cat.transitioning || trans != nil {
                        if trans == nil { trans = (t, 0, 0, 0, "", 0) }
                        trans!.ticks += 1
                        if cat.tickStep > trans!.maxStep { trans!.bone = cat.tickStepBone; trans!.at = cat.transitionPoint }
                        trans!.maxStep = max(trans!.maxStep, cat.tickStep)
                        if env["FILM_TICKS"] != nil {
                            print(String(format: "    %.3f p %.2f 跳び %.1fpt %@", t, cat.transitionPoint, cat.tickStep, cat.tickStepBone))
                        }
                        trans!.sum += cat.tickStep
                        if !cat.transitioning {
                            print(String(format: "  つなぎ %.2f〜%.2f: %d コマ・1コマの跳び 最大 %.1fpt（%@・p %.2f）・平均 %.1fpt", trans!.start, t,
                                         trans!.ticks, trans!.maxStep, trans!.bone, trans!.at, trans!.sum / Float(trans!.ticks)))
                            trans = nil
                        }
                    }
                }
                if last.map({ $0 != (out.mode, out.pose.action) }) ?? true {
                    print(String(format: "%7.2f  %@ / %@  向き %.2f", t, out.mode.rawValue, out.pose.action.rawValue, out.pose.heading))
                    last = (out.mode, out.pose.action)
                }
                while shot < count, t >= from + step * Double(shot) {  // 回す回数が少ない時は、同じ絵を続けて撮る（画面でもその間は前の絵のまま）
                    shot += 1
                    if let image = cat.snapshot(scale: 2) {
                        let p = pointer.point
                        cells.append(Cell(layers: [(image, .zero)], label: String(format: "%.2f %@", t, out.pose.action.rawValue),
                                          mark: CGVector(dx: p.x - out.pose.position.x, dy: p.y - out.pose.position.y)))
                    }
                }
            }
        }
        // 1匹の時＝足元を切り出す範囲の中の同じ所に置く。
        write(cells, size: crop.size, anchor: CGPoint(x: CatRenderer.feet.x - crop.minX, y: CatRenderer.feet.y - crop.minY),
              cols: cols, env: env, to: path)
    }

    /// FILM_FRIEND：2匹をアプリと同じ作り方で `CatFriends` に通して走らせ、2匹の真ん中を中心に1コマずつ撮る。
    private static func friends(_ cats: [CatRenderer], env: [String: String], count: Int, anchor: CGPoint) -> [Cell] {
        let names = ["兄", "弟"]
        let lookColors = [CGColor(red: 0.1, green: 0.6, blue: 0.95, alpha: 0.95), CGColor(red: 0.45, green: 0.8, blue: 0.1, alpha: 0.95)]
        let from = env["FILM_FROM"].flatMap(Double.init) ?? 0
        let step = env["FILM_STEP"].flatMap(Double.init) ?? 1.0 / 15
        let seed = env["FILM_SEED"].flatMap(UInt64.init) ?? 7
        let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900)]
        let tilt = CatTuning().floorTilt
        var pointer = Pointer(env: env)
        let windows = Film.window(env).map { [$0] } ?? []
        let music = Film.music(env)
        // ゆらゆらしていた tick＝猫ごとのうなずき（rad）と両耳の付け根の真ん中の高さ（足元から・画面の上）・2匹とも揺れていた tick のうなずきの組。
        var grooves: [[(roll: Float, head: CGFloat)]] = Array(repeating: [], count: cats.count)
        var groovePairs: [(Float, Float)] = []
        // 覗いたコマ（2匹とも伏せて覗く所に着いた）＝描いた前足の先と縁の線の高さのずれ（画面の上）。
        var peekShots = 0, peekGap: CGFloat = 0, peekSum: CGFloat = 0
        // アプリの makeCats と同じ＝並びの先が兄（子猫）・次が弟（マンチカン）・friend の時だけ性格を掛ける・2匹目は 160pt 右から。
        var friends = CatFriends(cats.indices.map { i -> CatBrain in
            var tuning = tuned(for: cats[i])
            if i == 0 { tuning.asElder() } else { tuning.asYounger() }
            return CatBrain(start: CGPoint(x: 300 + CGFloat(i) * 160, y: 300), now: 0, seed: seed &+ UInt64(i) * 1000, tuning: tuning)
        }, seed: seed &+ 0x5EED)
        for c in cats { c.reset() }
        let fixedRate = env["FILM_RATE"].flatMap(Double.init)
        let brainRate = env["FILM_RATE"] == "brain"
        var rate = fixedRate ?? 60
        var last: [(CatMode, CatAction)?] = Array(repeating: nil, count: cats.count)
        var lastEvent: (at: Double, text: String)?
        let end = count > 0 ? from + step * Double(count) : (env["FILM_UNTIL"].flatMap(Double.init) ?? 120)
        var t = 0.0
        var shot = 0
        var cells: [Cell] = []
        // 弟が兄のしっぽの先を突いた（前足を伸ばしきった）コマ＝描いた前足の先としっぽの先のずれ（画面の上）・前足の伸び具合。
        var pokes = 0, pokeGap: CGFloat = 0, pokeRatio: Float = 0, tailGap: CGFloat = 0
        // 寝ている兄のしっぽの上下を弟が見ている tick＝兄の描いたしっぽの先の高さ（足元から・画面の上）・弟の頭の上げ（うつむきの反対・rad）。
        var beats: [(tail: CGFloat, ears: CGFloat)] = []
        defer {
            for i in grooves.indices where grooves[i].count > 2 {
                let g = grooves[i]
                print(String(format: "（%@がゆらゆらしていた %d tick：うなずき %.2f〜%.2f rad・両耳の真ん中の高さ %.1f〜%.1fpt）", names[i], g.count,
                             g.map(\.roll).min() ?? 0, g.map(\.roll).max() ?? 0, g.map(\.head).min() ?? 0, g.map(\.head).max() ?? 0))
            }
            if groovePairs.count > 2 {
                let n = Float(groovePairs.count)
                let ma = groovePairs.map(\.0).reduce(0, +) / n, mb = groovePairs.map(\.1).reduce(0, +) / n
                let cov = groovePairs.map { ($0.0 - ma) * ($0.1 - mb) }.reduce(0, +)
                let va = groovePairs.map { pow($0.0 - ma, 2) }.reduce(0, +), vb = groovePairs.map { pow($0.1 - mb, 2) }.reduce(0, +)
                print(String(format: "（2匹ともゆらゆらしていた %d tick：うなずきの相関 %.2f（弟は半拍遅れ））", groovePairs.count, va > 0 && vb > 0 ? cov / sqrt(va * vb) : 0))
            }
            if peekShots > 0 {
                print(String(format: "（2匹とも縁で覗いていた %d tick：描いた両前足の先の真ん中と縁の線の高さのずれ 最大 %.2fpt・平均 %.2fpt）", peekShots, peekGap, peekSum / CGFloat(2 * peekShots)))
            }
            if pokes > 0 {
                print(String(format: "（しっぽを突いたコマ %d：描いた前足の先と、頭脳のしっぽの先のずれ 最大 %.2fpt・兄の描いたしっぽの先とのずれ 最大 %.2fpt・前足の伸び具合 最大 %.3f）",
                             pokes, pokeGap, tailGap, pokeRatio))
            }
            if beats.count > 2 {
                let n = CGFloat(beats.count)
                let mt = beats.map(\.tail).reduce(0, +) / n, me = beats.map(\.ears).reduce(0, +) / n
                let cov = beats.map { ($0.tail - mt) * ($0.ears - me) }.reduce(0, +)
                let vt = beats.map { pow($0.tail - mt, 2) }.reduce(0, +), ve = beats.map { pow($0.ears - me, 2) }.reduce(0, +)
                print(String(format: "（しっぽの上下を見ていた %d tick：兄のしっぽの先の上下 %.1fpt・弟の頭の上げ下げ %.2f rad・上下の相関 %.2f）",
                             beats.count, (beats.map(\.tail).max() ?? 0) - (beats.map(\.tail).min() ?? 0),
                             (beats.map(\.ears).max() ?? 0) - (beats.map(\.ears).min() ?? 0), vt > 0 && ve > 0 ? cov / sqrt(vt * ve) : 0))
            }
        }
        while t < end {
            t += 1.0 / rate
            pointer.step(now: t, dt: 1.0 / rate, cat: friends.cats[0].pose.position)
            let playing = music.flatMap { t >= $0.from && t < $0.until ? $0.edge : nil }
            let out = friends.step(now: t, pointer: pointer.point, screens: screens, windows: windows, music: playing)
            if pointer.started, let m = pointer.move {
                print(String(format: "%7.2f  （人がカーソルを動かす %.0f,%.0f → %.0f,%.0f・%.1f 秒）", t, m.from.x, m.from.y, m.to.x, m.to.y, m.length))
            }
            if let w = out.warp { pointer.warp(to: w) }
            for (i, c) in cats.enumerated() { c.update(out.cats[i].pose, now: t) }
            if let w = windows.first, out.cats.allSatisfy({ $0.pose.action == .crouch && abs($0.pose.heading + .pi / 2) < 0.01 }),
               out.cats.allSatisfy({ abs($0.pose.position.y + $0.pose.pawTip.dy - w.frame.maxY) < 1 }) {
                peekShots += 1
                for (i, c) in cats.enumerated() where c.drawnToes.count >= 2 {
                    // （両前足の指の付け根の真ん中＝tuned(for:) の peekTip と同じ所）
                    let dy = (c.drawnToes[0].dy + c.drawnToes[1].dy) / 2
                    peekGap = max(peekGap, abs(out.cats[i].pose.position.y + dy - w.frame.maxY))
                    peekSum += abs(out.cats[i].pose.position.y + dy - w.frame.maxY)
                }
            }
            for (i, c) in cats.enumerated() where out.cats[i].pose.pawHeight != nil && out.cats[i].pose.pawExtension >= 1 {
                let p = out.cats[i].pose
                pokes += 1
                pokeGap = max(pokeGap, hypot(c.drawnPawTip.dx - p.pawTip.dx, c.drawnPawTip.dy - p.pawTip.dy))
                pokeRatio = max(pokeRatio, c.lastReach.ratio)
                // （兄＝もう1匹が描いたしっぽの先・画面の上）
                let o = 1 - i, op = out.cats[o].pose.position, tt = cats[o].drawnTailTip
                let paw = CGPoint(x: p.position.x + c.drawnPawTip.dx, y: p.position.y + c.drawnPawTip.dy)
                tailGap = max(tailGap, hypot(op.x + tt.dx - paw.x, op.y + tt.dy - paw.y))
            }
            for (i, c) in cats.enumerated() where out.cats[i].pose.groove != nil {
                grooves[i].append((c.grooveNod, c.drawnHead.count == 3 ? (c.drawnHead[1].dy + c.drawnHead[2].dy) / 2 : 0))
            }
            if out.cats.allSatisfy({ $0.pose.groove != nil }), cats.count == 2 { groovePairs.append((cats[0].grooveNod, cats[1].grooveNod)) }
            if let y = out.cats.indices.first(where: { out.cats[$0].pose.watchLift != nil }), cats.count == 2 {
                beats.append((cats[1 - y].drawnTailTip.dy, CGFloat(-cats[y].nod)))
            }
            if fixedRate == nil {
                rate = brainRate ? out.frameRate : cats.indices.map { cats[$0].frameRate(brain: out.cats[$0].frameRate) }.max() ?? 30
            }
            if let e = out.event {
                let a = out.cats[0].pose.position, b = out.cats[1].pose.position
                print(String(format: "%7.2f  ★ %@  （2匹の間 %.0fpt・床の上 %.0fpt）", t, e, hypot(a.x - b.x, a.y - b.y), hypot(a.x - b.x, (a.y - b.y) / tilt)))
                lastEvent = (t, e)
            }
            for i in cats.indices where last[i].map({ $0 != (out.cats[i].mode, out.cats[i].pose.action) }) ?? true {
                let o = out.cats[i]
                print(String(format: "%7.2f  %@ %@ / %@  向き %.2f", t, names[i], o.mode.rawValue, o.pose.action.rawValue, o.pose.heading))
                last[i] = (o.mode, o.pose.action)
            }
            while shot < count, t >= from + step * Double(shot) {  // 回す回数が少ない時は、同じ絵を続けて撮る
                shot += 1
                let poses = out.cats.map(\.pose)
                let center = CGPoint(x: poses.map(\.position.x).reduce(0, +) / CGFloat(poses.count),
                                     y: poses.map(\.position.y).reduce(0, +) / CGFloat(poses.count))
                func rel(_ p: CGPoint) -> CGVector { CGVector(dx: p.x - center.x, dy: p.y - center.y) }
                // 奥（画面の上）の猫ほど後ろ＝先に描く（アプリの zPosition = -y と同じ）。
                let order = cats.indices.sorted { poses[$0].position.y > poses[$1].position.y }
                let layers = order.compactMap { i in cats[i].snapshot(scale: 2).map { ($0, rel(poses[i].position)) } }
                let d = CGVector(dx: poses[0].position.x - poses[1].position.x, dy: poses[0].position.y - poses[1].position.y)
                // 間＝画面の上（床の上＝奥行きを floorTilt で戻した距離・friendGap はこちら）
                var label = String(format: "%.2f 兄 %@・弟 %@ 間 %.0f（床 %.0f）", t, poses[0].action.rawValue, poses[1].action.rawValue,
                                   hypot(d.dx, d.dy), hypot(d.dx, d.dy / tilt))
                if let e = lastEvent, t - e.at < 2 { label += "\n★ " + e.text }
                let looks = cats.indices.compactMap { i in poses[i].lookAt.map { (rel($0), lookColors[i]) } }
                let window = (playing.map { [$0.window] } ?? windows).first.map { CGRect(origin: CGPoint(x: $0.frame.minX - center.x, y: $0.frame.minY - center.y), size: $0.frame.size) }
                cells.append(Cell(layers: layers, label: label, mark: rel(pointer.point), looks: looks, window: window))
            }
        }
        return cells
    }

    /// コマを並べて1枚の PNG にする（anchor＝コマの中で足元を置く所・左下から）。
    private static func write(_ cells: [Cell], size: CGSize, anchor: CGPoint, cols: Int, env: [String: String], to path: String) {
        guard !cells.isEmpty else { return }
        let rows = (cells.count + cols - 1) / cols
        let zoom = env["FILM_ZOOM"].flatMap(Double.init).map { CGFloat($0) } ?? 1
        let w = Int(size.width * zoom) * cols, h = Int(size.height * zoom) * rows
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: zoom, y: zoom)
        for (i, cell) in cells.enumerated() {
            let origin = CGPoint(x: CGFloat(i % cols) * size.width, y: CGFloat(rows - 1 - i / cols) * size.height)
            let rect = CGRect(origin: origin, size: size)
            let base = CGPoint(x: origin.x + anchor.x, y: origin.y + anchor.y)
            ctx.saveGState()
            ctx.clip(to: rect)
            ctx.setFillColor(CGColor(gray: (i % cols + i / cols) % 2 == 0 ? 0.86 : 0.78, alpha: 1))
            ctx.fill(rect)
            if let s = cell.screen {
                ctx.setStrokeColor(CGColor(gray: 0.45, alpha: 1))
                ctx.setLineWidth(3)
                ctx.stroke(CGRect(x: base.x + s.minX, y: base.y + s.minY, width: s.width, height: s.height))
            }
            for w in (cell.window.map { [$0] } ?? []) + cell.frames.reversed() {  // 前のウィンドウほど後に描く
                let r = CGRect(x: base.x + w.minX, y: base.y + w.minY, width: w.width, height: w.height)
                ctx.setFillColor(CGColor(gray: 0.97, alpha: 1))
                ctx.fill(r)
                ctx.setFillColor(CGColor(gray: 0.7, alpha: 1))
                ctx.fill(CGRect(x: r.minX, y: r.maxY - 22, width: r.width, height: 22))
                ctx.setStrokeColor(CGColor(gray: 0.35, alpha: 1))
                ctx.setLineWidth(1)
                ctx.stroke(r)
            }
            for layer in cell.layers {
                // 絵は2倍で撮ってある・大きい猫は枠が大きい（CatRenderer.frameSize・足元の割合は同じ）
                let w = CGFloat(layer.image.width) / 2, h = CGFloat(layer.image.height) / 2
                let fx = w * CatRenderer.feet.x / CatRenderer.viewSize.width, fy = h * CatRenderer.feet.y / CatRenderer.viewSize.height
                ctx.draw(layer.image, in: CGRect(x: base.x + layer.at.dx - fx, y: base.y + layer.at.dy - fy, width: w, height: h))
            }
            for look in cell.looks {
                ctx.setStrokeColor(look.color)
                ctx.setLineWidth(1.5)
                ctx.strokeEllipse(in: CGRect(x: base.x + look.at.dx - 4, y: base.y + look.at.dy - 4, width: 8, height: 8))
            }
            if let m = cell.mark {
                ctx.setFillColor(CGColor(red: 1, green: 0.1, blue: 0.1, alpha: 0.9))
                ctx.fillEllipse(in: CGRect(x: base.x + m.dx - 2.5, y: base.y + m.dy - 2.5, width: 5, height: 5))
            }
            let font = 1 / min(zoom, 1)  // 縮めて描く時も字は読める大きさに
            for (k, line) in cell.label.split(separator: "\n").enumerated() {
                let text = NSAttributedString(string: String(line), attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11 * font, weight: .regular),
                    .foregroundColor: NSColor(red: 0.75, green: 0.2, blue: 0.05, alpha: 1),
                ])
                ctx.textPosition = CGPoint(x: origin.x + 5 * font, y: origin.y + size.height - 14 * font - CGFloat(k) * 13 * font)
                CTLineDraw(CTLineCreateWithAttributedString(text), ctx)
            }
            ctx.restoreGState()
        }
        guard let image = ctx.makeImage() else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: path))
    }

    /// FILM_WALK=秒：くわえて歩く（FILM_CLIP の足の運び・既定 carry）を、向きごとにまっすぐ一定の速さで、アプリと同じ回数で回して、
    /// 頭（Head_0・両耳の付け根）の体に対する1コマの動き（最大）と、その変わり方（前のコマの動きとの差＝カクッ）・口先とカーソルのずれ・
    /// 首を回した角度を出す。
    /// `FILM_HEADINGS` で向きを選ぶ（既定＝16の向き）・`FILM_TICKS=1` で1コマずつ。
    private static func walk(_ cat: CatRenderer, seconds: Double, env: [String: String]) {
        let t = tuned(for: cat)
        let action = env["FILM_CLIP"].flatMap(CatAction.init(rawValue:)) ?? .carry
        let speed = action == .carry ? t.carrySpeed : (action == .carryTrot ? t.carryTrotSpeed : t.walkSpeed)
        let stride = action == .carry ? t.carryStride : (action == .carryTrot ? t.carryTrotStride : t.walkStride)
        let sixteen: [CGFloat] = (0..<16).map { (k: Int) -> CGFloat in CGFloat(k) * CGFloat.pi / 8 - CGFloat.pi }
        let chosen: [CGFloat]? = env["FILM_HEADINGS"].map { $0.split(separator: ",").compactMap { Double($0) }.map { CGFloat($0) } }
        let headings = chosen ?? sixteen
        let ticks = env["FILM_TICKS"] != nil
        print("  向き     回数/秒  頭の動き 最大  カクッ 最大（平均）  口先のずれ 最大  首の角度 最大・1コマの変化 最大")
        for h in headings {
            var pose = CatPose(position: .zero)
            pose.action = action
            pose.heading = h
            cat.reset()
            var now = 0.0, drawn = 0
            var last: [CGVector]?, lastStep: [CGVector]?, lastAngle: Float?
            var maxStep: CGFloat = 0, maxKick: CGFloat = 0, sumKick: CGFloat = 0, kicks = 0, gap: CGFloat = 0
            var maxAngle: Float = 0, maxTurn: Float = 0
            let dir = CGVector(dx: cos(h), dy: sin(h))
            let floorPerScreen: CGFloat = hypot(cos(h), sin(h) / t.floorTilt)
            var picture = cat.picture
            while now < 1 + seconds {
                let rate = cat.frameRate(brain: 60)
                let dt = 1 / rate
                now += dt
                let screenStep: CGFloat = speed * CGFloat(dt)
                pose.position.x += dir.dx * screenStep
                pose.position.y += dir.dy * screenStep
                let floorStep: CGFloat = speed * CGFloat(dt) * floorPerScreen
                pose.gaitPhase += Double(floorStep / stride) * 2 * .pi
                pose.actionTime += dt
                if action.isCarry { pose.pawTip = t.carryMouth(h) }
                cat.update(pose, now: now)
                guard now >= 1 else { continue }
                // （描かなかったコマは前の絵のまま＝画面では動かない）
                guard cat.picture != picture else { continue }
                picture = cat.picture
                drawn += 1
                let head = cat.drawnHead
                if action.isCarry { gap = max(gap, hypot(cat.drawnPawTip.dx - pose.pawTip.dx, cat.drawnPawTip.dy - pose.pawTip.dy)) }
                maxAngle = max(maxAngle, cat.mouthAimAngle)
                if let a = lastAngle { maxTurn = max(maxTurn, abs(cat.mouthAimAngle - a)) }
                lastAngle = cat.mouthAimAngle
                if let l = last {
                    let step = zip(head, l).map { CGVector(dx: $0.dx - $1.dx, dy: $0.dy - $1.dy) }
                    let move = step.map { hypot($0.dx, $0.dy) }.max() ?? 0
                    maxStep = max(maxStep, move)
                    var kick: CGFloat = 0
                    if let ls = lastStep {
                        kick = zip(step, ls).map { hypot($0.dx - $1.dx, $0.dy - $1.dy) }.max() ?? 0
                        maxKick = max(maxKick, kick)
                        sumKick += kick
                        kicks += 1
                    }
                    if ticks {
                        let off = CGVector(dx: cat.mouthBefore.dx - pose.pawTip.dx, dy: cat.mouthBefore.dy - pose.pawTip.dy)
                        print(String(format: "    %.3f 位相 %.2f 頭の動き %.2fpt カクッ %.2fpt 首 %.3f rad 合わせる前の口先 %+.2f %+.2fpt", now,
                                     (pose.gaitPhase / (2 * .pi)).truncatingRemainder(dividingBy: 1), move, kick, cat.mouthAimAngle, off.dx, off.dy))
                    }
                    lastStep = step
                }
                last = head
            }
            print(String(format: "  %6.2f   %5.1f    %5.2fpt      %5.2fpt（%4.2f）      %5.2fpt        %5.3f rad・%5.3f rad", h,
                         Double(drawn) / seconds, maxStep, maxKick, sumKick / CGFloat(max(1, kicks)), gap, maxAngle, maxTurn))
        }
    }

}
