import CatCore
import CoreGraphics
import Foundation

// 画面なしで頭脳を走らせ、受け入れ基準のうち頭脳で決まるものを検算する。
// カーソルは仮想。頭脳が warp を返したら、次の tick でその位置にいることにする。
// 実機と同じく、カーソル位置は整数に切り捨てる（Core Graphics 座標で＝AppKit の y は切り上げ）。

var screens = [CGRect(x: 0, y: 0, width: 1440, height: 900),
               CGRect(x: 1440, y: -100, width: 1920, height: 1080)]
let fps = 60.0
var failures = 0
/// 足を動かさずに向きが変わった量（mode/前の動き→動き ごと・CATSIM_TURN=1 で最後に出す）
var turnLog: [String: (rad: CGFloat, ticks: Int)] = [:]
/// 気づいた（notice）間に、足を動かさずに 1 tick で 0.04 rad より大きく体が回った量（足踏みの最後の合わせ 0.03 rad は除く）
var noticeSlideTurn: CGFloat = 0

@MainActor func check(_ ok: Bool, _ message: String) {
    print(ok ? "  ok   \(message)" : "  FAIL \(message)")
    if !ok { failures += 1 }
}

@MainActor func atEdge(_ p: CGPoint, slack: CGFloat = 3) -> Bool {
    guard let s = screens.first(where: { $0.insetBy(dx: -1, dy: -1).contains(p) }) else { return false }
    return p.x - s.minX <= slack || s.maxX - p.x <= slack || p.y - s.minY <= slack || s.maxY - p.y <= slack
}

@MainActor struct Run {
    var brain: CatBrain
    var cursor: CGPoint
    var t = 0.0
    var modes: [CatMode] = []
    var warps = 0
    var maxWarpStep: CGFloat = 0
    var warpWhileUserMoved = 0
    /// アプリが「warp が効いていない」と数えてしまう回数（3回続くとカーソルに触るのをやめる）。
    var falseMisses = 0
    var falseMissStreak = 0
    var maxFalseMissStreak = 0
    var offScreen = 0
    /// dash 中の猫の速さの最大（pt/秒）。
    var maxDashSpeed: CGFloat = 0
    /// カーソルを動かした tick の、前足の先（足元 + pawTip）とカーソルの移動先のずれの最大（3D 側はここに前足を合わせる）。
    var maxPawGap: CGFloat = 0
    var maxPawGapAt = ""
    /// チョンでカーソルを動かす瞬間の前足の先が、前足で追える前の端（手前を向いた分だけ縮めた所）を越えた量の最大（床の上・pt）。
    var maxFrontOver: CGFloat = -.infinity
    /// その瞬間に、猫が手前（画面の下）を向いていた回数。
    var downTaps = 0
    /// チョン1回ごとの前足（右＝paw・左＝pawLeft）と、その時の猫の向き・カーソル。
    var strokes: [(paw: CatAction, heading: CGFloat, cursor: CGPoint)] = []
    private var lastPushWarp = -10.0
    /// チョンの出だし（前足がカーソルに触れた瞬間）なのに、前足がカーソルの上に無かった回。
    var strokeStartsAway = 0
    /// 歩く・走る動きをしていないのに、体が動いた距離（pt）＝足を動かさずに床を滑った分（追いかけ・チョンの間）。
    var slid: CGFloat = 0
    /// ドリブルで叩いた（前足がカーソルの上にある）回数。
    var dribbleTaps = 0
    /// 体の動き（床の上・pt）を、猫の向きに対して前・横・後ろに分けて足したもの（状態ごと）。
    /// 足の動きは前へ歩く形しか無い＝横や後ろへの動きは「滑って・浮いて」見える。
    var glide: [CatMode: (forward: CGFloat, side: CGFloat, back: CGFloat)] = [:]
    /// ユーザーが動かした先が、直前に猫が動かした先と同じ整数の位置だった回（OS からは見分けようがない＝違反に数えない）。
    var lookAlike = 0
    private var lastWarp: CGPoint?
    /// 動きごとに、それが始まった tick の状態（ふみふみ・棒寝が自由行動の時だけに出るかを見る）。
    /// 状態が変わった tick は、動きは次の tick に替わる（前の動きが1 tick 残る）＝始まった所で数える。
    var actionModes: [CatAction: Set<CatMode>] = [:]
    /// ぴょんこ（子猫）の間の体の動き（前・横・後ろ）と tick 数。跳び始め・跳び終わりの区間の中の位置（0＝区間の頭）と、跳び終えて移った動き。
    var hopGlide: (forward: CGFloat, side: CGFloat, back: CGFloat) = (0, 0, 0)
    var hopTicks = 0
    var hopStarts: [Double] = []
    var hopEnds: [(at: Double, to: CatAction)] = []
    /// 飽きた（bored）間に、1 tick で向きが変わった最大（床の上の角度）＝振り向かないか。
    var maxBoredTurn: CGFloat = 0
    /// 向きの変わり方（床の上の角度・rad）を「mode/動き」ごとに：足を動かさずに回った量（still）・足の踏み替えより速く回った分（fast＝1 tick に turnRate×dt を超えた分）。
    var turnStill: [String: CGFloat] = [:]
    var turnFast: [String: CGFloat] = [:]
    /// 動きごとの時間（秒）＝回す場面でどの動きをしていたか。
    var actionTime: [String: Double] = [:]
    /// 威嚇（子猫）に入った回数・威嚇の間に 1 tick で向きが変わった最大（床の上の角度）・威嚇でない時の耳の倒し方の最大。
    var hissCount = 0
    var maxHissTurn: CGFloat = 0
    var maxEarsCalm: CGFloat = 0
    /// くわえて運ぶ（子猫）：運んだ回の、くわえた所から置いた所までのカーソルの距離（pt）と道のり・運んでいる間の口先とカーソルのずれの最大・
    /// くわえる／置く間（頭を下ろして上げる間）に体が動いた距離・運ぶ間に向きが変わった大きさ（床の上の角度）。
    var carried: [CGFloat] = []
    var carryPaths: [CGFloat] = []
    var carryTurns: [CGFloat] = []
    private var carryFrom: CGPoint?
    private var carryTo: CGPoint?
    private var carryPath: CGFloat = 0
    private var carryYaw: (start: CGFloat, last: CGFloat, turned: CGFloat)?
    var maxMouthGap: CGFloat = 0
    /// くわえて運んだ回ごとに、速足（小走り）で運んだか・速足の間の口先とカーソルのずれ（最大）。
    var carryTrotted: [Bool] = []
    var trotMouthGap: CGFloat = 0
    private var carryTrotSeen = false
    var carrySlid: CGFloat = 0
    /// 落とす（歩きながら口から落ちる）：落ちている間の頭の下ろし具合の最大（0＝頭を下げない）・
    /// 落ちた所と「放した所の口先の下の床」のずれ（回ごと・勢いで流れる分を含む）・放した所と落ちた所（回ごと）・
    /// 落ちている間に体が進んだ距離（回ごと＝歩きながら落とすか）。
    var dropExt: CGFloat = 0
    var dropGaps: [CGFloat] = []
    var carryDrops: [(release: CGPoint, landing: CGPoint)] = []
    var dropWalked: [CGFloat] = []
    /// 運んで歩き出してから（30pt 以上進んだ後）、その場で足踏みしていた時間（秒）。
    var carryStamp: Double = 0
    private var fallLast: (at: CGPoint, floor: CGPoint)?
    /// くわえて歩く間の向きの揺れ（1 tick ごとの向きの変わり方が逆になった回数・その時の変わり方の大きさの合計）。
    var carryWiggles = 0
    var carryWiggle: CGFloat = 0
    private var carryLastTurn: CGFloat = 0
    private var released: CGPoint?
    private var fallWalked: CGFloat = 0
    private var carryWalked: CGFloat = 0

    init(seed: UInt64, cursor: CGPoint, cat: CGPoint = CGPoint(x: 200, y: 200), tuning: CatTuning = CatTuning()) {
        brain = CatBrain(start: cat, now: 0, seed: seed, tuning: tuning)
        self.cursor = cursor
    }

    /// 1 tick 進める。user に位置を渡すと、その tick はユーザーがそこへ動かしたことにする。
    mutating func tick(user: CGPoint? = nil) {
        t += 1 / fps
        var userMoved = user.map { $0.distance(to: cursor) > CatTuning().warpTolerance } ?? false
        if userMoved, let w = lastWarp, let u = user.map(Run.quantize),
           (w.x.rounded(.down)...w.x.rounded(.up)).contains(u.x), (w.y.rounded(.down)...w.y.rounded(.up)).contains(u.y) {
            lookAlike += 1
            userMoved = false
        }
        lastWarp = nil
        let before0 = cursor
        if let user { cursor = Run.quantize(user) }
        let before = brain.pose.position
        let phaseBefore = brain.pose.gaitPhase
        let actionBefore = brain.pose.action
        let headingBefore = brain.pose.heading
        let out = brain.step(now: t, pointer: cursor, screens: screens)
        do {
            // 足を動かさずに向きが変わった（描く側は体を台の上で回すだけ＝滑ってターンに見える）
            let tilt = CatTuning().floorTilt
            let d = floorYaw(screenHeading: out.pose.heading, tilt: tilt) - floorYaw(screenHeading: headingBefore, tilt: tilt)
            let turn = abs(atan2(sin(d), cos(d)))
            if turn > 0.002, out.pose.gaitPhase == phaseBefore {
                let key = "\(out.mode.rawValue)/\(actionBefore.rawValue)→\(out.pose.action.rawValue)"
                turnLog[key, default: (0, 0)].rad += turn
                turnLog[key, default: (0, 0)].ticks += 1
                // （キョロキョロの間の分は除く＝前は体を 180 度裏返していた・今は裏返さない）
                if out.mode == .notice, turn > 0.04, actionBefore != .lookAround { noticeSlideTurn += turn }
                if ProcessInfo.processInfo.environment["CATSIM_TURN"] == "2", turn > 0.05 {
                    print(String(format: "    回った %.2f rad t=%.2f %@ 距離 %.0f", turn, t, key, out.pose.position.distance(to: cursor)))
                }
            }
        }
        do {
            let tilt = CatTuning().floorTilt
            let d = floorYaw(screenHeading: out.pose.heading, tilt: tilt) - floorYaw(screenHeading: headingBefore, tilt: tilt)
            let turn = abs(atan2(sin(d), cos(d)))
            let key = "\(out.mode.rawValue)/\(out.pose.action.rawValue)"
            actionTime[key, default: 0] += 1 / fps
            if turn > 0.002, out.pose.gaitPhase == phaseBefore { turnStill[key, default: 0] += turn }
            let over = turn - brain.tuning.turnRate / CGFloat(fps) - 0.002
            if over > 0, out.pose.gaitPhase != phaseBefore, out.pose.action == actionBefore { turnFast[key, default: 0] += over }
        }
        if out.mode == .bored {
            let tilt = CatTuning().floorTilt
            let d = floorYaw(screenHeading: out.pose.heading, tilt: tilt) - floorYaw(screenHeading: headingBefore, tilt: tilt)
            let turn = abs(atan2(sin(d), cos(d)))
            maxBoredTurn = max(maxBoredTurn, turn)
        }
        if out.pose.action != actionBefore { actionModes[out.pose.action, default: []].insert(out.mode) }
        if out.mode == .hiss {
            if modes.last != .hiss { hissCount += 1 }
            let tilt = CatTuning().floorTilt
            let d = floorYaw(screenHeading: out.pose.heading, tilt: tilt) - floorYaw(screenHeading: headingBefore, tilt: tilt)
            maxHissTurn = max(maxHissTurn, abs(atan2(sin(d), cos(d))))
        } else {
            maxEarsCalm = max(maxEarsCalm, out.pose.earsBack)
        }
        do {
            let at = out.pose.gaitPhase / (2 * .pi) - (out.pose.gaitPhase / (2 * .pi)).rounded(.down)
            if out.pose.action == .hop { hopTicks += 1 }
            if out.pose.action == .hop, actionBefore != .hop { hopStarts.append(at) }
            if actionBefore == .hop, out.pose.action != .hop { hopEnds.append((at, out.pose.action)) }
        }
        do {
            let tilt = CatTuning().floorTilt
            let dx = out.pose.position.x - before.x, dy = (out.pose.position.y - before.y) / tilt
            if hypot(dx, dy) > 1e-6 {
                let yaw = floorYaw(screenHeading: out.pose.heading, tilt: tilt)
                var f = dx * cos(yaw) + dy * sin(yaw)
                let side = -dx * sin(yaw) + dy * cos(yaw)
                // 後ずさり（足を逆に回して下がる）は滑りではない＝足の回る向きと体の進む向きが合っていれば「前」に数える。
                if out.pose.action == .walk || out.pose.action == .stalk, out.pose.gaitPhase < phaseBefore { f = -f }
                var g = glide[out.mode] ?? (0, 0, 0)
                g.forward += max(0, f)
                g.back += max(0, -f)
                g.side += abs(side)
                glide[out.mode] = g
                if out.pose.action == .hop {
                    hopGlide.forward += max(0, f)
                    hopGlide.back += max(0, -f)
                    hopGlide.side += abs(side)
                }
            }
        }
        // （切り替わった tick は、描く側が前の動きから混ぜている＝前の動きが歩きなら、歩いて着いた所）
        let moving: Set<CatAction> = [.walk, .stalk, .trot, .run, .hop, .dribble, .jump, .cling, .pounce]
        if [CatMode.chase, .pushAway, .wander].contains(out.mode), !moving.contains(out.pose.action), !moving.contains(actionBefore) {
            let d = before.distance(to: out.pose.position)
            slid += d
            if ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil, d > 0.3 {
                print(String(format: "    滑り %.1fpt mode=%@ action=%@←%@", d, out.mode.rawValue, out.pose.action.rawValue, actionBefore.rawValue))
            }
        }
        if out.mode == .carry {
            let moved = before.distance(to: out.pose.position)
            if released != nil { fallWalked += moved }
            if out.pose.action.isCarry, actionBefore.isCarry {
                let tilt = CatTuning().floorTilt
                let d = floorYaw(screenHeading: out.pose.heading, tilt: tilt) - floorYaw(screenHeading: headingBefore, tilt: tilt)
                let turn = atan2(sin(d), cos(d))
                if abs(turn) > 0.002, abs(carryLastTurn) > 0.002, turn * carryLastTurn < 0 {
                    carryWiggles += 1
                    carryWiggle += abs(turn - carryLastTurn)
                }
                if abs(turn) > 0.002 { carryLastTurn = turn }
            } else { carryLastTurn = 0 }
            if carryFrom != nil, CatAction.gaits.contains(out.pose.action) {
                if moved < 0.01, out.pose.gaitPhase != phaseBefore, carryWalked >= 30 { carryStamp += 1 / fps }
                carryWalked += moved
            }
            // （くわえる所へ寄り終えた tick＝忍び足から切り替わった tick は数えない＝描く側は前の動きから混ぜる）
            if out.pose.action == .carryPick, actionBefore == .carryPick {
                carrySlid += before.distance(to: out.pose.position)
            }
            if let w = out.warp {
                if carryFrom == nil { carryFrom = cursor }
                let held = carryTo ?? cursor
                carryPath += (carryTo ?? cursor).distance(to: w)
                carryTo = w
                let yaw = floorYaw(screenHeading: out.pose.heading, tilt: CatTuning().floorTilt)
                if let y = carryYaw {
                    carryYaw = (y.start, yaw, max(y.turned, abs(atan2(sin(yaw - y.start), cos(yaw - y.start)))))
                } else {
                    carryYaw = (yaw, yaw, 0)
                }
                let mouth = CGPoint(x: out.pose.position.x + out.pose.pawTip.dx, y: out.pose.position.y + out.pose.pawTip.dy)
                if out.rolling {
                    // 口を放して落ちている（放した所の口先の下の床へ）
                    dropExt = max(dropExt, out.pose.pawExtension)
                    if released == nil { released = held }
                    let r = released ?? w
                    fallLast = (w, CGPoint(x: r.x, y: r.y - brain.tuning.carryTip.up))
                } else {
                    maxMouthGap = max(maxMouthGap, mouth.distance(to: w))
                    if out.pose.action == .carryTrot {
                        carryTrotSeen = true
                        trotMouthGap = max(trotMouthGap, mouth.distance(to: w))
                    }
                }
            }
        } else if let a = carryFrom, let b = carryTo {
            carryDrops.append((released ?? b, b))
            dropWalked.append(fallWalked)
            released = nil
            fallWalked = 0
            carryWalked = 0
            carried.append(a.distance(to: b))
            carryTrotted.append(carryTrotSeen)
            carryTrotSeen = false
            carryPaths.append(carryPath)
            carryTurns.append(carryYaw?.turned ?? 0)
            if let f = fallLast { dropGaps.append(f.at.distance(to: f.floor)) }
            fallLast = nil
            carryFrom = nil
            carryTo = nil
            carryPath = 0
            carryYaw = nil
        }
        if out.mode == .dash { maxDashSpeed = max(maxDashSpeed, before.distance(to: out.pose.position) * CGFloat(fps)) }
        if modes.last != out.mode { modes.append(out.mode) }
        if let w = out.warp {
            if w != cursor { warps += 1 }
            // ドリブルで叩いた後に転がっている間は、前足から離れている（叩いた瞬間だけ前足の上）。
            if !out.rolling {
                let tip = CGPoint(x: out.pose.position.x + out.pose.pawTip.dx, y: out.pose.position.y + out.pose.pawTip.dy)
                if tip.distance(to: w) > maxPawGap { maxPawGapAt = "\(out.mode.rawValue)/\(out.pose.action.rawValue)" }
                if ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil, tip.distance(to: w) > 3 {
                    print("    ずれ \(tip.distance(to: w)) mode=\(out.mode) tip=\(tip) warp=\(w)")
                }
                maxPawGap = max(maxPawGap, tip.distance(to: w))
                if out.mode == .dribble { dribbleTaps += 1 }
                if out.mode == .pushAway, out.pose.action.isPaw {
                    let tilt = brain.tuning.floorTilt
                    let yaw = floorYaw(screenHeading: out.pose.heading, tilt: tilt)
                    let fx = out.pose.pawTip.dx, fy = out.pose.pawTip.dy / tilt
                    let loss = brain.tuning.pawFollowDown * max(0, -sin(yaw))
                    maxFrontOver = max(maxFrontOver, fx * cos(yaw) + fy * sin(yaw) + loss - brain.tuning.pawFollow)
                    if sin(yaw) < -0.5 { downTaps += 1 }
                }
            }
            if out.mode == .pushAway {
                // 続けて「ちょちょん」とつつくのは、まとめて1回に数える。
                if t - lastPushWarp > 0.3 {
                    strokes.append((out.pose.action, out.pose.heading, cursor))
                    if out.rolling { strokeStartsAway += 1 }
                }
                lastPushWarp = t
            }
            if ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil, w.distance(to: cursor) > 7.5 {
                print("    1 tick \(w.distance(to: cursor)) mode=\(out.mode) rolling=\(out.rolling)")
            }
            maxWarpStep = max(maxWarpStep, w.distance(to: cursor))
            if ProcessInfo.processInfo.environment["CATSIM_STEP"] != nil, w.distance(to: cursor) > CatTuning().warpStep + 0.01 {
                print(String(format: "    動かしすぎ %.2fpt t=%.2f %@/%@ rolling=%d", w.distance(to: cursor), t, out.mode.rawValue, out.pose.action.rawValue, out.rolling ? 1 : 0))
            }
            if userMoved {
                warpWhileUserMoved += 1
                if ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil, let user {
                    print("    違反 t=\(t) mode=\(out.mode) user=\(user) cursor(前)=\(before0) warp=\(w)")
                }
            }
            lastWarp = w
            let landed = Run.quantize(w)
            if warpMustMove(from: cursor, to: w) && landed == cursor {
                falseMisses += 1
                falseMissStreak += 1
                maxFalseMissStreak = max(maxFalseMissStreak, falseMissStreak)
            } else if landed != cursor {
                falseMissStreak = 0
            }
            cursor = landed
        }
        let p = out.pose.position
        if !p.x.isFinite || !p.y.isFinite || !screens.contains(where: { $0.insetBy(dx: -12, dy: -12).contains(p) }) {
            offScreen += 1
        }
    }

    static func quantize(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x.rounded(.down), y: p.y.rounded(.up)) }

    mutating func run(seconds: Double, until: ((Run) -> Bool)? = nil) {
        let end = t + seconds
        while t < end {
            tick()
            if let until, until(self) { return }
        }
    }

    /// a から b へ duration 秒かけて動かす。
    mutating func drag(from a: CGPoint, to b: CGPoint, duration: Double) {
        let n = Int(duration * fps)
        for i in 1...n { tick(user: a.lerp(b, CGFloat(i) / CGFloat(n))) }
    }
}

extension CGPoint {
    func lerp(_ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: x + (b.x - x) * t, y: y + (b.y - y) * t) }
    func distance(to o: CGPoint) -> CGFloat { hypot(o.x - x, o.y - y) }
}

// MARK: - A. 動かして止める → 追いかけてチョンチョン → 端まで押して飽きる

print("A. 動かして止めると、チョンチョンして端まで押しやる")
var edgeTimes: [Double] = []
var firstTapDelays: [Double] = []
var overshoots = 0
for seed in UInt64(1)...20 {
    var r = Run(seed: seed, cursor: CGPoint(x: 400, y: 300))
    r.run(seconds: 1)
    r.drag(from: CGPoint(x: 400, y: 300), to: CGPoint(x: 700, y: 450), duration: 1.5)
    let stoppedAt = r.t
    // 勢い余って追い越したか＝猫が、走ってきた向きでカーソルの先まで出たか。
    let from = r.brain.pose.position
    let len = from.distance(to: r.cursor)
    let dir = CGPoint(x: (r.cursor.x - from.x) / len, y: (r.cursor.y - from.y) / len)
    var past: CGFloat = -.infinity
    r.run(seconds: 30) { r in
        let p = r.brain.pose.position
        if r.brain.mode == .chase { past = max(past, (p.x - r.cursor.x) * dir.x + (p.y - r.cursor.y) * dir.y) }
        return r.warps > 0
    }
    if past > 40 { overshoots += 1 }
    if ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil { print("    A seed \(seed): 最初のチョンまで \(r.t - stoppedAt) 追い越し \(past > 40) 流れ=\(r.modes.map(\.rawValue))") }
    firstTapDelays.append(r.t - stoppedAt)
    r.run(seconds: 600) { $0.brain.mode == .bored }
    edgeTimes.append(r.t - stoppedAt)
    if seed == 1 { print("  seed1 の流れ: \(r.modes.map(\.rawValue).joined(separator: " → "))") }
    let ok = r.brain.mode == .bored && atEdge(r.cursor)
    if !ok { check(false, "seed \(seed): 端まで行かなかった mode=\(r.brain.mode) cursor=\(r.cursor) cat=\(r.brain.pose.position) act=\(r.brain.pose.action) 流れ=\(r.modes.suffix(8).map(\.rawValue))") }
    if r.maxWarpStep > CatTuning().warpStep + 0.01 { check(false, "seed \(seed): 1 tick で \(r.maxWarpStep)pt 動かした") }
    if r.offScreen > 0 { check(false, "seed \(seed): 猫が画面外 \(r.offScreen) tick") }
    for m in [CatMode.notice, .chase, .pushAway, .bored] where !r.modes.contains(m) {
        check(false, "seed \(seed): \(m) を通らなかった")
    }
}
print(String(format: "  止めてから最初のチョンチョン: 平均 %.2fs 最大 %.2fs", firstTapDelays.reduce(0, +) / 20, firstTapDelays.max()!))
print(String(format: "  止めてから端に着くまで: 平均 %.0fs 最大 %.0fs", edgeTimes.reduce(0, +) / 20, edgeTimes.max()!))
check(firstTapDelays.max()! < 3, "遠くで止めても3秒以内にチョンチョンが始まる")
check(overshoots > 0 && overshoots < 12, "ときどき勢い余ってカーソルを追い越す（20回中 \(overshoots) 回）")
do {
    var left = 0, right = 0, switches = 0, repeats = 0
    var forward: CGFloat = 0, slid: CGFloat = 0
    var boredTurn: CGFloat = 0
    for seed in UInt64(1)...20 {
        var r = Run(seed: seed, cursor: CGPoint(x: 400, y: 300))
        r.run(seconds: 1)
        r.drag(from: CGPoint(x: 400, y: 300), to: CGPoint(x: 700, y: 450), duration: 1.5)
        r.run(seconds: 600) { $0.brain.mode == .bored }
        let paws = r.strokes.map(\.paw)
        left += paws.filter(\.isLeftPaw).count
        right += paws.filter { $0.isPaw && !$0.isLeftPaw }.count
        if paws.contains(where: { $0 == .swipe || $0 == .swipeLeft }) { check(false, "seed \(seed): フラグの無い猫が横払いした") }
        if r.modes.contains(.carry) { check(false, "seed \(seed): フラグの無い猫がくわえた") }
        for (a, b) in zip(paws, paws.dropFirst()) { if a == b { repeats += 1 } else { switches += 1 } }
        if paws.contains(where: { !$0.isPaw }) { check(false, "seed \(seed): 前足でないのにカーソルを動かした \(paws)") }
        let g = r.glide[.pushAway] ?? (0, 0, 0)
        forward += g.forward
        slid += g.side + g.back
        r.run(seconds: 2)  // 飽きた所
        boredTurn = max(boredTurn, r.maxBoredTurn)
    }
    check(boredTurn < 1e-6, String(format: "端まで押して飽きても、振り向かない（向きの変わり 最大 %.3f rad）", boredTurn))
    print("  チョンの前足: 右 \(right)・左 \(left) 回／次で前足が替わった \(switches)・同じ前足が続いた \(repeats)")
    print(String(format: "  押している間の体の動き: 前へ %.0fpt・横や後ろへ %.1fpt", forward, slid))
    check(forward > 0 && slid <= forward * 0.05, "押している間、横や後ろへ滑らない（向き直ってから歩く）")
    check(left > 0 && right > 0 && Double(min(left, right)) > Double(max(left, right)) * 0.6, "チョンは左右の前足を両方使う")
    check(switches > repeats * 2 && repeats > 0, "ふだんは左右交互、ときどき同じ前足が続く")
}

// 猫がついて来ている所で止めた時は「すぐ」。
var nearDelays: [Double] = []
for seed in UInt64(1)...20 {
    var r = Run(seed: seed, cursor: CGPoint(x: 320, y: 240))
    r.run(seconds: 0.5)
    r.drag(from: CGPoint(x: 320, y: 240), to: CGPoint(x: 360, y: 250), duration: 0.5)
    r.run(seconds: 1.5)
    r.drag(from: CGPoint(x: 360, y: 250), to: CGPoint(x: 620, y: 320), duration: 4)
    let stoppedAt = r.t
    var lastKey = ""
    r.run(seconds: 30) { r in
        if ProcessInfo.processInfo.environment["CATSIM_NEAR"] != nil {
            let key = "\(r.brain.mode.rawValue)/\(r.brain.pose.action.rawValue)"
            if key != lastKey {
                let p = r.brain.pose.position
                print(String(format: "    near seed %llu +%.2fs %@ 距離 %.0f", seed, r.t - stoppedAt, key, hypot(r.cursor.x - p.x, (r.cursor.y - p.y) / CatTuning().floorTilt)))
                lastKey = key
            }
        }
        return r.warps > 0
    }
    nearDelays.append(r.t - stoppedAt)
    if ProcessInfo.processInfo.environment["CATSIM_NEAR"] != nil { print(String(format: "    near seed %llu 最初のチョン +%.2fs", seed, r.t - stoppedAt)) }
}
print(String(format: "  近くで止めてから最初のチョンチョン: 平均 %.2fs 最大 %.2fs", nearDelays.reduce(0, +) / 20, nearDelays.max()!))
// （いちばん遅い回＝しがみついていた所から止めた回。気づいた間に体を滑らせて向かず、足を踏み替えて向き直る分だけ遅い）
check(nearDelays.max()! < 1.3, "ついて来ている所で止めたら1.3秒以内にチョンチョン")

// MARK: - B. 押している最中にユーザーが動かしたら、即やめる

print("B. 押している最中に動かすと、即中断して追跡へ")
for seed in UInt64(1)...20 {
    var r = Run(seed: seed, cursor: CGPoint(x: 400, y: 300))
    r.run(seconds: 1)
    r.drag(from: CGPoint(x: 400, y: 300), to: CGPoint(x: 700, y: 450), duration: 1.5)
    r.run(seconds: 30) { $0.warps >= 3 }
    let before = r.cursor
    r.tick(user: CGPoint(x: before.x + 30, y: before.y + 10))
    if ![CatMode.chase, .startle].contains(r.brain.mode) { check(false, "seed \(seed): 動かした直後の mode=\(r.brain.mode)") }
    let warpsBefore = r.warps
    r.drag(from: r.cursor, to: CGPoint(x: 300, y: 600), duration: 1)
    if r.warps != warpsBefore { check(false, "seed \(seed): ユーザーが動かしている間にカーソルを動かした") }
    if r.warpWhileUserMoved > 0 { check(false, "seed \(seed): ユーザーが動かした tick に warp した") }
}
check(true, "20通りで検査済み（FAIL 行が無ければ合格）")

// MARK: - C. 放っておくと寝る（隅に決めない・背中を向けない）、動かすと起きる

print("C. 長く放っておくと寝て、動かすと起きる（寝る所は隅に決めない・寝姿の背中をこちらへ向けない）")
do {
    var bottom = 0, slept = 0
    for seed in UInt64(7)..<13 {
        var r = Run(seed: seed, cursor: CGPoint(x: 700, y: 500))
        r.run(seconds: 240)
        check(r.brain.mode == .sleep, "seed \(seed): 240秒放置で sleep（実際: \(r.brain.mode)）")
        guard r.brain.mode == .sleep else { continue }
        slept += 1
        let p = r.brain.pose.position
        if screens.contains(where: { p.y < $0.minY + 60 }) { bottom += 1 }
        // 丸まる寝姿は手前を向いて（顔が前）・棒寝は奥を向かない
        let h = r.brain.pose.heading, tuning = CatTuning()
        if r.brain.pose.action == .sleepFlat || r.brain.pose.action == .sleepProne {
            check(sin(h) <= tuning.flatBedUp + 0.01, String(format: "seed %llu: 棒寝・うつ伏せ寝で奥を向かない（向き %.2f）", seed, h))
        } else {
            let d = atan2(sin(h + .pi / 2), cos(h + .pi / 2))
            check(abs(d) <= tuning.curlBedSpread + 0.01, String(format: "seed %llu: 丸まって手前を向いて寝る（向き %.2f）", seed, h))
        }
        if seed == 7 {
            check(r.warps == 0, "放置中はカーソルに触らない")
            r.drag(from: r.cursor, to: CGPoint(x: 900, y: 600), duration: 0.6)
            r.run(seconds: 0.2)
            check(r.brain.mode != .sleep, "動かすと起きる（実際: \(r.brain.mode)）")
        }
    }
    // ⚠️ 前は画面の下の近い方の隅で寝ていた（いつも右下）
    check(bottom < slept, "寝る所がいつも画面の下の端ではない（\(slept) 回のうち \(bottom) 回）")
}

// MARK: - E. 遠くから走ってきて、そのままドリブル

print("E. 遠くから走ってきた時、ときどき勢いのまま両前足で交互に叩いて転がしていく")
var dribbles = 0
var tapsPerDribble: [Int] = []
var slides: [CGFloat] = []
var interruptedOK = 0
var toEdgeCount = 0
var midStopCount = 0
let maxCarry = CatTuning().dribbleLength.upperBound * CatTuning().dribbleToEdge
for seed in UInt64(200)..<240 {
    var r = Run(seed: seed, cursor: CGPoint(x: 400, y: 300))
    r.run(seconds: 1)
    // 端の近く（右端まで約 240pt）と、2枚目の画面の真ん中（どの端まで 500pt 以上）を半々で。
    let stopAt = seed % 4 < 2 ? CGPoint(x: 1200, y: 650) : CGPoint(x: 2400, y: 440)
    r.drag(from: CGPoint(x: 400, y: 300), to: stopAt, duration: 0.6)
    r.run(seconds: 10) { $0.brain.mode == .dribble || $0.brain.mode == .pushAway }
    guard r.brain.mode == .dribble else { continue }
    dribbles += 1
    let grabbedAt = r.cursor
    if seed % 2 == 0 {
        // 転がしている途中で動かしたら、すぐやめる。
        r.run(seconds: 0.1)
        r.tick(user: CGPoint(x: r.cursor.x - 40, y: r.cursor.y + 20))
        let warpsBefore = r.warps
        r.drag(from: r.cursor, to: CGPoint(x: 500, y: 500), duration: 0.5)
        if r.brain.mode != .dribble && r.warps == warpsBefore && r.warpWhileUserMoved == 0 { interruptedOK += 1 }
        else { check(false, "seed \(seed): 転がしている途中で動かしてもやめなかった mode=\(r.brain.mode)") }
        continue
    }
    r.dribbleTaps = 0
    r.run(seconds: 15) { $0.brain.mode != .dribble }
    tapsPerDribble.append(r.dribbleTaps)
    let carried = grabbedAt.distance(to: r.cursor)
    slides.append(carried)
    if carried > maxCarry + 3 { check(false, "seed \(seed): 転がしすぎ \(carried)pt") }
    if r.brain.mode == .bored && atEdge(r.cursor) {
        toEdgeCount += 1
    } else {
        midStopCount += 1
        r.run(seconds: 3) { $0.brain.mode == .pushAway }
        if ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil {
            print("    E seed \(seed): \(r.brain.mode) cursor=\(r.cursor) cat=\(r.brain.pose.position) 流れ=\(r.modes.suffix(6).map(\.rawValue))")
        }
        if r.brain.mode != .pushAway { check(false, "seed \(seed): 途中で止まった後にチョンチョンへ戻らない mode=\(r.brain.mode)") }
    }
    if r.offScreen > 0 { check(false, "seed \(seed): 猫が画面外 \(r.offScreen) tick") }
}
print(String(format: "  40通り中 %d 回ドリブル・転がした距離 %.0f〜%.0fpt・叩いた回数 %d〜%d", dribbles, slides.min() ?? 0, slides.max() ?? 0,
             tapsPerDribble.min() ?? 0, tapsPerDribble.max() ?? 0))
check(dribbles > 4 && dribbles < 30, "毎回ではないが、ときどきドリブルする")
check((tapsPerDribble.min() ?? 0) >= 4, "ドリブルは何度も叩いて転がす（最少 \(tapsPerDribble.min() ?? 0) 回）")
check(toEdgeCount > 0 && midStopCount > 0, "端が近ければ端まで（\(toEdgeCount) 回）、遠ければ途中で止めてチョンチョン（\(midStopCount) 回）")
check(interruptedOK > 0, "転がしている途中で動かすと、すぐやめる（\(interruptedOK) 回確認）")

// MARK: - F. 失敗する猫：走り出してから逃げられると、元の場所へ突っ込んで空振り

print("F. 走り出してから逃げると元の場所へ突っ込んで空振る（足踏み中に動かせば追い直す）")
var runInMiss = 0, runInFollow = 0, windUpFollow = 0, dashMiss = 0, windUpCatch = 0, farFollow = 0
// 元の場所まで（床の上で）の距離＝missCommit より近い時だけ、気づかずに突っ込む（遠い時は追い直す）。
func floorGap(_ r: Run) -> CGFloat {
    hypot(r.cursor.x - r.brain.pose.position.x, (r.cursor.y - r.brain.pose.position.y) / CatTuning().floorTilt)
}
let nearGap = CatTuning().missCommit - 40
for seed in UInt64(300)..<400 {
    var r = Run(seed: seed, cursor: CGPoint(x: 400, y: 300))
    r.run(seconds: 1)
    r.drag(from: CGPoint(x: 400, y: 300), to: CGPoint(x: 1150, y: 450), duration: 0.6)
    // 止めてから少し待つ（走り込み中か、足踏み中）。
    r.run(seconds: 0.45) { $0.brain.mode == .windUp || $0.brain.mode == .dribble || $0.brain.mode == .pushAway }
    let warpsBefore = r.warps
    let escapeTo = CGPoint(x: 500, y: 800)
    var kind = ""
    if r.brain.mode == .windUp {
        switch seed % 3 {
        case 0:
            kind = "足踏み中に動かす"
            r.run(seconds: 0.3)
            let from = r.modes.count
            r.drag(from: r.cursor, to: escapeTo, duration: 0.25)
            // 動かした直後に溜めをやめて追い直す（その後に止まった所で、また足踏みから突っ込むのは正しい）。
            let after = r.modes[from...]
            if after.first == .chase && !after.contains(.dash) { windUpFollow += 1 }
            else { check(false, "seed \(seed): 足踏み中に動かしたのに追い直さない \(after.map(\.rawValue))") }
        case 1 where (seed / 3) % 2 == 0:
            kind = "走り出してから逃げる"
            r.run(seconds: 3) { $0.brain.mode == .dash }
            r.run(seconds: 3) { floorGap($0) <= nearGap || $0.brain.mode != .dash }
            r.drag(from: r.cursor, to: escapeTo, duration: 0.25)
        case 1:
            r.run(seconds: 3) { $0.brain.mode == .dash }
            r.run(seconds: 0.1)
            guard floorGap(r) > CatTuning().missCommit + 20 else { continue }
            kind = "遠いうちに逃げる"
            r.drag(from: r.cursor, to: escapeTo, duration: 0.25)
        default:
            kind = "逃がさない"
        }
    } else if r.brain.mode == .chase {
        // 着く直前に逃げる回と、まだ遠いうちに逃げる回。
        r.maxDashSpeed = 0
        if seed % 2 == 0 {
            r.run(seconds: 3) { floorGap($0) <= nearGap || $0.brain.mode != .chase }
            guard r.brain.mode == .chase else { continue }
            kind = "走り込み中に逃げる"
        } else {
            guard floorGap(r) > CatTuning().missCommit + 20 else { continue }
            kind = "遠いうちに逃げる"
        }
        r.drag(from: r.cursor, to: escapeTo, duration: 0.25)
    } else {
        continue
    }
    // 追い直した後に、止まった所でまた足踏みすることがある＝その前で打ち切る（速さは最初の突っ込みだけで見る）。
    r.run(seconds: 6) { [.miss, .dribble, .pushAway].contains($0.brain.mode) || (["走り込み中に逃げる", "遠いうちに逃げる"].contains(kind) && $0.brain.mode == .windUp) }
    let missed = r.brain.mode == .miss
    if missed {
        // 空振り中はカーソルに触らず、最後はまた気づいて追いかける。
        r.run(seconds: 8) { $0.brain.mode != .miss }
        if r.warps != warpsBefore { check(false, "seed \(seed): 空振りの流れでカーソルを動かした") }
        if ![CatMode.notice, .chase].contains(r.brain.mode) { check(false, "seed \(seed): 空振りの後が \(r.brain.mode)") }
        if !r.modes.contains(.dash) { check(false, "seed \(seed): dash を通らずに空振り") }
    }
    switch kind {
    case "足踏み中に動かす":
        break
    case "走り出してから逃げる":
        if r.maxDashSpeed < CatTuning().runSpeed * 1.2 { check(false, "seed \(seed): 足踏みの後のダッシュがふだんの走りと変わらない \(r.maxDashSpeed)pt/s") }
        if missed { dashMiss += 1 } else { check(false, "seed \(seed): 走り出してから逃げたのに空振らない mode=\(r.brain.mode)") }
    case "遠いうちに逃げる":
        if missed { check(false, "seed \(seed): まだ遠いうちに逃げたのに、元の場所へ突っ込んだ \(r.modes.suffix(5).map(\.rawValue))") } else { farFollow += 1 }
    case "逃がさない":
        if r.brain.mode == .dribble { windUpCatch += 1 } else { check(false, "seed \(seed): 足踏みの後、止まっているカーソルを掴まない mode=\(r.brain.mode)") }
    default:
        if r.maxDashSpeed > CatTuning().runSpeed + 1 { check(false, "seed \(seed): 足踏みなしの突っ込みが速すぎる \(r.maxDashSpeed)pt/s") }
        if missed { runInMiss += 1 } else { runInFollow += 1 }
    }
    if r.offScreen > 0 { check(false, "seed \(seed): 猫が画面外 \(r.offScreen) tick") }
    if r.warpWhileUserMoved > 0 { check(false, "seed \(seed): ユーザーが動かした tick に warp した") }
}
print("  足踏み中に動かす→追い直し \(windUpFollow)／足踏み後に走り出してから逃げる→空振り \(dashMiss)／逃がさない→掴む \(windUpCatch)")
print("  走り込み中に逃げる→空振り \(runInMiss)・追い直し \(runInFollow)／遠いうちに逃げる→追い直し \(farFollow)")
check(farFollow > 0, "まだ遠いうちに逃げたら、元の場所へは突っ込まずに追い直す（\(farFollow) 回・FAIL 行が無ければ合格）")
check(windUpFollow > 0 && dashMiss > 0 && windUpCatch > 0, "足踏み中に動かせば追い直し、走り出してから逃げれば空振り、逃がさなければ掴む")
check(runInMiss > 0 && runInFollow > 0, "走り込み中に逃げると、空振る時と追い直す時がある")

// MARK: - G. 上の端へは押さない（奥を向いて叩かない）

print("G. 上の端の近くで止めても、上へは押さず、奥を向いて叩かない")
do {
    var done = 0, worst: CGFloat = 0, climbed: CGFloat = 0
    for seed in UInt64(500)..<530 {
        // 右上の隅の近く・真ん中・左上の隅の近く。猫は近くから（遠いとドリブルで来る）。
        let xs: [CGFloat] = [1395, 720, 45]
        let stopAt = CGPoint(x: xs[Int(seed % 3)], y: 860)
        let from = CGPoint(x: min(max(stopAt.x, 200), 1240), y: 720)
        var r = Run(seed: seed, cursor: from, cat: CGPoint(x: from.x + (seed % 2 == 0 ? -60 : 60), y: 680))
        r.run(seconds: 1)
        r.drag(from: from, to: stopAt, duration: 0.8)
        r.strokes = []
        r.run(seconds: 240) { $0.brain.mode == .bored }
        if ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil {
            print("    G seed \(seed): \(r.brain.mode) cursor=\(r.cursor) strokes=\(r.strokes.count) 流れ=\(r.modes.suffix(6).map(\.rawValue))")
        }
        guard r.brain.mode == .bored else {
            check(false, "seed \(seed): 端まで押しきらなかった mode=\(r.brain.mode) cursor=\(r.cursor)")
            continue
        }
        if r.cursor.y >= screens[0].maxY - 4 && r.cursor.x - screens[0].minX > 3 && screens[0].maxX - r.cursor.x > 3 {
            check(false, "seed \(seed): 上の端まで運んだ cursor=\(r.cursor)")
        }
        // （ドリブルで端まで運んだ回は、チョンの向きを数えない）
        if r.strokes.isEmpty { continue }
        done += 1
        let s = screens[0]
        if !(r.cursor.x - s.minX <= 3 || s.maxX - r.cursor.x <= 3 || r.cursor.y - s.minY <= 3) {
            check(false, "seed \(seed): 左右・下の端に着いていない cursor=\(r.cursor)")
        }
        for s in r.strokes { worst = max(worst, sin(s.heading)) }
        climbed = max(climbed, r.cursor.y - stopAt.y)
        if r.offScreen > 0 { check(false, "seed \(seed): 猫が画面外 \(r.offScreen) tick") }
    }
    print(String(format: "  端まで押した %d 回・向きの sin 最大 %.2f（1＝真上＝奥を向いた）・カーソルが上へ動いた最大 %.0fpt", done, worst, climbed))
    check(done > 15 && worst <= sin(CatTuning().maxUpTilt) + 0.01, "奥を向いて叩かない")
}

// MARK: - H. そばでゆっくり動かしても、歩かずに床を滑らない

print("H. 猫のそばでカーソルをゆっくり動かす")
do {
    var slid: CGFloat = 0, walked: CGFloat = 0, grabs = 0
    for seed in UInt64(600)..<630 {
        var r = Run(seed: seed, cursor: CGPoint(x: 500, y: 400), cat: CGPoint(x: 380, y: 380))
        r.run(seconds: 0.5)
        r.drag(from: CGPoint(x: 500, y: 400), to: CGPoint(x: 520, y: 405), duration: 0.3)
        // 猫がそばに来るまで、小さく動かし続ける（止めるとチョンチョンが始まる）。
        var at = CGPoint(x: 520, y: 405)
        for k in 0..<60 {
            let to = CGPoint(x: at.x + (k % 2 == 0 ? 4 : -4), y: at.y)
            r.drag(from: at, to: to, duration: 0.1)
            at = to
        }
        r.slid = 0
        r.glide = [:]
        // ゆっくり（毎秒 25〜60pt）あちこちへ。
        var g = SplitMix64(seed: seed)
        for _ in 0..<6 {
            let to = CGPoint(x: at.x + CGFloat.random(in: -120...120, using: &g), y: at.y + CGFloat.random(in: -80...80, using: &g))
            r.drag(from: at, to: to, duration: Double(at.distance(to: to)) / Double.random(in: 25...60, using: &g))
            at = to
        }
        slid += r.slid
        walked += (r.glide[.chase]?.forward ?? 0)
        if r.modes.contains(.cling) { grabs += 1 }
        if r.warps > 0 { check(false, "seed \(seed): 動かしている間にカーソルを動かした") }
    }
    print(String(format: "  歩いて動いた %.0fpt・歩かずに滑った %.1fpt・飛びついて掴んだ %d/30 回", walked, slid, grabs))
    check(slid < 1, "歩く動きをしていない時は、体が動かない")
    check(walked > 500, "カーソルが離れたら、歩いてついて行く")
    check(grabs > 0 && grabs < 30, "ゆっくり近づいたカーソルに、ときどき飛びつく")
}

// MARK: - I. チョンチョンの最中にゆっくり動かすと、しがみついて引きずられる

print("I. 触っている時にゆっくり動かすと、しがみついたまま引きずられる")
do {
    var clung = 0, released = 0, resumed = 0
    var farthest: CGFloat = 0
    for seed in UInt64(700)..<730 {
        var r = Run(seed: seed, cursor: CGPoint(x: 400, y: 300))
        r.run(seconds: 1)
        r.drag(from: CGPoint(x: 400, y: 300), to: CGPoint(x: 700, y: 450), duration: 1.5)
        r.run(seconds: 30) { $0.warps >= 2 }
        r.run(seconds: 2) { $0.brain.mode == .pushAway && $0.brain.pose.pawExtension == 0 }
        let warpsBefore = r.warps
        let from = r.cursor
        // ゆっくり引く（毎秒 80pt）。
        let to = CGPoint(x: from.x - 160, y: from.y + 60)
        let n = Int(2 * fps)
        for i in 1...n {
            r.tick(user: from.lerp(to, CGFloat(i) / CGFloat(n)))
            if r.brain.mode == .cling, i > 20 {
                let p = r.brain.pose.position
                let d = hypot(r.cursor.x - p.x, (r.cursor.y - p.y) / CatTuning().floorTilt)
                if ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil, d > CatTuning().clingReach + 1 {
                    print(String(format: "    I seed %llu i=%d 前足からカーソルまで %.1f cursor=(%.0f,%.0f) cat=(%.1f,%.1f)", seed, i, d, r.cursor.x, r.cursor.y, p.x, p.y))
                }
                farthest = max(farthest, d)
            }
        }
        if r.brain.mode == .cling { clung += 1 } else {
            check(false, "seed \(seed): ゆっくり動かしたのに、しがみつかない mode=\(r.brain.mode) 流れ=\(r.modes.suffix(4).map(\.rawValue))")
            continue
        }
        if r.warps != warpsBefore { check(false, "seed \(seed): 引きずられている間にカーソルを動かした") }
        if seed % 2 == 0 {
            // 速く動かすと、振りほどかれる。
            r.drag(from: r.cursor, to: CGPoint(x: r.cursor.x + 500, y: r.cursor.y + 100), duration: 0.4)
            if r.brain.mode != .cling { released += 1 } else { check(false, "seed \(seed): 速く動かしても離さない") }
        } else {
            // 止めると、起き上がってまたチョンチョン。
            r.run(seconds: 4) { $0.brain.mode == .pushAway }
            if r.brain.mode == .pushAway { resumed += 1 } else { check(false, "seed \(seed): 止めてもチョンチョンに戻らない mode=\(r.brain.mode)") }
        }
        if r.offScreen > 0 { check(false, "seed \(seed): 猫が画面外 \(r.offScreen) tick") }
    }
    print(String(format: "  しがみついた %d/30・速く動かして振りほどいた %d・止めてチョンチョンに戻った %d・前足からカーソルまで最大 %.0fpt", clung, released, resumed, farthest))
    check(clung == 30, "触っている時にゆっくり動かすと、しがみつく")
    check(farthest <= CatTuning().clingReach + 1, "引きずられている間、前足はカーソルに届いている")
}

// MARK: - J. 跳びかかる猫（子猫）：遠くから走ってきたら、手前で止まらずに跳びかかって押さえる

print("J. 跳びかかる猫（子猫）は、遠くから走ってきたら跳びかかって両前足で押さえ、少し確かめてからチョンチョン")
var kittenTuning = CatTuning()
kittenTuning.dribbles = false
kittenTuning.pounces = true
kittenTuning.kneads = true
kittenTuning.sleepsFlat = true
kittenTuning.sleepsProne = true
kittenTuning.hops = true
kittenTuning.swipes = true
kittenTuning.hisses = true
kittenTuning.meows = true
kittenTuning.carries = true
/// O：くわえて速足（小走り）で運んだ回・くわえた回（O の場面を合わせて数える）。
var carryTrotTally = (trotted: 0, carries: 0)
var pounced = 0, pinned = 0, overLeaps = 0, pinnedToPush = 0, stoppedShort = 0, warpsInPounce = 0, kittenDribbles = 0
var sneakedIn = 0, stoodAfterPin = 0, windUpLeaps = 0, windUpRan = 0
var pinGap: CGFloat = 0
var pinHeld: [Double] = []
var maxClingTurn: CGFloat = 0
var swungLetGo = 0, swung = 0
for seed in UInt64(700)..<740 {
    var r = Run(seed: seed, cursor: CGPoint(x: 400, y: 300), tuning: kittenTuning)
    r.run(seconds: 1)
    r.drag(from: CGPoint(x: 400, y: 300), to: CGPoint(x: 1100, y: 600), duration: 0.6)
    // 跳ばない回は、走る勢いのまま手前で止まらずに、離れた所から忍び足で寄る（チョンチョンを始める直前の動きを見る）。
    var lastGait = CatAction.stand
    r.run(seconds: 8) {
        if $0.brain.mode == .chase, [.run, .trot, .walk, .stalk].contains($0.brain.pose.action) { lastGait = $0.brain.pose.action }
        return [.pounce, .pushAway, .miss, .dribble].contains($0.brain.mode)
    }
    if r.modes.contains(.dribble) { kittenDribbles += 1 }
    guard r.brain.mode == .pounce else {
        if r.brain.mode == .pushAway { if lastGait == .stalk { sneakedIn += 1 } else { stoppedShort += 1 } }
        if ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil {
            print("    J seed \(seed): 跳ばなかった \(r.brain.mode) 流れ=\(r.modes.suffix(6).map(\.rawValue))")
        }
        continue
    }
    pounced += 1
    // 足踏みした回は、足踏みの構えからそのまま跳ぶ（足踏みの後に走らない＝「構え→立って走る→沈んで跳ぶ」はバウンドに見えた）。
    if let w = r.modes.lastIndex(of: .windUp) {
        windUpLeaps += 1
        if r.modes[w...].contains(.dash) { windUpRan += 1 }
    }
    let warpsBefore = r.warps
    r.run(seconds: 2) { $0.brain.mode != .pounce }
    if r.warps != warpsBefore { warpsInPounce += 1 }
    if r.brain.mode == .cling {
        pinned += 1
        let p = r.brain.pose
        pinGap = max(pinGap, CGPoint(x: p.position.x + p.pawTip.dx, y: p.position.y + p.pawTip.dy).distance(to: r.cursor))
        if seed % 3 == 0 {
            // 押さえた後に、猫の横から後ろへ回すように動かす＝向きは少しずつしか変わらず、後ろへ回されたら離す（高速回転しない）。
            swung += 1
            let c = r.cursor, at = p.position
            let away = CGVector(dx: c.x - at.x, dy: c.y - at.y)
            var last = floorYaw(screenHeading: r.brain.pose.heading, tilt: CatTuning().floorTilt)
            let n = Int(0.5 * fps)
            for i in 1...n {
                let a = Double(i) / Double(n) * .pi * 0.9
                let v = CGVector(dx: away.dx * cos(a) - away.dy * sin(a), dy: away.dx * sin(a) + away.dy * cos(a))
                r.tick(user: CGPoint(x: at.x + v.dx * 1.3, y: at.y + v.dy * 1.3))
                let yaw = floorYaw(screenHeading: r.brain.pose.heading, tilt: CatTuning().floorTilt)
                if r.brain.mode == .cling { maxClingTurn = max(maxClingTurn, abs(remainder(yaw - last, 2 * .pi)) * CGFloat(fps)) }
                last = yaw
            }
            if r.brain.mode != .cling { swungLetGo += 1 }
            continue
        }
        let t0 = r.t
        // 押さえた後は、背を伸ばして立たずに低い構えのまま起きる（高く立ってから構えに戻ると、弾んで見える）。
        var stood = false
        r.run(seconds: 6) {
            if $0.brain.pose.action == .stand { stood = true }
            return $0.brain.mode == .pushAway
        }
        if stood { stoodAfterPin += 1 }
        if r.brain.mode == .pushAway {
            pinnedToPush += 1
            pinHeld.append(r.t - t0)
        }
    } else if r.brain.mode == .chase {
        overLeaps += 1
        r.run(seconds: 6) { $0.brain.mode == .pushAway }
        if r.brain.mode != .pushAway { check(false, "seed \(seed): 押さえ損ねた後にチョンチョンへ戻らない mode=\(r.brain.mode)") }
    }
    if r.offScreen > 0 { check(false, "seed \(seed): 猫が画面外 \(r.offScreen) tick") }
}
print(String(format: "  40通り中 %d 回跳びかかった（押さえた %d・押さえ損ねて行き過ぎた %d）・忍び足で寄った %d 回・走る勢いのまま手前で止まった %d 回・押さえてから起き上がるまで %.1f〜%.1f 秒",
             pounced, pinned, overLeaps, sneakedIn, stoppedShort, pinHeld.min() ?? 0, pinHeld.max() ?? 0))
check(kittenDribbles == 0, "ドリブルしない猫はドリブルしない（\(kittenDribbles) 回）")
check(pounced >= 8 && pounced <= 28, "遠くから走ってきたら、ときどき跳びかかる（\(pounced)/40）")
check(stoppedShort == 0 && sneakedIn > 0, "跳ばない回は、走る勢いのまま手前で止まらずに、忍び足で寄る（\(sneakedIn) 回・止まった \(stoppedShort) 回）")
check(pinned > 0 && overLeaps > 0, "ふだんは押さえ（\(pinned) 回）、ときどき勢い余って押さえ損ねる（\(overLeaps) 回）")
check(warpsInPounce == 0, "跳びかかってもカーソルは動かさない（動かした回 \(warpsInPounce)）")
check(pinGap <= 3, String(format: "押さえた所で、両前足の先がカーソルの上（ずれ最大 %.1fpt）", pinGap))
check(maxClingTurn <= kittenTuning.clingTurnRate + 0.01 && swungLetGo == swung,
      String(format: "押さえた後に横から後ろへ回すと、少しずつ向き直り（最大 %.1f rad/秒）、後ろへ回されたら離す（%d/%d）", maxClingTurn, swungLetGo, swung))
check(pinnedToPush == pinned - swung && (pinHeld.min() ?? 0) >= kittenTuning.pinTime.lowerBound - 0.05,
      "押さえたら少し確かめてから、起き上がってチョンチョン（\(pinnedToPush)/\(pinned)）")
check(windUpLeaps > 0 && windUpRan == 0, "足踏みした回は、その構えからそのまま跳ぶ（\(windUpLeaps) 回・走った回 \(windUpRan)）")
check(stoodAfterPin == 0, "押さえた後は、高く立たずに低い構えのまま起きてチョンチョンへ（立った回 \(stoodAfterPin)）")

// MARK: - K. 子猫の自由行動：ふみふみ・棒寝・うつ伏せ寝

print("K. 子猫は自由行動の時（カーソルと遊んでいない時）にふみふみし、寝る時にときどき棒寝・うつ伏せ寝になる")
do {
    var kneadRuns = 0, kneadBeforeSleep = 0, flat = 0, prone = 0, curled = 0, notSleeping = 0
    for seed in UInt64(300)..<330 {
        var r = Run(seed: seed, cursor: CGPoint(x: 700, y: 500), tuning: kittenTuning)
        var lastAwake: CatAction = .stand
        r.run(seconds: 260) { r in
            if r.brain.mode != .sleep { lastAwake = r.brain.pose.action }
            return false
        }
        if r.actionModes[.knead] != nil { kneadRuns += 1 }
        guard r.brain.mode == .sleep else { notSleeping += 1; continue }
        if lastAwake == .knead { kneadBeforeSleep += 1 }
        switch r.brain.pose.action {
        case .sleepFlat: flat += 1
        case .sleepProne: prone += 1
        case .sleep: curled += 1
        default: break
        }
        if r.brain.pose.action == .sleepFlat || r.brain.pose.action == .sleepProne {
            let h = r.brain.pose.heading
            check(sin(h) <= kittenTuning.flatBedUp + 0.01, String(format: "seed %llu: 棒寝・うつ伏せ寝で奥を向かない（向き %.2f）", seed, h))
        }
        check(r.warps == 0, "seed \(seed): 放っておく間はカーソルに触らない")
    }
    print("  30通り中 ふみふみした \(kneadRuns)・寝る前にふみふみ \(kneadBeforeSleep)・棒寝 \(flat)・うつ伏せ寝 \(prone)・丸まって寝た \(curled)・寝なかった \(notSleeping)")
    check(notSleeping == 0, "放っておくと寝る")
    check(kneadRuns > 10 && kneadBeforeSleep > 5 && kneadBeforeSleep < 30, "ふみふみする（毎回ではないが、寝る前にもよく）")
    check(flat > 3 && prone > 3 && curled > flat && curled > prone, "寝る時、ときどき棒寝・うつ伏せ寝になる（丸まる方が多い）")
    // フラグの無い猫（頭脳の既定）はしない
    var b = Run(seed: 301, cursor: CGPoint(x: 700, y: 500))
    b.run(seconds: 260)
    check(b.actionModes[.knead] == nil && b.actionModes[.sleepFlat] == nil && b.actionModes[.sleepProne] == nil, "フラグの無い猫は、ふみふみも棒寝もうつ伏せ寝もしない")
}

// MARK: - L. ぴょんこ（子猫）：寄って行く途中に、歩き・走りの代わりにたまに跳ねながら進む

print("L. 子猫は寄って行く途中に、ときどきぴょんこ（区間の頭から頭まで跳ね、その間も向いている方へ進み、滑らない）")
do {
    var hopRuns = 0, ticks = 0, slid: CGFloat = 0
    var g: (forward: CGFloat, side: CGFloat, back: CGFloat) = (0, 0, 0)
    var starts: [Double] = [], ends: [(at: Double, to: CatAction)] = []
    var modes = Set<CatMode>()
    for seed in UInt64(900)..<940 {
        var r = Run(seed: seed, cursor: CGPoint(x: 420, y: 260), tuning: kittenTuning)
        r.run(seconds: 1)
        // ゆっくり遠ざかるカーソルを追わせる（止まったカーソルへ遠くから走る回は、跳びかかり・忍び寄りの方＝J）。
        r.drag(from: r.cursor, to: CGPoint(x: 900, y: 320), duration: 3.5)
        r.run(seconds: 3)
        if r.hopTicks > 0 { hopRuns += 1 }
        ticks += r.hopTicks
        slid += r.slid
        g.forward += r.hopGlide.forward; g.side += r.hopGlide.side; g.back += r.hopGlide.back
        starts += r.hopStarts
        ends += r.hopEnds
        modes.formUnion(r.actionModes[.hop] ?? [])
    }
    let gaitEnds = ends.filter { CatAction.gaits.contains($0.to) }
    let edge = { (x: Double) in min(x, 1 - x) }
    print(String(format: "  40通り中 %d 回ぴょんこ（%.1f 秒）・跳んだ間の体の動き 前 %.0f・横 %.1f・後ろ %.1f pt・跳び終えて歩き等へ %d 回・止まった等 %d 回",
                 hopRuns, Double(ticks) / fps, g.forward, g.side, g.back, gaitEnds.count, ends.count - gaitEnds.count))
    check(hopRuns >= 4 && hopRuns <= 30, "寄って行く途中に、ときどきぴょんこ（\(hopRuns)/40）")
    check(modes.subtracting([.chase]).isEmpty, "ぴょんこは追いかけて寄って行く時だけ（\(modes.map(\.rawValue))）")
    check(g.side + g.back <= g.forward * 0.02, String(format: "跳ねている間、体は向いている方へ進む（横や後ろへ %.1f%%）", (g.side + g.back) / max(g.forward, 1) * 100))
    check(slid < 1, String(format: "歩く動きをしていない時は、体が動かない（滑り %.1fpt）", slid))
    check(starts.allSatisfy { edge($0) < 0.05 } && gaitEnds.allSatisfy { edge($0.at) < 0.05 },
          String(format: "跳び始め・跳び終わりは区間の頭（4本とも床）＝宙で始まらない・終わらない（ずれ最大 %.2f・%.2f）",
                 starts.map(edge).max() ?? 0, gaitEnds.map { edge($0.at) }.max() ?? 0))
    var b = Run(seed: 901, cursor: CGPoint(x: 420, y: 260))
    b.run(seconds: 1)
    b.drag(from: b.cursor, to: CGPoint(x: 900, y: 320), duration: 3.5)
    b.run(seconds: 3)
    check(b.hopTicks == 0, "フラグの無い猫はぴょんこしない")
}

// MARK: - M. 肉球のチョン（子猫）：チョンの主役は横払い、つま先でつつくのも残す

print("M. 子猫のチョンは肉球の横払いが主役（つま先でつつくのも混ざる）・払う時も前足の先がカーソルの上・滑らない")
do {
    var swipes = 0, toes = 0, swipeLeft = 0, reached = 0
    var inward = 0, outward = 0
    var gap: CGFloat = 0, slid: CGFloat = 0, startsAway = 0
    var g: (forward: CGFloat, side: CGFloat, back: CGFloat) = (0, 0, 0)
    for seed in UInt64(1)...20 {
        var r = Run(seed: seed, cursor: CGPoint(x: 400, y: 300), tuning: kittenTuning)
        r.run(seconds: 1)
        r.drag(from: CGPoint(x: 400, y: 300), to: CGPoint(x: 700, y: 450), duration: 1.5)
        var lastStroke = 0
        var pending: (stroke: (paw: CatAction, heading: CGFloat, cursor: CGPoint), at: Double)?
        r.run(seconds: 600) { r in
            // 横払いで弾いた向き＝払う側（右前足なら猫の左）へ寄ったか（払い始めてから 0.25 秒の動きで見る）。
            if let p = pending, r.t >= p.at + 0.25 {
                let tilt = CatTuning().floorTilt
                let yaw = floorYaw(screenHeading: p.stroke.heading, tilt: tilt)
                let dx = r.cursor.x - p.stroke.cursor.x, dy = (r.cursor.y - p.stroke.cursor.y) / tilt
                let leftward = -dx * sin(yaw) + dy * cos(yaw)
                if (leftward > 0) == (p.stroke.paw == .swipe) { inward += 1 } else { outward += 1 }
                pending = nil
            }
            if r.strokes.count > lastStroke, let s = r.strokes.last, s.paw == .swipe || s.paw == .swipeLeft { pending = (s, r.t) }
            lastStroke = r.strokes.count
            return r.brain.mode == .bored
        }
        if r.brain.mode == .bored && atEdge(r.cursor) { reached += 1 }
        let paws = r.strokes.map(\.paw)
        swipes += paws.filter { $0 == .swipe || $0 == .swipeLeft }.count
        swipeLeft += paws.filter { $0 == .swipeLeft }.count
        toes += paws.filter { $0 == .paw || $0 == .pawLeft }.count
        gap = max(gap, r.maxPawGap)
        slid += r.slid
        startsAway += r.strokeStartsAway
        let p = r.glide[.pushAway] ?? (0, 0, 0)
        g.forward += p.forward; g.side += p.side; g.back += p.back
    }
    print(String(format: "  チョン: 横払い %d（左 %d）・つま先 %d 回／横払いで払う側へ弾いた %d・反対へ %d／押している間の体の動き 前 %.0f・横や後ろ %.1f pt",
                 swipes, swipeLeft, toes, inward, outward, g.forward, g.side + g.back))
    check(reached == 20, "子猫も端まで押しやって飽きる（\(reached)/20）")
    // （つま先＝ちょん・ぺしっの toeTapChance と、おさえる・おそるおそる＝割合はおよそ 2:1。seed の引き方がずれると 2 倍の前後を行き来した＝1.5 倍で見る）
    check(swipes * 2 > toes * 3 && toes > 0, "チョンの主役は横払い・つま先でつつくのも混ざる（横払い \(swipes)・つま先 \(toes)）")
    check(swipeLeft > 0 && swipeLeft < swipes, "横払いは左右の前足を両方使う")
    check(inward > outward * 3, "横払いは、払う側（右前足なら猫の左）へ弾く（\(inward) 対 \(outward)）")
    check(gap <= 4 && startsAway == 0, String(format: "払う時も、前足の先がカーソルの上（ずれ最大 %.1fpt・出だしの外れ %d 回）", gap, startsAway))
    check(slid < 1, String(format: "歩く動きをしていない時は、体が動かない（滑り %.1fpt）", slid))
    check(g.forward > 0 && g.side + g.back <= g.forward * 0.05, "押している間、横や後ろへ滑らない（向き直ってから歩く）")
}


// MARK: - N. 威嚇・イカ耳（子猫）

print("N. 子猫はカーソルが急に自分の方へ来るとたまに威嚇（ビクッの代わり）・周りでかちゃかちゃ動かすとイカ耳→威嚇・威嚇はその場で（跳ねない）")
do {
    var approachHiss = 0, approachStartle = 0, fidgetHiss = 0, earsOnly = 0, earsSmallHiss = 0
    var g: (forward: CGFloat, side: CGFloat, back: CGFloat) = (0, 0, 0)
    var maxTurn: CGFloat = 0, slid: CGFloat = 0
    var backToChase = 0, hissRuns = 0
    for seed in UInt64(1200)..<1240 {
        // ① 遠くで止まっていたカーソルが、猫のすぐそばへ一気に来る。
        var r = Run(seed: seed, cursor: CGPoint(x: 1000, y: 650), tuning: kittenTuning)
        r.run(seconds: 3)
        let cat = r.brain.pose.position
        r.drag(from: r.cursor, to: CGPoint(x: cat.x + 70, y: cat.y + 20), duration: 0.12)
        r.run(seconds: 0.2)
        if r.hissCount > 0 { approachHiss += 1 }
        if r.modes.contains(.startle) { approachStartle += 1 }
        r.run(seconds: 3.5)
        if r.hissCount > 0 {
            hissRuns += 1
            if r.brain.mode != .hiss { backToChase += 1 }
        }
        // ② そばで落ち着いた所で、カーソルを細かく行ったり来たりさせる（強く＝威嚇まで・弱く＝イカ耳だけ）。
        for strong in [true, false] {
            // （遠くから走ってくると跳びかかって押さえる＝押さえている間は揺らされても威嚇しない＝近くから寄らせる）
            var f = Run(seed: seed, cursor: CGPoint(x: 400, y: 300), cat: CGPoint(x: 330, y: 270), tuning: kittenTuning)
            f.run(seconds: 1)
            f.drag(from: f.cursor, to: CGPoint(x: 460, y: 320), duration: 1.0)
            f.run(seconds: 2.5)  // そばまで来て、チョンを始めたところ
            let base = f.cursor
            // 手で揺らす速さ＝強く 10回/秒（2秒）・弱く 4回/秒（3秒）の行ったり来たり（その間の tick は止まっている）。
            let gap = strong ? 6 : 15, flips = strong ? 20 : 12
            for i in 0..<flips {
                f.tick(user: CGPoint(x: base.x + (i % 2 == 0 ? 12 : 0), y: base.y))
                for _ in 1..<gap { f.tick() }
            }
            if strong {
                if f.hissCount == 0, ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil {
                    print("    かちゃかちゃで威嚇しなかった seed \(seed): mode=\(f.brain.mode) modes=\(f.modes.suffix(6).map(\.rawValue)) 距離 \(Int(f.brain.pose.position.distance(to: f.cursor)))")
                }
                if f.hissCount > 0 { fidgetHiss += 1 }
            } else {
                if f.maxEarsCalm > 0 { earsOnly += 1 }
                if f.hissCount > 0 { earsSmallHiss += 1 }
            }
            f.run(seconds: 3.5)
            for run in [f] {
                let h = run.glide[.hiss] ?? (0, 0, 0)
                g.forward += h.forward; g.side += h.side; g.back += h.back
                maxTurn = max(maxTurn, run.maxHissTurn)
                slid += run.slid
            }
        }
        let h = r.glide[.hiss] ?? (0, 0, 0)
        g.forward += h.forward; g.side += h.side; g.back += h.back
        maxTurn = max(maxTurn, r.maxHissTurn)
        slid += r.slid
    }
    print(String(format: "  急に来た 40回: 威嚇 %d・ビクッ %d／強くかちゃかちゃ: 威嚇 %d/40／弱く: イカ耳 %d/40（威嚇 %d）／威嚇の間の体の動き 横 %.0f・前 %.1f・後ろ %.1f pt・向きの変わり 1 tick 最大 %.2f",
                 approachHiss, approachStartle, fidgetHiss, earsOnly, earsSmallHiss, g.side, g.forward, g.back, maxTurn))
    check(approachHiss >= 6 && approachStartle >= 6 && approachHiss + approachStartle >= 36,
          "急に自分の方へ来たら、ビクッか、たまにその代わりに威嚇（威嚇 \(approachHiss)・ビクッ \(approachStartle)）")
    check(fidgetHiss >= 34, "周りでやたらかちゃかちゃ動かすと威嚇（\(fidgetHiss)/40）")
    check(earsOnly >= 34 && earsSmallHiss == 0, "威嚇ほどでない時はイカ耳だけ（\(earsOnly)/40・威嚇 \(earsSmallHiss)）")
    check(g.side + g.forward + g.back < 1,
          String(format: "威嚇の間、体はその場で動かない＝跳ねない（横 %.1f・前や後ろ %.1f pt）", g.side, g.forward + g.back))
    check(maxTurn <= 0.2, String(format: "威嚇の向き直りは、その場で足を踏み替えて（1 tick 最大 %.2f rad）", maxTurn))
    check(slid < 1, String(format: "歩く動きをしていない時は、体が動かない（滑り %.1fpt）", slid))
    check(hissRuns > 0 && backToChase == hissRuns, "威嚇し終えたら、またカーソルを追う（\(backToChase)/\(hissRuns)）")
    var b = Run(seed: 1201, cursor: CGPoint(x: 400, y: 300), cat: CGPoint(x: 330, y: 270))
    b.run(seconds: 1)
    b.drag(from: b.cursor, to: CGPoint(x: 460, y: 320), duration: 1.0)
    b.run(seconds: 2.5)
    for i in 0..<20 {
        b.tick(user: CGPoint(x: b.cursor.x + (i % 2 == 0 ? 12 : -12), y: b.cursor.y))
        for _ in 1..<6 { b.tick() }
    }
    b.run(seconds: 3)
    check(b.hissCount == 0 && b.maxEarsCalm == 0, "フラグの無い猫は威嚇しない・イカ耳にしない")
}

// MARK: - O. くわえて運ぶ（子猫）

print("O. 子猫は止まったカーソルを、チョンの代わりにたまにくわえて、歩いて別の所へ運ぶ・動かされたらその tick で放す")
do {
    var carryRuns = 0, reached = 0
    var distances: [CGFloat] = [], paths: [CGFloat] = [], turns: [CGFloat] = []
    var gap: CGFloat = 0, carrySlid: CGFloat = 0, slid: CGFloat = 0
    var dropExt: CGFloat = 0, dropGaps: [CGFloat] = []
    var g: (forward: CGFloat, side: CGFloat, back: CGFloat) = (0, 0, 0)
    var tapsBetween = 0
    var toEdge = 0, stamp = 0.0, wiggles = 0, wiggle: CGFloat = 0
    var walkedDrops = 0, drops: [(release: CGPoint, landing: CGPoint)] = []
    var trotted = 0, trotGap: CGFloat = 0
    // （60通り＝端まで運ぶ割合 carryEdgeChance 0.6 は、30通り（約50回）では振れが大きく、頭脳の乱数の引き方がずれるだけで幅を外れた）
    let carrySeeds = UInt64(1300)..<1360
    for seed in carrySeeds {
        // （遠くから走ってくると跳びかかって押さえる＝近くから寄らせる）
        var r = Run(seed: seed, cursor: CGPoint(x: 400, y: 300), cat: CGPoint(x: 330, y: 270), tuning: kittenTuning)
        r.run(seconds: 1)
        r.drag(from: r.cursor, to: CGPoint(x: 600, y: 380), duration: 1.0)
        r.run(seconds: 600) { $0.brain.mode == .bored }
        if r.brain.mode == .bored && atEdge(r.cursor) { reached += 1 }
        if !r.carried.isEmpty { carryRuns += 1 }
        distances += r.carried
        paths += r.carryPaths
        turns += r.carryTurns
        gap = max(gap, r.maxMouthGap)
        trotted += r.carryTrotted.filter { $0 }.count
        trotGap = max(trotGap, r.trotMouthGap)
        carrySlid += r.carrySlid
        dropExt = max(dropExt, r.dropExt)
        dropGaps += r.dropGaps
        let slack = kittenTuning.carryMargin + 6
        toEdge += r.carryDrops.filter { atEdge($0.release, slack: slack) || atEdge($0.landing, slack: slack) }.count
        drops += r.carryDrops
        walkedDrops += r.dropWalked.filter { $0 >= 3 }.count
        stamp += r.carryStamp
        wiggles += r.carryWiggles
        wiggle += r.carryWiggle
        slid += r.slid
        tapsBetween += r.strokes.count
        let c = r.glide[.carry] ?? (0, 0, 0)
        g.forward += c.forward; g.side += c.side; g.back += c.back
    }
    let curved = turns.filter { $0 > 0.3 }.count
    print(String(format: "  30通り中 くわえた %d 通り・%d 回（チョン %d 回）・運んだ距離 %.0f〜%.0fpt（平均 %.0f）・端まで %d 回・道のり 最大 %.0fpt・曲がった回 %d・口先とカーソルのずれ 最大 %.1fpt・運ぶ間の体の動き 前 %.0f・横や後ろ %.1f pt",
                 carryRuns, distances.count, tapsBetween, distances.min() ?? 0, distances.max() ?? 0,
                 distances.reduce(0, +) / CGFloat(max(1, distances.count)), toEdge, paths.max() ?? 0, curved, gap, g.forward, g.side + g.back))
    check(reached == carrySeeds.count, "くわえる子猫も、端まで押しやって飽きる（\(reached)/\(carrySeeds.count)）")
    check(carryRuns >= 5 && distances.count * 4 < tapsBetween, "ときどきくわえて運ぶ（チョンの方がずっと多い）")
    check((paths.max() ?? .infinity) <= kittenTuning.carryLimit + 1,
          String(format: "運ぶ道のりは上限 %.0fpt 以内", kittenTuning.carryLimit))
    check((distances.min() ?? 0) >= 100, "別の所と分かるくらい運ぶ（いちばん近くても 100pt）")
    check(distances.reduce(0, +) >= 160 * CGFloat(distances.count), "長めに運ぶ（平均 160pt 以上）")
    check(toEdge * 10 >= distances.count * 3 && toEdge * 10 <= distances.count * 7,
          "半分くらいは端まで運ぶ・それ以外は途中でぽとり（端まで \(toEdge)/\(distances.count) 回）")
    check(walkedDrops * 10 >= distances.count * 9, "止まらずに、歩きながら落とす（落ちる間に体が進んだ回 \(walkedDrops)/\(distances.count)）")
    check(wiggle < 0.3, String(format: "くわえて歩く間、向きがジグザグに揺れない（向きの変わり方が逆になった回数 %d・その大きさの合計 %.2f rad）＝口先と首が左右にカクッと振れない", wiggles, wiggle))
    check(stamp <= 0.5, String(format: "運ぶ間・落とす前に、その場で足踏みしない（歩き出した後の足踏み %.2f 秒・30通り合わせて）", stamp))
    check(curved * 3 >= turns.count, "行き先へ曲がって運ぶ回がある（まっすぐ前だけではない）")
    check(gap <= 1, String(format: "運ぶ間、口先がカーソルの上（ずれ最大 %.1fpt・速足の間 %.1fpt）", gap, trotGap))
    carryTrotTally = (trotted, distances.count)
    // （勢いで流れる分＝運ぶ速さ（小走りの回はその速さ）の 1.5 倍まで × 落ちる間 × carryDrift）
    let drift = max(kittenTuning.carrySpeed, kittenTuning.carryTrotSpeed) * 1.5 * CGFloat(kittenTuning.carryFall) * kittenTuning.carryDrift
    check(dropGaps.count == distances.count && dropExt == 0 && (dropGaps.max() ?? 0) <= drift + 1,
          String(format: "落とす時は頭を下げずに、放した所の口先の下の床へぽとりと落ちる（%d/%d 回・勢いで流れた分 最大 %.1fpt・頭の下ろし具合 最大 %.2f）",
                 dropGaps.count, distances.count, dropGaps.max() ?? 0, dropExt))
    check(carrySlid < 0.5 && slid < 1, String(format: "くわえる間は体が動かない（%.1fpt）・歩く動きをしていない時は体が動かない（%.1fpt）", carrySlid, slid))
    check(g.forward > 0 && g.side + g.back <= g.forward * 0.02, "運ぶ間も、向いている方へ歩く（横や後ろへ滑らない）")

    // 運んでいる途中に動かされたら、その tick で放す（その tick に動かさない・その後も動かさない）。
    var interrupted = 0
    for seed in UInt64(1300)..<1330 {
        var r = Run(seed: seed, cursor: CGPoint(x: 400, y: 300), cat: CGPoint(x: 330, y: 270), tuning: kittenTuning)
        r.run(seconds: 1)
        r.drag(from: r.cursor, to: CGPoint(x: 600, y: 380), duration: 1.0)
        var lastWarps = 0
        r.run(seconds: 600) { r in
            defer { lastWarps = r.warps }
            return r.brain.mode == .carry && r.warps > lastWarps || r.brain.mode == .bored
        }
        guard r.brain.mode == .carry else { continue }
        r.run(seconds: 0.2)
        guard r.brain.mode == .carry else { continue }
        interrupted += 1
        let warpsBefore = r.warps
        r.tick(user: CGPoint(x: r.cursor.x + 6, y: r.cursor.y - 3))
        if r.brain.mode == .carry || r.warpWhileUserMoved > 0 || r.warps != warpsBefore {
            check(false, "seed \(seed): 運んでいる途中に動かしたのに放さない mode=\(r.brain.mode) warp \(r.warps - warpsBefore)")
        }
        r.drag(from: r.cursor, to: CGPoint(x: r.cursor.x + 80, y: r.cursor.y + 40), duration: 0.8)
        if r.warps != warpsBefore { check(false, "seed \(seed): 放した後、動かしている間にカーソルを動かした") }
    }
    check(interrupted >= 3, "運んでいる途中に動かすと、その tick で放す（\(interrupted) 回確かめた・FAIL 行が無ければ合格）")
}

// 実機に近い画面（2560×1440 が2枚）で、いろいろな所から始めて端まで運ぶ割合を数える（
// ＝CatSim の 1440×900 では半分くらいだったが、広い画面では端が carryEdgeReach より遠い所ばかりだった）。
do {
    let saved = screens
    screens = [CGRect(x: 0, y: 0, width: 2560, height: 1440), CGRect(x: 2560, y: 0, width: 2560, height: 1440)]
    defer { screens = saved }
    var count = 0, toEdge = 0, far: [CGFloat] = []
    // くわえて速足（小走り）で運ぶのは約1割＝O の3つの場面を合わせて数える。
    var trotted = carryTrotTally.trotted, carries = carryTrotTally.carries
    for seed in UInt64(1400)..<1440 {
        var rng = SplitMix64(seed: seed &* 7919)
        func u() -> CGFloat { CGFloat.random(in: 0..<1, using: &rng) }
        let s = screens[Int(seed) % 2]
        let start = CGPoint(x: s.minX + 300 + u() * (s.width - 600), y: s.minY + 250 + u() * (s.height - 500))
        var r = Run(seed: seed, cursor: start, cat: CGPoint(x: start.x - 70, y: start.y - 30), tuning: kittenTuning)
        r.run(seconds: 1)
        r.drag(from: r.cursor, to: CGPoint(x: start.x + 300 * (u() - 0.5), y: start.y + 240 * (u() - 0.5)), duration: 1.0)
        r.run(seconds: 900) { $0.brain.mode == .bored }
        let slack = kittenTuning.carryMargin + 6
        count += r.carryDrops.count
        trotted += r.carryTrotted.filter { $0 }.count
        carries += r.carryTrotted.count
        toEdge += r.carryDrops.filter { atEdge($0.release, slack: slack) || atEdge($0.landing, slack: slack) }.count
        far += r.carried
    }
    // 作業の合間にカーソルを画面のあちこちへ置き直す（押しやられて端に寄る前に、また真ん中の方から）。
    var moved = 0, movedEdge = 0
    for seed in UInt64(1500)..<1520 {
        var rng = SplitMix64(seed: seed &* 104_729)
        func u() -> CGFloat { CGFloat.random(in: 0..<1, using: &rng) }
        let s = screens[Int(seed) % 2]
        func spot() -> CGPoint { CGPoint(x: s.minX + 150 + u() * (s.width - 300), y: s.minY + 150 + u() * (s.height - 300)) }
        let first = spot()
        var r = Run(seed: seed, cursor: first, cat: CGPoint(x: first.x - 70, y: first.y - 30), tuning: kittenTuning)
        for _ in 0..<10 {
            r.drag(from: r.cursor, to: spot(), duration: 1.2)
            r.run(seconds: 25)
        }
        let slack = kittenTuning.carryMargin + 6
        moved += r.carryDrops.count
        trotted += r.carryTrotted.filter { $0 }.count
        carries += r.carryTrotted.count
        movedEdge += r.carryDrops.filter { atEdge($0.release, slack: slack) || atEdge($0.landing, slack: slack) }.count
    }
    print(String(format: "  実機に近い画面（2560×1440 が2枚）：飽きるまで押す 40通り＝運んだ %d 回・端まで %d 回・運んだ距離 平均 %.0fpt／あちこちへ置き直す 20通り＝運んだ %d 回・端まで %d 回",
                 count, toEdge, far.reduce(0, +) / CGFloat(max(1, far.count)), moved, movedEdge))
    check(moved >= 10 && movedEdge * 10 >= moved * 3 && movedEdge * 10 <= moved * 7,
          "置き直した所からでも、半分くらいは端まで運ぶ（端まで \(movedEdge)/\(moved) 回）")
    check(count >= 10 && toEdge * 10 >= count * 3 && toEdge * 10 <= count * 7,
          "広い画面でも、半分くらいは端まで運ぶ（端まで \(toEdge)/\(count) 回）")
    check(carries >= 60 && trotted * 100 >= carries * 4 && trotted * 100 <= carries * 18,
          "10回に1回くらいは、くわえて小走り（速足）で運ぶ（\(trotted)/\(carries) 回）")
}

// MARK: - P. 前足の短い猫（マンチカン）：チョンの前の距離を手前へ・手前を向くほどさらに手前へ（アプリが起動時にモデルで測る＝pawFront）

print("P. 前足の短い猫（マンチカンの設定）も、チョンチョンして端まで押しやる・手前を向いて叩く時は前足の先をもっと手前に")
do {
    // アプリがマンチカンのモデルで測った値（PAWCHECK_DEBUG=1 の「前足で追える前の端」）。子猫の値＋子猫だけの動き。
    var munchkin = kittenTuning
    let kittenOnly = ProcessInfo.processInfo.environment["CATSIM_P_KITTEN"] != nil
    let short: CGFloat = kittenOnly ? 0 : -4.8
    munchkin.pawFollow += short
    munchkin.tapReach += short
    munchkin.tapZone = (munchkin.tapZone.lowerBound + short)...(munchkin.tapZone.upperBound + short)
    munchkin.pawFollowDown = kittenOnly ? 0 : 3.3
    var reached = 0, downTaps = 0, taps = 0
    var over: CGFloat = -.infinity, gap: CGFloat = 0, slid: CGFloat = 0, startsAway = 0
    var delays: [Double] = []
    var g: (forward: CGFloat, side: CGFloat, back: CGFloat) = (0, 0, 0)
    for seed in UInt64(1)...20 {
        // 半分は下の端の近くで止める（下の端へ押す＝手前を向いて叩く）。
        let stop = seed % 2 == 0 ? CGPoint(x: 500 + CGFloat(seed) * 20, y: 120) : CGPoint(x: 700, y: 450)
        var r = Run(seed: seed, cursor: CGPoint(x: 400, y: 300), tuning: munchkin)
        r.run(seconds: 1)
        r.drag(from: CGPoint(x: 400, y: 300), to: stop, duration: 1.5)
        let stoppedAt = r.t
        r.run(seconds: 30) { $0.warps > 0 }
        delays.append(r.t - stoppedAt)
        r.run(seconds: 600) { $0.brain.mode == .bored }
        if r.brain.mode == .bored && atEdge(r.cursor) { reached += 1 }
        if ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil {
            print(String(format: "    P seed %llu: 端 %@・手前向きで叩いた %d・前の端を越えた %.1fpt", seed, r.brain.mode == .bored ? "着いた" : "着かない", r.downTaps, r.maxFrontOver))
        }
        over = max(over, r.maxFrontOver)
        downTaps += r.downTaps
        taps += r.strokes.count
        gap = max(gap, r.maxPawGap)
        slid += r.slid
        startsAway += r.strokeStartsAway
        let p = r.glide[.pushAway] ?? (0, 0, 0)
        g.forward += p.forward; g.side += p.side; g.back += p.back
    }
    print(String(format: "  チョン %d 回（手前向きでカーソルを動かした tick %d）・止めてから最初のチョンまで 平均 %.2fs 最大 %.2fs・前の端を越えた 最大 %.2fpt",
                 taps, downTaps, delays.reduce(0, +) / Double(delays.count), delays.max()!, over))
    check(reached == 20, "前足の短い猫も端まで押しやって飽きる（\(reached)/20）")
    check(downTaps > 0 && over <= 0.75, String(format: "手前を向いて叩く時も、前足の先は縮めた前の端の内側（越えた 最大 %.2fpt）", over))
    check(gap <= 4 && startsAway == 0, String(format: "前足の先がカーソルの上（ずれ最大 %.1fpt・出だしの外れ %d 回）", gap, startsAway))
    check(slid < 1, String(format: "歩く動きをしていない時は、体が動かない（滑り %.1fpt）", slid))
    check(g.forward > 0 && g.side + g.back <= g.forward * 0.05, "押している間、横や後ろへ滑らない（向き直ってから歩く）")
}

// MARK: - Q. 猫のまわりでカーソルをぐるぐる回す

print("Q. 子猫のまわりでカーソルをぐるぐる回しても、足を動かさずに向きが変わらず、横へ滑らない")
do {
    var still: [String: CGFloat] = [:], fast: [String: CGFloat] = [:], time: [String: Double] = [:]
    var glideQ: [CatMode: (forward: CGFloat, side: CGFloat, back: CGFloat)] = [:]
    var slidQ: CGFloat = 0, warpsQ = 0
    var n = 0
    for (i, radius) in [CGFloat(45), 80, 130].enumerated() {
        for (j, period) in [0.9, 1.6, 3.0].enumerated() {
            for dir in [CGFloat(1), -1] {
                let seed = UInt64(1500 + i * 100 + j * 10) + (dir > 0 ? 0 : 1)
                var r = Run(seed: seed, cursor: CGPoint(x: 560, y: 400), cat: CGPoint(x: 500, y: 400), tuning: kittenTuning)
                // そばに来るまで小さく揺らす（止めるとチョンチョンが始まる）。
                var at = CGPoint(x: 560, y: 400)
                for k in 0..<15 {
                    let to = CGPoint(x: at.x + (k % 2 == 0 ? 3 : -3), y: at.y)
                    r.drag(from: at, to: to, duration: 0.1)
                    at = to
                }
                r.turnStill = [:]; r.turnFast = [:]; r.actionTime = [:]; r.glide = [:]; r.slid = 0; r.warps = 0
                let center = r.brain.pose.position
                var angle = atan2(at.y - center.y, at.x - center.x)
                // 今のカーソルから円の上へ寄せてから回す。
                let start = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
                r.drag(from: at, to: start, duration: 0.2)
                let ticks = Int(6 * fps)
                for _ in 0..<ticks {
                    angle += dir * 2 * .pi / CGFloat(period * fps)
                    r.tick(user: CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle)))
                }
                for (k, v) in r.turnStill { still[k, default: 0] += v }
                for (k, v) in r.turnFast { fast[k, default: 0] += v }
                for (k, v) in r.actionTime { time[k, default: 0] += v }
                for (m, g) in r.glide {
                    var a = glideQ[m] ?? (0, 0, 0)
                    a.forward += g.forward; a.side += g.side; a.back += g.back
                    glideQ[m] = a
                }
                slidQ += r.slid
                warpsQ += r.warps
                n += 1
            }
        }
    }
    let total = time.values.reduce(0, +)
    // （しがみつき cling は引きずられて回る＝数えない・D の体の動きと同じ＝乱数の流れがずれて Q の場面にも出た）
    let stillAll = still.filter { !$0.key.hasPrefix("cling/") }.values.reduce(0, +), fastAll = fast.values.reduce(0, +)
    print(String(format: "  %d 通り・%.0f 秒：足を動かさずに回った %.1f rad・足の踏み替えより速く回った %.1f rad・歩かずに滑った %.1fpt", n, total, stillAll, fastAll, slidQ))
    let walking: [CatMode] = [.chase, .pushAway, .notice]
    let f = walking.reduce(CGFloat(0)) { $0 + (glideQ[$1]?.forward ?? 0) }
    let side = walking.reduce(CGFloat(0)) { $0 + (glideQ[$1]?.side ?? 0) }
    let back = walking.reduce(CGFloat(0)) { $0 + (glideQ[$1]?.back ?? 0) }
    print(String(format: "  体の動き（追う・気づく・チョン）: 前 %.0f・横 %.0f・後ろ %.0f pt", f, side, back))
    // （前は 1.7 rad＝追いかけて着いた所・落ち着いた間に、足を動かさずに向きを合わせていた）
    check(stillAll < 0.5, String(format: "回されても、足を動かさずに向きを変えない（%.2f rad）", stillAll))
    check(slidQ < 1 && side + back <= f * 0.02, String(format: "回されても、歩かずに滑らない（%.1fpt）・横や後ろへ動かない（%.1f%%）", slidQ, (side + back) / max(f, 1) * 100))
    // 描く側（足を床に留める・その場で回る時の足踏み）は DESKTOPCAT_PAWCHECK=1 PAWCHECK_SCENE=circle で見る。
    if ProcessInfo.processInfo.environment["CATSIM_CIRCLE"] != nil {
        for (k, v) in time.sorted(by: { $0.value > $1.value }) {
            print(String(format: "    %-22@ %5.1f 秒  足なしで回った %5.2f rad  速すぎ %5.2f rad", k as NSString, v, still[k] ?? 0, fast[k] ?? 0))
        }
        for (m, g) in glideQ.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            print(String(format: "    体の動き %@: 前 %.0f・横 %.1f・後ろ %.1f pt", m.rawValue, g.forward, g.side, g.back))
        }
    }
}

/// くわえて運ぶ相手の後ろをついて行く方のガクガク（1 tick ごと）＝止まる⇄進む・速さと向きの変わり方・待つ⇄歩く・運ぶ猫との間。
/// ついて行き始めた tick は前の値が無いので数えない（`reset` で切る）。
struct TrailJerk {
    var ticks = 0
    /// 止まる⇄進むが入れ替わった回数（1 tick に 0.2pt 未満＝止まっている）。
    var stopGo = 0
    /// 待つ（構え・忍び足・立つ・座る）⇄足を運ぶ（歩く・速足・走る）が入れ替わった回数。
    var waitWalk = 0
    /// 速さ（画面の上・pt/秒）の 1 tick の変化：合計・`kick` を超えた回数（加速・ブレーキの上限より急＝ガクッ）。
    var speedJump: CGFloat = 0, speedKicks = 0
    /// 向き（床の上の角度）の 1 tick の変化：合計・最大・0.1 rad を超えた回数（そのうち歩きながら＝待つ間の向き直りでない）。
    var turn: CGFloat = 0, maxTurn: CGFloat = 0, turnKicks = 0, walkTurnKicks = 0
    /// 運ぶ猫との間（床の上・体の中心どうし）：合計・最小。
    var gapSum: CGFloat = 0, minGap = CGFloat.infinity, closeTicks = 0, closeMoving = 0
    /// ついて行く所の 1 tick の動き（画面の上・pt）：合計・最大（運ぶ猫の動きと比べる）。
    var spotStep: CGFloat = 0, maxSpotStep: CGFloat = 0, porterStep: CGFloat = 0
    private var last: (pos: CGPoint, v: CGFloat, yaw: CGFloat, moving: Bool, waiting: Bool?, spot: CGPoint?, porter: CGPoint)?
    static let kick: CGFloat = 30
    static let waits: Set<CatAction> = [.crouch, .stalk, .stand, .sit]
    static let walks: Set<CatAction> = [.walk, .trot, .run]
    mutating func reset() { last = nil }
    mutating func add(_ p: CatPose, spot: CGPoint?, porter: CGPoint, tilt: CGFloat, fps: Double) {
        let yaw = floorYaw(screenHeading: p.heading, tilt: tilt)
        let waiting: Bool? = Self.waits.contains(p.action) ? true : (Self.walks.contains(p.action) ? false : nil)
        defer { last = (p.position, last.map { p.position.distance(to: $0.pos) * CGFloat(fps) } ?? 0, yaw, last.map { p.position.distance(to: $0.pos) >= 0.2 } ?? false, waiting, spot, porter) }
        guard let l = last else { return }
        ticks += 1
        let step = p.position.distance(to: l.pos)
        let moving = step >= 0.2
        if moving != l.moving { stopGo += 1 }
        if let w = waiting, let lw = l.waiting, w != lw { waitWalk += 1 }
        let dv = abs(step * CGFloat(fps) - l.v)
        speedJump += dv
        if dv > Self.kick { speedKicks += 1 }
        let dy = abs(atan2(sin(yaw - l.yaw), cos(yaw - l.yaw)))
        turn += dy; maxTurn = max(maxTurn, dy)
        if dy > 0.1 { turnKicks += 1; if moving { walkTurnKicks += 1 } }
        if ProcessInfo.processInfo.environment["CATSIM_TRAIL"] != nil, dy > 0.1, moving {
            print(String(format: "    JERK tick %d action %@ dyaw %.3f step %.2f spot %.0f,%.0f pos %.0f,%.0f porter %.0f,%.0f", ticks, p.action.rawValue, dy, step, spot?.x ?? 0, spot?.y ?? 0, p.position.x, p.position.y, porter.x, porter.y))
        }
        let g = hypot(p.position.x - porter.x, (p.position.y - porter.y) / tilt)
        gapSum += g; minGap = min(minGap, g)
        if g < 70 { closeTicks += 1; if moving { closeMoving += 1 } }
        if ProcessInfo.processInfo.environment["CATSIM_TRAIL"] != nil, g < 70 {
            print(String(format: "    CLOSE tick %d action %@ gap %.0f step %.2f pos %.0f,%.0f porter %.0f,%.0f", ticks, p.action.rawValue, g, step, p.position.x, p.position.y, porter.x, porter.y))
        }
        if let s = spot, let ls = l.spot {
            spotStep += s.distance(to: ls); maxSpotStep = max(maxSpotStep, s.distance(to: ls))
        }
        porterStep += porter.distance(to: l.porter)
    }
    /// 10 秒あたりの回数。
    func per10(_ n: Int, fps: Double) -> Double { Double(n) * 10 * fps / Double(max(1, ticks)) }
    var meanGap: CGFloat { gapSum / CGFloat(max(1, ticks)) }
    func line(_ name: String, fps: Double) -> String {
        let n = CGFloat(max(1, ticks)), per10 = 10 * fps / Double(max(1, ticks))
        return String(format: "  %@：%d tick・10 秒あたり 止まる⇄進む %.1f 回・待つ⇄歩く %.1f 回・速さが 1 tick に %.0fpt/秒 より変わった %.1f 回（平均 %.1f）・"
                      + "向きが 1 tick に 0.1 rad より変わった %.1f 回（うち進みながら %.1f・平均 %.3f・最大 %.2f rad）・運ぶ猫との間 平均 %.0fpt 最小 %.0fpt（70pt 未満 %.1f%%・うち自分が進んでいた %.1f%%）・"
                      + "ついて行く所の動き 1 tick 平均 %.2fpt 最大 %.1fpt（運ぶ猫 %.2fpt）",
                      name, ticks, Double(stopGo) * per10, Double(waitWalk) * per10, Self.kick, Double(speedKicks) * per10, speedJump / n,
                      Double(turnKicks) * per10, Double(walkTurnKicks) * per10, turn / n, maxTurn, gapSum / n, minGap, Double(closeTicks) * 100 / Double(max(1, ticks)), Double(closeMoving) * 100 / Double(max(1, ticks)), spotStep / n, maxSpotStep, porterStep / n)
    }
}

/// 画面の上の体の形（ざっと）＝床の上の体（長さ・幅）を画面に写した四角と、それを高さ分持ち上げた四角を合わせた凸な形。
/// 2匹の形が penetration pt より深く重なったら「画面の上で体が重なった」（奥と手前は床で離れていても画面で重なる＝floorTilt）。
/// floor＝床の上の体の四角どうし（床の上の座標）＝重なったら 3D で体が入り込んでいる＝画面の上ではすり抜けて見える。
struct Silhouette {
    static let length: CGFloat = 95, width: CGFloat = 30, height: CGFloat = 45
    let hull: [CGPoint]
    init(_ p: CatPose, tilt: CGFloat, floor: Bool = false) {
        let yaw = floorYaw(screenHeading: p.heading, tilt: tilt)
        let d = CGVector(dx: cos(yaw), dy: sin(yaw)), n = CGVector(dx: -sin(yaw), dy: cos(yaw))
        var pts: [CGPoint] = []
        for a: CGFloat in [-0.5, 0.5] {
            for b: CGFloat in [-0.5, 0.5] {
                let fx = d.dx * a * Self.length + n.dx * b * Self.width, fy = d.dy * a * Self.length + n.dy * b * Self.width
                let q = floor ? CGPoint(x: p.position.x + fx, y: p.position.y / tilt + fy) : CGPoint(x: p.position.x + fx, y: p.position.y + fy * tilt)
                pts.append(q)
                pts.append(CGPoint(x: q.x, y: q.y + (floor ? 0 : Self.height)))
            }
        }
        // 凸包（単調連鎖）
        let s = pts.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        var lower: [CGPoint] = [], upper: [CGPoint] = []
        for q in s { while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], q) <= 0 { lower.removeLast() }; lower.append(q) }
        for q in s.reversed() { while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], q) <= 0 { upper.removeLast() }; upper.append(q) }
        hull = Array(lower.dropLast() + upper.dropLast())
    }
    /// 分離軸で、どの軸でも penetration より深く重なっているか。
    func overlaps(_ o: Silhouette, penetration: CGFloat = 4) -> Bool {
        for poly in [hull, o.hull] {
            for i in poly.indices {
                let a = poly[i], b = poly[(i + 1) % poly.count]
                let len = hypot(b.x - a.x, b.y - a.y)
                guard len > 1e-6 else { continue }
                let ax = CGVector(dx: -(b.y - a.y) / len, dy: (b.x - a.x) / len)
                let p1 = hull.map { $0.x * ax.dx + $0.y * ax.dy }, p2 = o.hull.map { $0.x * ax.dx + $0.y * ax.dy }
                if min(p1.max()!, p2.max()!) - max(p1.min()!, p2.min()!) <= penetration { return false }
            }
        }
        return true
    }
}

// MARK: - R. friend（子猫＋マンチカン）：2匹をまとめる役（CatFriends）

print("R. friend：2匹とも追い、止まったカーソルに触るのは1匹ずつ（横取り・譲るで替わる）・相手が動かしたカーソルを取り違えない・2匹が重ならない・並んで眺める")
do {
    // マンチカンの設定（アプリが tuned(for:) で入れる値に近く）＝走らない・前足が短い・足の運びは子猫の 0.8 倍の速さ。
    var munchkin = CatTuning()
    munchkin.runs = false
    munchkin.overshootChance = 0
    munchkin.windUpChance = 0
    munchkin.pawFollow -= 4.8
    munchkin.tapReach -= 4.8
    munchkin.tapZone = (munchkin.tapZone.lowerBound - 4.8)...(munchkin.tapZone.upperBound - 4.8)
    munchkin.pawFollowDown = 3.3
    munchkin.walkSpeed *= 0.8; munchkin.stalkSpeed *= 0.8; munchkin.followSpeed *= 0.8; munchkin.runSpeed *= 0.8
    // 兄弟の性格（アプリは friend の時だけ makeCats で入れる）
    munchkin.asYounger()
    var elder = kittenTuning
    elder.asElder()
    let tilt = CatTuning().floorTilt
    func floorGap(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, (a.y - b.y) / tilt) }

    var doubleWarps = 0, dropped = 0, mixUps = 0, offScreen = 0
    var bothChased = 0, drags = 0
    var stills = 0, sharedStills = 0, touchedStills = 0
    var touchers = [0, 0]
    var watchFar: CGFloat = 0, watchAway = 0, watchTicks = 0
    var leftWatch = 0
    var awayModes: [String: Int] = [:], closeModes: [String: Int] = [:]
    var close = 0.0, near = 0.0, total = 0.0, restClose = 0.0
    var minGap = CGFloat.infinity
    var maxStep: CGFloat = 0, userWarp = 0
    var steals = 0, yields = 0, gazes = 0, handStills = 0, unhanded = 0
    var stealTook = 0, yieldTook = 0, outAgain = 0, stealsByElder = 0, yieldsByElder = 0, stealMissed = 0, yieldMissed = 0
    var touchedTicks = [0, 0]
    var ignored = 0
    var elderStints = 0, yieldChances = 0
    // 譲る時にチョンと渡した回・渡した時のカーソルと弟の足元の間（床の上）の最大・渡されてから弟が触るまで（秒）・その間に弟が動いた距離
    var passes = 0, passFar: CGFloat = 0, passWaits: [Double] = [], passWalk: CGFloat = 0, passCut = 0
    var passFrom: (at: Double, place: CGPoint)?
    var carryWalkTicks = 0, carryBeside = 0, keenTicks = 0, lookAway = 0, carryAlong = 0, lookOff = 0
    var trailJerk = TrailJerk()
    // 追う間（どちらかが chase で進んでいた tick）：床の上で 45pt 未満・画面の上で体が重なった
    var chaseTicks = 0, chaseClose = 0, chaseScreen = 0, chaseBody = 0, chaseMin = CGFloat.infinity, dodges = 0
    for seed in UInt64(1)...30 {
        var g = SplitMix64(seed: seed &* 977)
        var f = CatFriends([CatBrain(start: CGPoint(x: 300, y: 300), now: 0, seed: seed, tuning: elder),
                            CatBrain(start: CGPoint(x: 460, y: 300), now: 0, seed: seed &+ 1000, tuning: munchkin)], seed: seed)
        // この止めの間に替わったか・替わって触る方（触ったら数える）・外れた方（もう触らないはず）
        var handed = false
        var taker: (cat: Int, steal: Bool, at: Double)?
        var outCat: Int?
        var holdSince: Double?
        var cursor = CGPoint(x: 700, y: 450)
        var t = 0.0
        var warpersThisStill = Set<Int>()
        var chasedThisDrag = Set<Int>()
        var lastWarpR: CGPoint?
        func tick(_ user: CGPoint?) {
            t += 1 / fps
            // （整数に切り捨てて同じ所＝動いていない tick は、ユーザーが動かしたに数えない）
            // （前の tick に猫が動かした先と同じ整数の所へ動かされた回は、OS からは見分けようがない＝D と同じく数えない）
            var moved = user.map { Run.quantize($0) != cursor } ?? false
            if moved, let w = lastWarpR, let u = user.map(Run.quantize),
               (w.x.rounded(.down)...w.x.rounded(.up)).contains(u.x), (w.y.rounded(.down)...w.y.rounded(.up)).contains(u.y) { moved = false }
            lastWarpR = nil
            if let user { cursor = Run.quantize(user) }
            let before = f.cats.map(\.lastUserMove)
            let watchingBefore = f.cats.indices.map { [.chase, .notice].contains(f.cats[$0].mode) }
            let (s0, y0, holder0, p0) = (f.steals, f.yields, f.holder, f.passes)
            let placesBefore = f.cats.map(\.pose.position)
            let out = f.step(now: t, pointer: cursor, screens: screens)
            let handedNow = f.steals > s0 || f.yields > y0
            if handedNow {
                handed = true
                taker = (f.holder ?? -1, f.steals > s0, t)
                outCat = holder0
                if f.steals > s0 { steals += 1; if f.holder == 0 { stealsByElder += 1 } }
                if f.yields > y0 { yields += 1; if holder0 == 0 { yieldsByElder += 1 } }
                passFrom = nil
                if f.passes > p0, let h = f.holder {
                    passes += 1
                    // （渡し終えた tick の warp は、まだこの後で cursor に入る）
                    let at = out.warp ?? cursor
                    passFar = max(passFar, floorGap(f.cats[h].pose.position, at))
                    passFrom = (t, f.cats[h].pose.position)
                    if ProcessInfo.processInfo.environment["CATSIM_PASS"] != nil {
                        print(String(format: "    渡した seed %d t=%.2f 弟の足元からカーソルまで %.0fpt・兄から弟 %.0fpt", Int(seed), t,
                                     floorGap(f.cats[h].pose.position, at), floorGap(f.cats[0].pose.position, f.cats[1].pose.position)))
                    }
                }
            }
            if let h = f.holder { touchedTicks[h] += 1 }
            if let w = ProcessInfo.processInfo.environment["CATSIM_WATCH"]?.split(separator: ","), seed == UInt64(w[0])!, t >= Double(w[1])!, t <= Double(w[2])!, Int(t * fps) % 6 == 0 {
                print(String(format: "      watch t=%.2f 兄 %@/%@ (%.0f,%.0f) 弟 %@/%@ (%.0f,%.0f) cursor (%.0f,%.0f) holder %@ 間 %.0f 弟 recv %@ yields %d may %d gaze %@", t, f.cats[0].mode.rawValue, f.cats[0].pose.action.rawValue, f.cats[0].pose.position.x, f.cats[0].pose.position.y,
                             f.cats[1].mode.rawValue, f.cats[1].pose.action.rawValue, f.cats[1].pose.position.x, f.cats[1].pose.position.y, cursor.x, cursor.y, "\(f.holder.map(String.init) ?? "-")", floorGap(f.cats[0].pose.position, f.cats[1].pose.position), f.cats[1].share.receiveAt == nil ? "-" : "○", f.cats[1].share.yields ? 1 : 0, f.cats[1].share.mayTouch ? 1 : 0, f.cats[1].share.gazeAt == nil ? "-" : "○"))
            }
            // くわえて運んでいる間、もう1匹が運ぶ猫の横（〜前）に並んでいる（後ろをついて行かずに並走）
            if let h = f.holder, f.cats[h].carryWalking, let spot = f.cats[1 - h].share.trail {
                trailJerk.add(f.cats[1 - h].pose, spot: spot, porter: f.cats[h].pose.position, tilt: tilt, fps: fps)
            } else {
                trailJerk.reset()
            }
            if let h = f.holder, f.cats[h].carryWalking {
                carryWalkTicks += 1
                let c = f.cats[h].pose, y = f.cats[1 - h].pose.position
                let yaw = floorYaw(screenHeading: c.heading, tilt: tilt)
                let rx = y.x - c.position.x, ry = (y.y - c.position.y) / tilt
                if hypot(rx, ry) < 250, rx * cos(yaw) + ry * sin(yaw) > -0.5 * CatTuning().friendGap {
                    carryBeside += 1
                    // 並走＝横にいて、自分も一緒に進んでいる（待っている横を運ぶ猫が通り過ぎるのは数えない）
                    if placesBefore[1 - h].distance(to: y) > 0.5 { carryAlong += 1 }
                }
                // ついて行く方の顔：カーソルが体の向きから 1.1 rad（描く側が頭を回せるいっぱい）より横にある間は、顔がカーソルへ向かない
                let wp = f.cats[1 - h].pose
                if wp.keenLook {
                    keenTicks += 1
                    // 見る先＝くわえられたカーソル（口の高さ）の真下の床（描く側は見る先を床の点として頭を回す）
                    let mouthFloor = CGPoint(x: cursor.x, y: cursor.y - f.cats[h].tuning.carryTip.up)
                    if (wp.lookAt.map { $0.distance(to: mouthFloor) } ?? .infinity) > 1 { lookOff += 1 }
                    let to = atan2((mouthFloor.y - wp.position.y) / tilt, mouthFloor.x - wp.position.x)
                    let off = to - floorYaw(screenHeading: wp.heading, tilt: tilt)
                    if abs(atan2(sin(off), cos(off))) > 1.1 {
                        lookAway += 1
                        if ProcessInfo.processInfo.environment["CATSIM_TRAIL"] != nil {
                            let ahead = rx * cos(yaw) + ry * sin(yaw)
                            print(String(format: "    顔が向かない seed %d t=%.2f action=%@ ずれ %.2f rad 運ぶ猫から前 %.0f 横 %.0f・カーソルまで %.0f", Int(seed), t, wp.action.rawValue,
                                         abs(atan2(sin(off), cos(off))), ahead, rx * sin(yaw) - ry * cos(yaw), floorGap(wp.position, cursor)))
                        }
                    }
                }
            }
            // 替わってから 5 秒たっても新しい方が触っていない（その前にカーソルが動いた回は数えない＝finishStill で捨てる）
            if let tk = taker, t - tk.at > 5 {
                if tk.steal { stealMissed += 1 } else { yieldMissed += 1 }
                if ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil {
                    print("    R 替わって触らない seed \(seed) t=\(t) steal=\(tk.steal) taker=\(tk.cat) modes=\(f.cats.map(\.mode.rawValue)) actions=\(f.cats.map(\.pose.action.rawValue)) holder=\(String(describing: f.holder)) cursor=\(cursor) taker@=\(f.cats[tk.cat].pose.position)")
                }
                taker = nil
            }
            let raw = out.cats.indices.filter { out.cats[$0].warp != nil }
            if raw.count > 1 { doubleWarps += 1 }
            if raw.count > (out.warp == nil ? 0 : 1) { dropped += 1 }
            // ユーザーが動かしていない tick に、どちらかが「ユーザーが動かした」と取ったら取り違え。
            if !moved { for i in f.cats.indices where f.cats[i].lastUserMove != before[i] { mixUps += 1 } }
            for o in out.cats where !screens.contains(where: { $0.insetBy(dx: -12, dy: -12).contains(o.pose.position) }) { offScreen += 1 }
            for (i, o) in out.cats.enumerated() where [.notice, .chase, .startle].contains(o.mode) { chasedThisDrag.insert(i) }
            if let w = out.warp, let who = out.warper {
                if moved {
                    userWarp += 1
                    if ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil {
                        print("    R 違反 seed \(seed) t=\(t) warper=\(who) mode=\(out.cats[who].mode) user=\(String(describing: user)) cursor=\(cursor) warp=\(w) lastWarp=\(String(describing: lastWarpR))")
                    }
                }
                maxStep = max(maxStep, w.distance(to: cursor))
                warpersThisStill.insert(who)
                if let tk = taker, tk.cat == who {
                    if tk.steal { stealTook += 1 } else { yieldTook += 1 }
                    if let pf = passFrom {
                        passWaits.append(t - pf.at)
                        passWalk = max(passWalk, f.cats[who].pose.position.distance(to: pf.place))
                        passFrom = nil
                    }
                    taker = nil
                }
                // （替わった tick の warp は、外れる前の方のもの＝替わるのは次の tick から）
                if who == outCat && !handedNow {
                    outAgain += 1
                    if ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil {
                        print("    R また触った seed \(seed) t=\(t) who=\(who) mode=\(out.cats[who].mode) holder=\(String(describing: f.holder)) other=\(f.cats[1 - who].mode)")
                    }
                }
                cursor = Run.quantize(w)
                lastWarpR = w
            }
            // 見ている方：相手が触っている間、そばにいて（床の上で friendWatch＋60 以内）、どこかへ行かない。
            for w in 0..<2 where watchingBefore[w] && f.holder == 1 - w && [.wander, .bored, .sleep].contains(f.cats[w].mode) { leftWatch += 1 }
            // 相手が触り始めて少したっても（気づくまでの間）、散歩・飽きたのまま＝カーソルに興味が無い（あってはいけない）
            if let h = f.holder {
                if holdSince == nil { holdSince = t }
                if t - holdSince! > 0.3, [.wander, .bored].contains(f.cats[1 - h].mode) { ignored += 1 }
            } else { holdSince = nil }
            if let h = f.holder {
                let w = 1 - h
                watchTicks += 1
                let d = floorGap(f.cats[w].pose.position, cursor)
                watchFar = max(watchFar, d)
                if [.wander, .bored, .sleep].contains(f.cats[w].mode) {
                    watchAway += 1
                    awayModes["\(f.cats[w].mode.rawValue)←\(f.cats[h].mode.rawValue)", default: 0] += 1
                }
            }
            let a = f.cats[0].pose.position, b = f.cats[1].pose.position
            let d = floorGap(a, b)
            if let w = ProcessInfo.processInfo.environment["CATSIM_DODGE"]?.split(separator: ","), seed == UInt64(w[0])!, t >= Double(w[1])!, t <= Double(w[2])! {
                func pt(_ p: CGPoint?) -> String { p.map { String(format: "(%.0f,%.0f)", $0.x, $0.y) } ?? "-" }
                print(String(format: "      dodge t=%.3f 間 %.0f 兄 %@/%@ %@ h%.2f 行 %@ よけ %@ ｜ 弟 %@/%@ %@ h%.2f 行 %@ よけ %@ cursor %@", t, d,
                             f.cats[0].mode.rawValue, f.cats[0].pose.action.rawValue, pt(a), f.cats[0].pose.heading, pt(f.cats[0].chaseGoal), pt(f.cats[0].share.dodge),
                             f.cats[1].mode.rawValue, f.cats[1].pose.action.rawValue, pt(b), f.cats[1].pose.heading, pt(f.cats[1].chaseGoal), pt(f.cats[1].share.dodge), pt(cursor)))
            }
            if f.cats.indices.contains(where: { f.cats[$0].mode == .chase && f.cats[$0].pose.position.distance(to: placesBefore[$0]) > 0.2 }) {
                chaseTicks += 1
                chaseMin = min(chaseMin, d)
                let screenHit = Silhouette(f.cats[0].pose, tilt: tilt).overlaps(Silhouette(f.cats[1].pose, tilt: tilt))
                let bodyHit = Silhouette(f.cats[0].pose, tilt: tilt, floor: true).overlaps(Silhouette(f.cats[1].pose, tilt: tilt, floor: true), penetration: 0)
                if d < 45 { chaseClose += 1 }
                if screenHit { chaseScreen += 1 }
                if bodyHit { chaseBody += 1 }
                if ProcessInfo.processInfo.environment["CATSIM_PASSBY"] != nil, d < 45 || bodyHit {
                    print(String(format: "    すれ違い seed %d t=%.2f 間 %.0f 体 %@ よける %d%d 兄 %@/%@ (%.0f,%.0f) 弟 %@/%@ (%.0f,%.0f) cursor (%.0f,%.0f) holder %@", Int(seed), t, d, bodyHit ? "重" : "-", f.dodging(0) ? 1 : 0, f.dodging(1) ? 1 : 0,
                                 f.cats[0].mode.rawValue, f.cats[0].pose.action.rawValue, a.x, a.y, f.cats[1].mode.rawValue, f.cats[1].pose.action.rawValue, b.x, b.y, cursor.x, cursor.y, "\(f.holder.map(String.init) ?? "-")"))
                }
            }
            minGap = min(minGap, d)
            total += 1
            if d < 45 { close += 1 }
            if d < CatTuning().friendGap * 0.8 { near += 1 }
            // 2匹とも止まって構え・座り・寝ている間に重なっている（通りすがりでなく）
            let resting: Set<CatAction> = [.crouch, .sit, .stand, .sleep, .sleepFlat, .sleepProne, .groom, .yawn, .knead]
            if d < 45, resting.contains(f.cats[0].pose.action), resting.contains(f.cats[1].pose.action) {
                restClose += 1
                if ProcessInfo.processInfo.environment["CATSIM_CLOSE"] != nil {
                    print("    重なり seed \(seed) t=\(t) gazing=\(f.gazing) a=\(a) b=\(b) cursor=\(cursor) modes=\(f.cats.map(\.mode.rawValue)) actions=\(f.cats.map(\.pose.action.rawValue))")
                }
                closeModes["\(f.cats[0].mode.rawValue)/\(f.cats[0].pose.action.rawValue) \(f.cats[1].mode.rawValue)/\(f.cats[1].pose.action.rawValue)", default: 0] += 1
            }
        }
        func finishStill() {
            stills += 1
            if !warpersThisStill.isEmpty { touchedStills += 1 }
            if warpersThisStill.count > 1 { sharedStills += 1; if !handed { unhanded += 1 } }
            if handed { handStills += 1 }
            for w in warpersThisStill { touchers[w] += 1 }
            warpersThisStill = []
            handed = false
            taker = nil
            outCat = nil
            // （渡された弟が触る前に、ユーザーがカーソルを動かした）
            if passFrom != nil { passCut += 1 }
            passFrom = nil
        }
        while t < 300 {
            let roll = Double.random(in: 0..<1, using: &g)
            if roll < 0.4 {
                finishStill()
                let sc = screens[0]
                let to = CGPoint(x: CGFloat.random(in: sc.minX + 80...sc.maxX - 80, using: &g),
                                 y: CGFloat.random(in: sc.minY + 80...sc.maxY - 80, using: &g))
                let from = cursor
                let n = Int(Double.random(in: 0.5...2, using: &g) * fps)
                chasedThisDrag = []
                for i in 1...n { tick(from.lerp(to, CGFloat(i) / CGFloat(n))) }
                for _ in 0..<Int(1.5 * fps) { tick(nil) }
                drags += 1
                if chasedThisDrag.count == 2 { bothChased += 1 }
            } else {
                let n = Int(Double.random(in: 2...(roll < 0.95 ? 25 : 200), using: &g) * fps)
                for _ in 0..<n { tick(nil) }
            }
        }
        finishStill()
        gazes += f.gazes
        dodges += f.dodges
        elderStints += f.elderStints
        yieldChances += f.yieldChances
    }
    print(String(format: "  くわえて運ぶ間（%d tick）にもう1匹が横（〜前）に並んだ %.0f%%（並んで一緒に進んだ %.0f%%）・ついて行く間にカーソルが顔を向けられる所（体の向きから 1.1 rad）より横 %.1f%%",
                 carryWalkTicks, Double(carryBeside) / Double(max(1, carryWalkTicks)) * 100, Double(carryAlong) / Double(max(1, carryWalkTicks)) * 100, Double(lookAway) / Double(max(1, keenTicks)) * 100))
    print(trailJerk.line("ついて行く方（いろいろな場面）", fps: fps))
    // 直す前（運ぶ猫の向きにくっつけた所へ毎回着いて止まる）＝止まる⇄進む 24.0・速さが急に変わる 17.8・向きが急に変わる 49.1 回/10秒・間 平均 122pt
    check(trailJerk.per10(trailJerk.stopGo, fps: fps) < 6 && trailJerk.per10(trailJerk.speedKicks, fps: fps) < 2
          && trailJerk.per10(trailJerk.turnKicks, fps: fps) < 25 && trailJerk.meanGap > 135 && trailJerk.closeMoving == 0,
          "くわえて運ぶ相手について行く方は、止まる⇄進むを繰り返さず、離れてついて行く")
    check(lookOff == 0, "ついて行く方は、くわえられたカーソルの真下の床を見る（カーソルのままだと奥を見て、約2割は運ぶ猫と反対を向いた・\(lookOff) tick）")
    check(carryWalkTicks > 1000 && carryAlong * 100 <= carryWalkTicks * 10 && lookAway * 100 <= keenTicks * 8,
          "くわえて運ぶ間、もう1匹は横に並ばずに後ろをついて行き、顔をカーソルへ向けられる")
    print("  兄が触った一続き \(elderStints) 回・そのうち弟がそばに来た \(yieldChances) 回・譲った \(yields) 回")
    let passWaitMean = passWaits.reduce(0, +) / Double(max(1, passWaits.count))
    print(String(format: "  譲る時にチョンと渡した %d 回（譲った %d 回のうち・残りは渡せない向き）・渡したカーソルは弟の足元から最大 %.0fpt（前足で追える所 %.0fpt）・弟が触るまで 平均 %.2f 秒（最大 %.2f）・その間に弟が動いた 最大 %.0fpt（触る前に動かされた %d 回）",
                 passes, yields, passFar, munchkin.pawFollow, passWaitMean, passWaits.max() ?? 0, passWalk, passCut))
    print(String(format: "  止めた %d 回中 触った %d 回（子猫 %d・マンチカン %d）・2匹とも触った %d 回（替わった止め %d 回）／動かした %d 回中 2匹とも追った %d 回",
                 stills, touchedStills, touchers[0], touchers[1], sharedStills, handStills, drags, bothChased))
    print(String(format: "  横取り %d 回（兄が %d・取ってから触った %d・触らなかった %d）・譲る %d 回（兄が %d・譲られて触った %d・触らなかった %d）・外れた方がまた触った %d 回・並んで眺めた %d 回",
                 steals, stealsByElder, stealTook, stealMissed, yields, yieldsByElder, yieldTook, yieldMissed, outAgain, gazes))
    print(String(format: "  触っていた時間：子猫 %.0f%%・マンチカン %.0f%%",
                 Double(touchedTicks[0]) / Double(max(1, touchedTicks[0] + touchedTicks[1])) * 100,
                 Double(touchedTicks[1]) / Double(max(1, touchedTicks[0] + touchedTicks[1])) * 100))
    print(String(format: "  2匹の足元の間（床の上）：最小 %.0fpt・45pt 未満 %.2f%%（止まって重なった %.2f%%）・%.0fpt 未満 %.1f%% の時間",
                 minGap, close / total * 100, restClose / total * 100, CatTuning().friendGap * 0.8, near / total * 100))
    print(String(format: "  追う間（どちらかが追って進んでいた %d tick）に2匹が床の上で 45pt 未満 %d tick（%.2f%%）・床の上で体が入り込んだ（すり抜けて見える）%d tick（%.2f%%）・画面の上で体が重なった（手前・奥に重なって見えるのも）%d tick（%.2f%%）・最小 %.0fpt・回り込んだ %d 回",
                 chaseTicks, chaseClose, Double(chaseClose) * 100 / Double(max(1, chaseTicks)), chaseBody, Double(chaseBody) * 100 / Double(max(1, chaseTicks)),
                 chaseScreen, Double(chaseScreen) * 100 / Double(max(1, chaseTicks)), chaseMin, dodges))
    print(String(format: "  見ている方（相手が触っている間）：カーソルから最大 %.0fpt・散歩・飽きた・寝ている %d/%d tick（その前から飽きていて気づかなかった回を含む）", watchFar, watchAway, watchTicks))
    if ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil { print("    見ている方の状態（触っている方）: \(awayModes.sorted { $0.value > $1.value })")
        print("    止まって重なった時の状態: \(closeModes.sorted { $0.value > $1.value })")
    }
    check(doubleWarps == 0 && dropped == 0, "同じ tick に2匹がカーソルを動かさない（\(doubleWarps) tick・捨てた warp \(dropped)）")
    check(unhanded == 0, "止まったカーソルに触るのは1匹だけ＝2匹とも触るのは横取り・譲るで替わった時だけ（替わらずに2匹とも触った \(unhanded) 回）")
    check(touchers[0] > 0 && Double(touchers[1]) >= Double(touchedStills) * 0.25,
          "どちらの猫も触る・弟もちゃんと触る（子猫 \(touchers[0])・マンチカン \(touchers[1])／触った止め \(touchedStills) の 25% 以上）")
    check(steals >= 5 && stealsByElder == steals && stealMissed == 0,
          "兄がときどき横取りする（\(steals) 回・兄が \(stealsByElder)）・取った兄がそのままチョンチョンする（取って 5 秒触らなかった \(stealMissed)）")
    check(yields >= 5 && yieldsByElder == yields && yieldMissed == 0,
          "兄がときどき譲る（\(yields) 回・兄が \(yieldsByElder)）・譲られた弟がチョンチョンする（譲られて 5 秒触らなかった \(yieldMissed)）")
    check(passes * 2 >= yields && passFar <= munchkin.pawFollow && passWaits.count + passCut == passes && passWaitMean < 1.2,
          "譲る時は、弟の方へチョンと渡す（\(passes)/\(yields) 回）・渡したカーソルは弟の前足の届く所・弟がそのまま触る")
    check(outAgain == 0, "取られた・譲った方は、そのカーソルにはもう触らずにそばで見る（また触った \(outAgain) 回）")
    check(mixUps == 0, "相手が動かしたカーソルを「ユーザーが動かした」と取り違えない（\(mixUps) 回）")
    check(userWarp == 0 && maxStep <= CatTuning().warpStep + 0.01, "ユーザーが動かした tick に動かさない（\(userWarp)）・1 tick の移動量が上限以内（最大 \(maxStep)pt）")
    check(Double(bothChased) >= Double(drags) * 0.9, "動かしたら2匹とも追う（\(bothChased)/\(drags)）")
    // 直す前（追う道が相手をよけていない）＝45pt 未満 8.80%・体が入り込んだ 18.28%・画面の上で重なった 59.03%
    check(chaseClose * 1000 <= chaseTicks * 15 && chaseBody * 1000 <= chaseTicks * 45,
          String(format: "追う途中ですれ違う相手を、すり抜けずによけて通る（45pt 未満 %.2f%%・体が入り込んだ %.2f%%）",
                 Double(chaseClose) * 100 / Double(max(1, chaseTicks)), Double(chaseBody) * 100 / Double(max(1, chaseTicks))))
    check(restClose == 0, String(format: "止まっている2匹が重ならない（%.2f%% の時間）", restClose / total * 100))
    check(leftWatch == 0, "相手が触っている間、追ってきた方は飽きて離れていかない（そばで見る・離れた \(leftWatch) 回）")
    check(ignored == 0, "相手が触っている間（カーソルは端でない）、もう1匹は散歩・飽きたのままでいない＝気づいて見に来る（\(ignored) tick）")
    check(offScreen == 0, "猫が画面外に出ない（\(offScreen) tick）")

    // 1匹（kiddy）も CatFriends を通す＝頭脳をそのまま回すのと同じ（1匹の時の振る舞いを変えない）。
    var same = true
    for seed in UInt64(1)...6 {
        var g = SplitMix64(seed: seed &* 31)
        var one = CatFriends([CatBrain(start: CGPoint(x: 200, y: 200), now: 0, seed: seed, tuning: seed % 2 == 1 ? kittenTuning : CatTuning())])
        var r = Run(seed: seed, cursor: CGPoint(x: 800, y: 400), cat: CGPoint(x: 200, y: 200), tuning: seed % 2 == 1 ? kittenTuning : CatTuning())
        var c1 = CGPoint(x: 800, y: 400)
        var t = 0.0
        while t < 120 && same {
            let roll = Double.random(in: 0..<1, using: &g)
            var plan: [CGPoint?] = []
            if roll < 0.35 {
                let to = CGPoint(x: CGFloat.random(in: 50...1390, using: &g), y: CGFloat.random(in: 50...850, using: &g))
                let n = Int(Double.random(in: 0.1...1.5, using: &g) * fps)
                plan = (1...n).map { c1.lerp(to, CGFloat($0) / CGFloat(n)) }
            } else {
                plan = Array(repeating: nil, count: Int(Double.random(in: 0.5...15, using: &g) * fps))
            }
            for u in plan {
                t += 1 / fps
                if let u { c1 = Run.quantize(u) }
                let o = one.step(now: t, pointer: c1, screens: screens)
                r.tick(user: u)
                if let w = o.warp { c1 = Run.quantize(w) }
                if o.cats[0].pose.position != r.brain.pose.position || o.cats[0].mode != r.brain.mode || c1 != r.cursor { same = false; break }
            }
        }
    }
    check(same, "1匹の CatFriends は、頭脳をそのまま回すのと同じ動き")

    // 片方だけ先に寝ていて、カーソルを少しだけ動かした（起きている方だけ気づく）＝起きている方が触り始めたら、寝ている方も起きて見に来る。
    var sleptThrough = 0, wakeTrials = 0
    for seed in UInt64(1)...10 {
        var early = elder
        early.sleepAfter = 20
        var late = munchkin
        late.sleepAfter = 1000
        var f = CatFriends([CatBrain(start: CGPoint(x: 400, y: 380), now: 0, seed: seed, tuning: early),
                            CatBrain(start: CGPoint(x: 700, y: 380), now: 0, seed: seed &+ 1000, tuning: late)], seed: seed)
        var cursor = CGPoint(x: 900, y: 450)
        var t = 0.0
        func tick(_ user: CGPoint?) {
            t += 1 / fps
            if let user { cursor = Run.quantize(user) }
            if let w = f.step(now: t, pointer: cursor, screens: screens).warp { cursor = Run.quantize(w) }
        }
        while t < 60 && !(f.cats[0].mode == .sleep && f.cats[0].pose.action.posture == .lying) { tick(nil) }
        // 少しだけ動かす（寝ている方が起きる強さより小さく・起きている方が気づく強さより大きく）
        let from = cursor
        for k in 1...6 { tick(CGPoint(x: from.x + CGFloat(k) * 6, y: from.y)) }
        var touched = false, woke = false
        for _ in 0..<Int(12 * fps) {
            tick(nil)
            if f.holder == 1 { touched = true }
            if touched && f.cats[0].mode != .sleep { woke = true }
        }
        if touched { wakeTrials += 1; if !woke { sleptThrough += 1 } }
    }
    print("  片方だけ寝ている所で少し動かした：起きている方が触った \(wakeTrials) 回・寝ている方が寝たまま \(sleptThrough) 回")
    check(wakeTrials >= 5 && sleptThrough == 0, "片方が触り始めたら、寝ていた方も起きて見に来る（\(wakeTrials) 回中 寝たまま \(sleptThrough)）")

    // 兄がくわえて小走り（速足）で運ぶ＝弟も頑張って速足でついてくる。
    // 兄は必ずくわえて小走りで運ぶ設定・比べる元＝弟が急がない（速足の速さをふだんの歩きの速さにした）時。
    func carryFollow(_ younger: CatTuning, trot: Bool = true) -> (runs: Int, far: CGFloat, atDrop: [CGFloat], fast: Int, ticks: Int, ran: Int, settled: Int,
                                                                 walkTicks: Int, beside: Int, jerk: TrailJerk) {
        var porter = elder
        porter.carryChance = 1
        porter.carryTrotChance = trot ? 1 : 0
        porter.carryRest = 0
        var runs = 0, far: CGFloat = 0, atDrop: [CGFloat] = [], fast = 0, ticks = 0, ran = 0, settled = 0
        var walkTicks = 0, beside = 0
        var jerk = TrailJerk()
        for seed in UInt64(1)...30 {
            jerk.reset()
            var f = CatFriends([CatBrain(start: CGPoint(x: 560, y: 400), now: 0, seed: seed, tuning: porter),
                                CatBrain(start: CGPoint(x: 380, y: 380), now: 0, seed: seed &+ 1000, tuning: younger)], seed: seed)
            var cursor = CGPoint(x: 640, y: 450)
            var t = 0.0
            var trotting = false, done = 0
            func tick(_ user: CGPoint?) {
                t += 1 / fps
                if let user { cursor = Run.quantize(user) }
                let before = f.cats[1].pose.position
                if let w = f.step(now: t, pointer: cursor, screens: screens).warp { cursor = Run.quantize(w) }
                // 並走＝運んでいる兄の後ろでなく、横（〜前）にいる（床の上で兄から 250pt 以内）。
                if f.holder == 0 && f.cats[0].carryWalking, let spot = f.cats[1].share.trail {
                    jerk.add(f.cats[1].pose, spot: spot, porter: f.cats[0].pose.position, tilt: tilt, fps: fps)
                } else {
                    jerk.reset()
                }
                if f.holder == 0 && f.cats[0].carryWalking {
                    walkTicks += 1
                    let c = f.cats[0].pose, y = f.cats[1].pose.position
                    let yaw = floorYaw(screenHeading: c.heading, tilt: tilt)
                    let rx = y.x - c.position.x, ry = (y.y - c.position.y) / tilt
                    if hypot(rx, ry) < 250, rx * cos(yaw) + ry * sin(yaw) > -0.5 * CatTuning().friendGap { beside += 1 }
                }
                let now = f.holder == 0 && (trot ? f.cats[0].carryTrotting : f.cats[0].carryWalking)
                if now {
                    if !trotting { runs += 1 }
                    ticks += 1
                    let d = floorGap(f.cats[1].pose.position, cursor)
                    far = max(far, d)
                    let v = before.distance(to: f.cats[1].pose.position) * CGFloat(fps)
                    if v > younger.walkSpeed * 1.05 { fast += 1 }
                    if f.cats[1].pose.action == .run { ran += 1 }
                    if [.crouch, .sit, .stand].contains(f.cats[1].pose.action) { settled += 1 }
                } else if trotting {
                    atDrop.append(floorGap(f.cats[1].pose.position, cursor))
                    done += 1
                }
                trotting = now
            }
            // 少し動かして止める→兄がくわえて運ぶ（2回まで見る）
            for k in 1...20 { tick(CGPoint(x: 640 + CGFloat(k) * 2, y: 450)) }
            while t < 40 && done < 2 { tick(nil) }
        }
        return (runs, far, atDrop, fast, ticks, ran, settled, walkTicks, beside, jerk)
    }
    let hurried = carryFollow(munchkin)
    var lazy = munchkin
    lazy.runSpeed = lazy.walkSpeed
    let unhurried = carryFollow(lazy)
    let walking = carryFollow(munchkin, trot: false)
    print(String(format: "  運ぶ間に弟が兄の横（〜前）に並んだ：小走り %.0f%%・歩き %.0f%% の時間",
                 Double(hurried.beside) / Double(max(1, hurried.walkTicks)) * 100, Double(walking.beside) / Double(max(1, walking.walkTicks)) * 100))
    print(hurried.jerk.line("兄が小走りで運ぶのに弟がついて行く", fps: fps))
    print(walking.jerk.line("兄が歩いて運ぶのに弟がついて行く", fps: fps))
    // 直す前＝歩いて運ぶ兄について行く弟が 止まる⇄進む 40.8 回/10秒（着いて止まる→離されて歩くの繰り返し）・間 平均 127pt
    check(walking.jerk.per10(walking.jerk.stopGo, fps: fps) < 4 && hurried.jerk.per10(hurried.jerk.stopGo, fps: fps) < 4
          && walking.jerk.meanGap > 155 && hurried.jerk.meanGap > 155,
          "兄が歩いて・小走りで運ぶ時、弟は兄の速さに合わせて歩き続け、間を空けてついて行く")
    func mean(_ v: [CGFloat]) -> CGFloat { v.reduce(0, +) / CGFloat(max(1, v.count)) }
    print(String(format: "  兄がくわえて小走りで運ぶ：%d 回・弟とカーソル（床の上）最大 %.0fpt・放した時 平均 %.0fpt 最大 %.0fpt・弟が歩きより速かった %.0f%%・止まって見ていた %d tick・走った %d tick"
                 + "（急がない時：最大 %.0fpt・放した時 平均 %.0fpt 最大 %.0fpt）",
                 hurried.runs, hurried.far, mean(hurried.atDrop), hurried.atDrop.max() ?? 0, Double(hurried.fast) / Double(max(1, hurried.ticks)) * 100,
                 hurried.settled, hurried.ran, unhurried.far, mean(unhurried.atDrop), unhurried.atDrop.max() ?? 0))
    check(hurried.runs >= 10 && hurried.ran == 0 && hurried.fast * 3 >= hurried.ticks && mean(hurried.atDrop) + 30 < mean(unhurried.atDrop),
          "兄がくわえて小走りで運ぶと、弟も速足で頑張ってついてくる（走らない・急がない時より離されない）")

    // 並んで眺める：止まったカーソルの後、ぐるっと動かし続ける＝ときどき2匹並んで座って眺める（追わない）・止めたら追い始める。
    var gazeRuns = 0, gazeSat = 0, gazeElderMoved: CGFloat = 0, gazeStuck = 0, gazeWarps = 0, gazeApart: CGFloat = 0
    for seed in UInt64(1)...20 {
        var g = SplitMix64(seed: seed &* 4049)
        var f = CatFriends([CatBrain(start: CGPoint(x: 400, y: 380), now: 0, seed: seed, tuning: elder),
                            CatBrain(start: CGPoint(x: 540, y: 380), now: 0, seed: seed &+ 1000, tuning: munchkin)], seed: seed &+ 7)
        var cursor = CGPoint(x: 640, y: 450)
        var t = 0.0
        func tick(_ user: CGPoint?) {
            t += 1 / fps
            if let user { cursor = Run.quantize(user) }
            let wasGazing = f.gazing
            let elderAt = f.cats[0].pose.position
            let out = f.step(now: t, pointer: cursor, screens: screens)
            if let w = out.warp { cursor = Run.quantize(w); if f.gazing { gazeWarps += 1 } }
            if f.gazing && !wasGazing { gazeRuns += 1 }
            if !f.gazing && wasGazing, ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil {
                print("    R 眺め終わり seed \(seed) t=\(t) modes=\(f.cats.map(\.mode.rawValue)) actions=\(f.cats.map(\.pose.action.rawValue)) holder=\(String(describing: f.holder)) cursor=\(cursor) elder=\(f.cats[0].pose.position)")
            }
            if f.gazing && wasGazing { gazeElderMoved = max(gazeElderMoved, elderAt.distance(to: f.cats[0].pose.position)) }
        }
        while t < 150 {
            for _ in 0..<Int(Double.random(in: 2.5...5, using: &g) * fps) { tick(nil) }
            // 今の所から、ゆらゆら行ったり来たり動かし続ける（4〜7 秒・画面の内側）
            let from = cursor
            let w1 = CGFloat.random(in: 1.2...1.8, using: &g), w2 = CGFloat.random(in: 0.9...1.5, using: &g)
            let n = Int(Double.random(in: 4...7, using: &g) * fps)
            func path(_ k: Int) -> CGPoint {
                let u = CGFloat(k) / CGFloat(fps)
                let r = screens[0].insetBy(dx: 40, dy: 40)
                return CGPoint(x: min(max(from.x + 200 * sin(w1 * u), r.minX), r.maxX), y: min(max(from.y + 120 * sin(w2 * u), r.minY), r.maxY))
            }
            var sat = false
            for k in 1...n {
                tick(path(k))
                if k == 1, ProcessInfo.processInfo.environment["CATSIM_GAZE"] != nil {
                    let a = f.cats[0].pose.position, b = f.cats[1].pose.position
                    print("    動き出し modes=\(f.cats.map(\.mode.rawValue)) actions=\(f.cats.map(\.pose.action.rawValue)) holder=\(String(describing: f.holder)) gap=\(Int(hypot(a.x - b.x, (a.y - b.y) / tilt)))")
                }
                if f.gazing, f.cats.allSatisfy({ $0.pose.action == .sit }) {
                    let a = f.cats[0].pose.position, b = f.cats[1].pose.position
                    let d = hypot(a.x - b.x, (a.y - b.y) / tilt)
                    if !sat { gazeSat += 1; sat = true }
                    gazeApart = max(gazeApart, d)
                }
            }
            // 止めて 1.5 秒たっても眺めたままなら、おかしい（止まったカーソルへ寄って行くはず）
            for _ in 0..<Int(1.5 * fps) { tick(nil) }
            if f.gazing { gazeStuck += 1 }
        }
    }
    print(String(format: "  並んで眺める場面：眺めた %d 回・2匹並んで座った %d 回（2匹の間 最大 %.0fpt）・眺める間に兄が動いた 1 tick 最大 %.1fpt・止めても眺めたまま %d 回",
                 gazeRuns, gazeSat, gazeApart, gazeElderMoved, gazeStuck))
    check(gazeSat >= 5 && gazeApart <= 160, "カーソルが動いている間に、ときどき2匹並んで座って眺める（\(gazeSat) 回・2匹の間 最大 \(Int(gazeApart))pt）")
    check(gazeElderMoved < 0.01 && gazeWarps == 0 && gazeStuck == 0,
          "眺める間は追わない（兄は動かない・\(gazeElderMoved)pt）・カーソルに触らない（\(gazeWarps)）・止めたら眺めるのをやめる（\(gazeStuck)）")

    // ウィンドウの上の縁から2匹で覗く：小さいウィンドウの中でカーソルを動かす＝2匹とも縁へ行き、手前を向いて並んで、
    // 2匹が追っているカーソルを上から縁をまたいでウィンドウへ入れた時だけ＝前足の先を縁の線に乗せて止まる・動かしている間は体を回さず目で追う・触らない／
    // 止めても縁に居続ける（チョンに来ない）・外へ出したら降りて追う・横から入れても覗かない・1回だけ入れてすぐ止めても縁まで行って覗く。
    // 大きい（画面の4分の1より大きい）ウィンドウ・縁の上に余白の無いウィンドウ・1匹では覗かない・ウィンドウが閉じたらやめる。
    do {
        let win = CGRect(x: 520, y: 240, width: 520, height: 340)
        var runs = 0, reached = 0, faceOff: CGFloat = 0, tipOff: CGFloat = 0, besideBad = 0, sideGap: [CGFloat] = []
        var settledMoved: CGFloat = 0, settledTurned: CGFloat = 0, peekWarps = 0, overlap = 0, entered = 0, overTop = 0, lateReach: [Double] = []
        var again = 0, outRuns = 0, outReleased = 0, outChased = 0
        var bigPeeks = 0, roomPeeks = 0, closed = 0, closedRuns = 0, soloPeeks = 0
        func shift(_ p: CGPoint, dx: CGFloat, dy: CGFloat) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }
        let debug = ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil
        // 窓の上（縁の線より上）の所。
        func above(_ g: inout SplitMix64) -> CGPoint {
            CGPoint(x: CGFloat.random(in: (win.minX - 100)...(win.maxX + 100), using: &g),
                    y: CGFloat.random(in: (win.maxY + 90)...(screens[0].maxY - 60), using: &g))
        }
        var stayRuns = 0, stayed = 0, sideRuns = 0, sidePeeks = 0
        var edgeRuns = 0, edgeWarps = 0, edgePaws = 0, edgeLeft = 0, edgeModes = 0, edgeMoved: CGFloat = 0
        var onceRuns = 0, onceReached = 0, onceReach: [Double] = [], onceStayed = 0
        // 上から来て縁に着くまで（猫ごと）：縁から離れた（縁の線からの高さが、それまでのいちばん低い所より上がった）最大・
        // 横へ行ったり来たり（横の向きが approachSwing より大きく逆へ戻った）回数・道のり÷まっすぐの距離のいちばん大きい値。
        let approachSwing: CGFloat = 10
        var approachAway: CGFloat = 0, approachSwings = 0, approachDetour: CGFloat = 0, approachCats = 0
        for seed in UInt64(1)...12 {
            var g = SplitMix64(seed: seed &* 6007)
            var f = CatFriends([CatBrain(start: above(&g), now: 0, seed: seed, tuning: elder),
                                CatBrain(start: above(&g), now: 0, seed: seed &+ 1000, tuning: munchkin)], seed: seed &+ 11)
            var windows = [PeekWindow(frame: win)]
            var cursor = CGPoint(x: win.midX, y: win.maxY + 160)
            var t = 0.0
            var lastWarp = -1.0
            // 着くまでの道（猫ごと）＝縁からの高さのいちばん低い所・横の向き（±1）と、その向きでいちばん先の x・道のり・まっすぐの距離・着いたか
            var low: [CGFloat] = [0, 0], swing: [CGFloat] = [0, 0], tipX: [CGFloat] = [0, 0], walked: [CGFloat] = [0, 0], straight: [CGFloat] = [0, 0]
            var landing: [Bool] = [false, false]
            @discardableResult func tick(_ user: CGPoint?) -> CatFriends.Output {
                t += 1 / fps
                if let user { cursor = Run.quantize(user) }
                let before = f.cats.map(\.pose.position)
                let was = f.peeking
                let out = f.step(now: t, pointer: cursor, screens: screens, windows: windows)
                if let w = out.warp { cursor = Run.quantize(w); lastWarp = t; if was && f.peeking { peekWarps += 1 } }
                if f.peeking && !was {
                    runs += 1
                    if let sp = f.peekSpots {
                        for i in 0..<2 {
                            let p = f.cats[i].pose.position
                            low[i] = p.y - sp[i].y
                            swing[i] = 0
                            tipX[i] = p.x
                            walked[i] = 0
                            straight[i] = p.distance(to: sp[i])
                            landing[i] = straight[i] > 1
                            if landing[i] { approachCats += 1 }
                        }
                    }
                }
                if !f.peeking { landing = [false, false] }
                if was, f.peeking, let sp = f.peekSpots {
                    for i in 0..<2 where landing[i] {
                        let p = f.cats[i].pose.position
                        walked[i] += before[i].distance(to: p)
                        approachAway = max(approachAway, p.y - sp[i].y - low[i])
                        low[i] = min(low[i], p.y - sp[i].y)
                        if swing[i] == 0 {
                            if abs(p.x - tipX[i]) > approachSwing { swing[i] = p.x > tipX[i] ? 1 : -1; tipX[i] = p.x }
                        } else if (p.x - tipX[i]) * swing[i] < -approachSwing {
                            approachSwings += 1
                            if debug { print(String(format: "    R 覗く：着くまでに横へ行ったり来たり seed %llu 猫 %d t=%.2f x=%.0f", seed, i, t, p.x)) }
                            swing[i] = -swing[i]
                            tipX[i] = p.x
                        } else if (p.x - tipX[i]) * swing[i] > 0 {
                            tipX[i] = p.x
                        }
                        if p.distance(to: sp[i]) <= 1 {
                            landing[i] = false
                            approachDetour = max(approachDetour, walked[i] / max(straight[i], 40))
                        }
                    }
                }
                if was && f.peeking {
                    for i in 0..<2 {
                        let a = before[i], b = f.cats[i].pose.position
                        if !win.contains(a) && win.contains(b) { entered += 1 }
                        if win.contains(a) && !win.contains(b) && b.y >= win.maxY && a.x > win.minX && a.x < win.maxX { overTop += 1 }
                    }
                }
                return out
            }
            func settled() -> Bool {
                guard let sp = f.peekSpots else { return false }
                return (0..<2).allSatisfy { f.cats[$0].pose.position.distance(to: sp[$0]) <= 1 && f.cats[$0].pose.action == .crouch
                    && f.cats[$0].pose.heading == -.pi / 2 }
            }
            // まっすぐ動かす（秒）。
            func slide(to q: CGPoint, _ seconds: Double) {
                let from = cursor
                let n = max(1, Int(seconds * fps))
                for k in 1...n { tick(CGPoint(x: from.x + (q.x - from.x) * CGFloat(k) / CGFloat(n), y: from.y + (q.y - from.y) * CGFloat(k) / CGFloat(n))) }
            }
            // r の中で、ゆらゆら動かし続ける（秒）。measure＝2匹とも縁に着いた後は、動かないか・回らないかを見る。
            func wiggle(_ seconds: Double, in r: CGRect, measure: Bool) -> Bool {
                let from = cursor
                let w1 = CGFloat.random(in: 1.2...1.8, using: &g), w2 = CGFloat.random(in: 0.9...1.5, using: &g)
                let start = t
                var done: Double?
                for k in 1...Int(seconds * fps) {
                    let u = CGFloat(k) / CGFloat(fps)
                    let q = CGPoint(x: min(max(from.x + 150 * sin(w1 * u), r.minX), r.maxX), y: min(max(from.y + 100 * sin(w2 * u), r.minY), r.maxY))
                    let prev = f.cats.map { ($0.pose.position, $0.pose.heading) }
                    let wasSettled = settled()
                    tick(q)
                    if !measure {
                        if done == nil, settled() { done = t - start }
                        continue
                    }
                    if wasSettled, settled() {
                        for i in 0..<2 {
                            settledMoved = max(settledMoved, prev[i].0.distance(to: f.cats[i].pose.position))
                            settledTurned = max(settledTurned, abs(prev[i].1 - f.cats[i].pose.heading))
                        }
                    }
                    if done == nil, settled() {
                        done = t - start
                        reached += 1
                        lateReach.append(t - start)
                        let a = f.cats[0].pose, b = f.cats[1].pose
                        for p in [a, b] {
                            faceOff = max(faceOff, abs(p.heading + .pi / 2))
                            tipOff = max(tipOff, abs(p.position.y + p.pawTip.dy - win.maxY))
                        }
                        sideGap.append(abs(a.position.x - b.position.x))
                        if abs(a.position.y - b.position.y) > 1 || abs(a.position.x - b.position.x) < 60 { besideBad += 1 }
                        if Silhouette(a, tilt: tilt).overlaps(Silhouette(b, tilt: tilt), penetration: 0) { overlap += 1 }
                    }
                }
                if measure, done == nil, debug {
                    print("    R 覗く：着かない seed \(seed) peeking=\(f.peeking) modes=\(f.cats.map(\.mode.rawValue)) actions=\(f.cats.map(\.pose.action.rawValue)) at=\(f.cats.map(\.pose.position)) spots=\(String(describing: f.peekSpots)) heading=\(f.cats.map(\.pose.heading))")
                }
                return done != nil
            }
            let inner = win.insetBy(dx: 40, dy: 40)
            let over = CGRect(x: win.minX, y: win.maxY + 70, width: win.width, height: screens[0].maxY - 50 - win.maxY - 70)
            // ⓪ 窓の上で動かして2匹を引き連れる→上の縁をまたいで中へ
            _ = wiggle(3, in: over, measure: false)
            // （子猫が跳びかかって押さえた（cling）まま引きずって入れると、触っている間なので覗かない＝放すまで上で動かす）
            for _ in 0..<6 where f.cats.contains(where: { CatFriends.touching($0.mode) }) { _ = wiggle(1.5, in: over, measure: false) }
            slide(to: CGPoint(x: min(max(cursor.x, inner.minX), inner.maxX), y: inner.midY), 0.5)
            // ① 中で動かす→2匹とも縁へ
            _ = wiggle(12, in: inner, measure: true)
            // ② 止める→縁に居続ける（降りない・ふだんのチョンに来ない）
            if f.peeking, let sp = f.peekSpots {
                stayRuns += 1
                var left = false, leftSpot = false
                for _ in 0..<Int(10 * fps) {
                    tick(nil)
                    if !f.peeking { left = true }
                    if (0..<2).contains(where: { f.cats[$0].pose.position.distance(to: sp[$0]) > 1 || f.cats[$0].mode != .chase }) { leftSpot = true }
                }
                if !left, !leftSpot { stayed += 1 } else if debug {
                    print("    R 覗く：止めたら縁から降りた seed \(seed) modes=\(f.cats.map(\.mode.rawValue)) actions=\(f.cats.map(\.pose.action.rawValue))")
                }
            }
            // ②b 縁にいる猫の前足の前（縁のすぐ下・少し離れた所）へカーソルを持っていって止める＝触らない（縁のちょんちょんは取り止め）・前足を出さない・縁から降りない。
            if f.peeking, let sp = f.peekSpots {
                for who in 0..<2 {
                    for drop: CGFloat in [10, 50] {
                        slide(to: CGPoint(x: sp[who].x - 3, y: win.maxY - drop), 0.4)
                        edgeRuns += 1
                        for _ in 0..<Int(3 * fps) {
                            if tick(nil).warp != nil { edgeWarps += 1 }
                            for i in 0..<2 {
                                if f.cats[i].pose.action != .crouch || f.cats[i].pose.pawExtension > 0 { edgePaws += 1 }
                                edgeMoved = max(edgeMoved, f.cats[i].pose.position.distance(to: sp[i]))
                                if f.cats[i].mode != .chase { edgeModes += 1 }
                            }
                        }
                        if !f.peeking { edgeLeft += 1 }
                        if debug, edgeWarps + edgePaws + edgeLeft + edgeModes > 0 {
                            print("    R 覗く：縁の前足の前で止めた seed \(seed) 猫 \(who) 下へ \(drop) 動かした \(edgeWarps) 前足 \(edgePaws) 降りた \(edgeLeft) actions=\(f.cats.map(\.pose.action.rawValue))")
                        }
                    }
                }
            }
            // ③ 外へ出す→すぐやめて追う
            if f.peeking, let sp = f.peekSpots {
                outRuns += 1
                let target = CGPoint(x: 200, y: 160)
                var left = false
                let from = cursor
                for k in 1...Int(1.2 * fps) {
                    tick(shift(from, dx: (target.x - from.x) * CGFloat(k) / CGFloat(1.2 * fps), dy: (target.y - from.y) * CGFloat(k) / CGFloat(1.2 * fps)))
                    if !left, !win.contains(cursor) { left = true; if !f.peeking { outReleased += 1 } }
                }
                for k in 1...Int(3 * fps) { tick(shift(target, dx: 60 * sin(Double(k) / 20), dy: 40 * cos(Double(k) / 25))) }
                if (0..<2).allSatisfy({ f.cats[$0].pose.position.distance(to: sp[$0]) > 80 && f.cats[$0].pose.position.distance(to: cursor) < sp[$0].distance(to: cursor) - 80 }) {
                    outChased += 1
                } else if debug {
                    print("    R 覗く：外へ出しても追わない seed \(seed) at=\(f.cats.map(\.pose.position)) cursor=\(cursor) modes=\(f.cats.map(\.mode.rawValue))")
                }
            }
            // ③b 横から入れる＝覗かない
            sideRuns += 1
            let p0 = f.peeks
            slide(to: CGPoint(x: win.minX - 90, y: win.midY), 1.0)
            _ = wiggle(1.5, in: CGRect(x: win.minX - 160, y: win.minY + 40, width: 100, height: win.height - 80), measure: false)
            slide(to: CGPoint(x: inner.minX + 60, y: win.midY), 0.6)
            _ = wiggle(4, in: inner, measure: false)
            sidePeeks += f.peeks - p0
            // ③c 上へ出して引き連れて、また上から入れる＝また覗く
            slide(to: CGPoint(x: win.midX, y: win.maxY + 160), 1.0)
            _ = wiggle(4, in: over, measure: false)
            let p1 = f.peeks
            slide(to: CGPoint(x: min(max(cursor.x, inner.minX), inner.maxX), y: inner.midY), 0.5)
            if wiggle(12, in: inner, measure: false), f.peeks > p1 { again += 1 }
            // ④ ウィンドウを閉じる（覗いている途中で）＝すぐやめる
            if f.peeking {
                closedRuns += 1
                windows = []
                tick(shift(cursor, dx: 3, dy: 0))
                if !f.peeking { closed += 1 }
                windows = [PeekWindow(frame: win)]
            }
            for _ in 0..<Int(3 * fps) { tick(nil) }
            // ⑤ 大きいウィンドウ（画面の4分の1より大きい）・縁の上に余白の無いウィンドウでは、上から入れても覗かない
            for (frame, isBig) in [(CGRect(x: 150, y: 120, width: 900, height: 500), true), (CGRect(x: 500, y: 600, width: 400, height: 260), false)] {
                windows = [PeekWindow(frame: frame)]
                let q0 = f.peeks
                slide(to: CGPoint(x: frame.midX, y: min(frame.maxY + 25, screens[0].maxY - 5)), 1.0)
                slide(to: CGPoint(x: frame.midX, y: frame.midY), 0.5)
                _ = wiggle(4, in: frame.insetBy(dx: 40, dy: 40), measure: false)
                if isBig { bigPeeks += f.peeks - q0 } else { roomPeeks += f.peeks - q0 }
                for _ in 0..<Int(2 * fps) { tick(nil) }
            }
        }
        // 1匹（kiddy）では、上から入れても覗かない
        for seed in UInt64(1)...4 {
            var f = CatFriends([CatBrain(start: CGPoint(x: win.midX, y: win.maxY + 150), now: 0, seed: seed, tuning: kittenTuning)], seed: seed)
            var cursor = CGPoint(x: win.midX, y: win.maxY + 120)
            var t = 0.0
            for k in 1...Int(6 * fps) {
                t += 1 / fps
                let down = min(1, Double(k) / (2 * fps))
                cursor = Run.quantize(CGPoint(x: win.midX + 150 * sin(Double(k) / 40), y: win.maxY + 120 - (120 + win.height / 2) * down + 100 * sin(Double(k) / 55) * down))
                let out = f.step(now: t, pointer: cursor, screens: screens, windows: [PeekWindow(frame: win)])
                if let w = out.warp { cursor = Run.quantize(w) }
            }
            soloPeeks += f.peeks
        }
        // 1回だけ上から入れてすぐ止める＝止まっていても縁まで行って覗き、そのまま居続ける。
        for seed in UInt64(1)...12 {
            var g = SplitMix64(seed: seed &* 7919)
            var f = CatFriends([CatBrain(start: above(&g), now: 0, seed: seed &+ 50, tuning: elder),
                                CatBrain(start: above(&g), now: 0, seed: seed &+ 1050, tuning: munchkin)], seed: seed &+ 61)
            var cursor = CGPoint(x: CGFloat.random(in: (win.minX + 50)...(win.maxX - 50), using: &g), y: win.maxY + 150), t = 0.0, lastWarp = -1.0
            func tick(_ user: CGPoint?) {
                t += 1 / fps
                if let user { cursor = Run.quantize(user) }
                let out = f.step(now: t, pointer: cursor, screens: screens, windows: [PeekWindow(frame: win)])
                if let w = out.warp { cursor = Run.quantize(w); lastWarp = t }
            }
            // （少し動かして気づかせてから、1回で中へ）
            let s0 = cursor
            for k in 1...Int(1 * fps) { tick(CGPoint(x: s0.x + 40 * sin(Double(k) / 8), y: s0.y)) }
            // （止めておくとチョンでカーソルが窓の横へ押し出される＝すぐ入れる）
            for _ in 0..<Int(0.3 * fps) { tick(nil) }
            let from = cursor, to = CGPoint(x: from.x, y: win.midY)
            for k in 1...Int(0.6 * fps) {
                let u = CGFloat(k) / CGFloat(0.6 * fps)
                tick(CGPoint(x: from.x + (to.x - from.x) * u, y: from.y + (to.y - from.y) * u))
            }
            guard f.peeking else {
                if debug { print("    R 覗く（1回だけ）：始まらない seed \(seed) modes=\(f.cats.map(\.mode.rawValue))") }
                continue
            }
            onceRuns += 1
            let stop = t
            var arrived: Double?, left = false
            for _ in 0..<Int(20 * fps) {
                tick(nil)
                if arrived == nil, let sp = f.peekSpots,
                   (0..<2).allSatisfy({ f.cats[$0].pose.position.distance(to: sp[$0]) <= 1 && f.cats[$0].pose.action == .crouch }) { arrived = t }
                if !f.peeking { left = true }
            }
            if let a = arrived { onceReached += 1; onceReach.append(a - stop) }
            if arrived != nil, !left, lastWarp < stop { onceStayed += 1 } else if debug {
                print("    R 覗く（1回だけ）：着かない・降りた seed \(seed) arrived=\(String(describing: arrived)) left=\(left)")
            }
        }
        print(String(format: "  覗く場面（縁にいる猫の前足の前・少し離れた所で止めた）：%d 回・カーソルを動かした %d tick・伏せでない／前足を出した %d tick・縁から降りた %d・ふだんの状態を外れた %d tick・体が動いた 最大 %.2fpt",
                     edgeRuns, edgeWarps, edgePaws, edgeLeft, edgeModes, edgeMoved))
        check(edgeRuns >= 40 && edgeWarps == 0 && edgePaws == 0 && edgeLeft == 0 && edgeModes == 0 && edgeMoved <= 1,
              "縁にいる猫の前足の前へカーソルを持っていって止めても、触らない・前足を出さない・縁から降りない（縁のちょんちょんは取り止め）（\(edgeRuns) 回）")
        // 居続ける上限（peekStayLimit・既定は無し＝ずっと居る）を入れると、着いてからその秒で降りる。
        var limitRuns = 0, limitHold: [Double] = []
        for seed in UInt64(1)...6 {
            var g = SplitMix64(seed: seed &* 3571)
            var f = CatFriends([CatBrain(start: above(&g), now: 0, seed: seed &+ 90, tuning: elder),
                                CatBrain(start: above(&g), now: 0, seed: seed &+ 1090, tuning: munchkin)], seed: seed &+ 91)
            f.peekStayLimit = 4
            var cursor = CGPoint(x: win.midX, y: win.maxY + 150), t = 0.0
            func tick(_ user: CGPoint?) {
                t += 1 / fps
                if let user { cursor = Run.quantize(user) }
                let out = f.step(now: t, pointer: cursor, screens: screens, windows: [PeekWindow(frame: win)])
                if let w = out.warp { cursor = Run.quantize(w) }
            }
            let s0 = cursor
            for k in 1...Int(1 * fps) { tick(CGPoint(x: s0.x + 40 * sin(Double(k) / 8), y: s0.y)) }
            for k in 1...Int(0.6 * fps) { tick(CGPoint(x: s0.x, y: s0.y + (win.midY - s0.y) * CGFloat(k) / CGFloat(0.6 * fps))) }
            guard f.peeking else { continue }
            limitRuns += 1
            var arrived: Double?
            for _ in 0..<Int(15 * fps) {
                tick(nil)
                if arrived == nil, let sp = f.peekSpots,
                   (0..<2).allSatisfy({ f.cats[$0].pose.position.distance(to: sp[$0]) <= 1 && f.cats[$0].pose.action == .crouch }) { arrived = t }
                if !f.peeking { if let a = arrived { limitHold.append(t - a) }; break }
            }
        }
        print(String(format: "  覗く場面（居続ける上限 4 秒を入れた時）：%d 回・着いてから降りるまで %@ 秒", limitRuns, limitHold.map { String(format: "%.1f", $0) }.joined(separator: "/")))
        check(limitRuns >= 4 && limitHold.count == limitRuns && limitHold.allSatisfy({ abs($0 - 4) < 0.1 }), "居続ける上限を入れると、着いてからその秒で降りる")
        // 1匹がウィンドウの下にいる時に上から入れる＝覗かない（2匹ともいつもどおり追う＝ウィンドウの周りを回って縁へ行かない）。
        var lagRuns = 0, lagPeeks = 0
        for seed in UInt64(1)...12 {
            var g = SplitMix64(seed: seed &* 104729)
            let low = CGPoint(x: CGFloat.random(in: (win.minX - 120)...(win.maxX + 120), using: &g), y: CGFloat.random(in: 80...(win.minY - 40), using: &g))
            var f = CatFriends([CatBrain(start: above(&g), now: 0, seed: seed &+ 70, tuning: elder),
                                CatBrain(start: low, now: 0, seed: seed &+ 1070, tuning: munchkin)], seed: seed &+ 81)
            var cursor = CGPoint(x: win.midX, y: win.maxY + 150), t = 0.0
            func tick(_ user: CGPoint?) {
                t += 1 / fps
                if let user { cursor = Run.quantize(user) }
                let out = f.step(now: t, pointer: cursor, screens: screens, windows: [PeekWindow(frame: win)])
                if let w = out.warp { cursor = Run.quantize(w) }
            }
            let s0 = cursor
            for k in 1...Int(1 * fps) { tick(CGPoint(x: s0.x + 40 * sin(Double(k) / 8), y: s0.y)) }
            guard f.cats[1].pose.position.y < win.maxY else { continue }
            lagRuns += 1
            let from = cursor
            for k in 1...Int(0.6 * fps) {
                let u = CGFloat(k) / CGFloat(0.6 * fps)
                tick(CGPoint(x: from.x, y: from.y + (win.midY - from.y) * u))
            }
            for k in 1...Int(3 * fps) { tick(CGPoint(x: from.x + 80 * sin(Double(k) / 15), y: win.midY + 50 * sin(Double(k) / 21))) }
            lagPeeks += f.peeks
        }
        print(String(format: "  覗く場面（1匹がウィンドウの下にいる時に上から入れる）：%d 回・覗いた %d", lagRuns, lagPeeks))
        check(lagRuns >= 8 && lagPeeks == 0, "1匹がウィンドウの上側にいない時は、上から入れても覗かない（\(lagPeeks)/\(lagRuns)）")
        print(String(format: "  覗く場面（1回だけ上から入れてすぐ止める）：%d 回・止めても縁に着いた %d（止めてから着くまで 最大 %.1f 秒）・20 秒居続けた %d",
                     onceRuns, onceReached, onceReach.max() ?? 0, onceStayed))
        check(onceRuns >= 10 && onceReached == onceRuns && onceStayed == onceRuns,
              "1回だけ上から入れてすぐ止めても、縁まで行って覗き、そのまま居続ける（\(onceStayed)/\(onceRuns)）")
        let sortedReach = lateReach.sorted()
        print(String(format: "  覗く場面：覗いた %d 回・2匹とも縁に着いた %d/12 回（着くまで 中央 %.1f 秒・最大 %.1f 秒）・手前向きのずれ 最大 %.3f・前足の先と縁の線 最大 %.2fpt・横の間 %@pt・並び方がおかしい %d・体が重なる %d",
                     runs, reached, sortedReach.isEmpty ? 0 : sortedReach[sortedReach.count / 2], sortedReach.last ?? 0, faceOff, tipOff,
                     sideGap.map { String(Int($0)) }.joined(separator: "/"), besideBad, overlap))
        print(String(format: "  覗く場面（上から来て縁に着くまで・%d 匹）：縁から離れた 最大 %.1fpt・横へ行ったり来たり（%.0fpt より）%d 回・道のり÷まっすぐ 最大 %.2f",
                     approachCats, approachAway, approachSwing, approachSwings, approachDetour))
        check(approachCats >= 20 && approachAway <= 3 && approachSwings == 0 && approachDetour <= 1.3,
              "上から来たら、そのまま縁へ着地する（着くまでに縁から離れない・横へ行ったり来たりしない）")
        print(String(format: "  覗く場面：着いた後に動いた 1 tick 最大 %.2fpt・回った 最大 %.4f・覗く間にカーソルを動かした tick %d・ウィンドウへ入った %d・中から上の縁を越えた %d",
                     settledMoved, settledTurned, peekWarps, entered, overTop))
        print(String(format: "  覗く場面：止めても縁に居続けた %d/%d・外へ出したらすぐやめる %d/%d・追う %d/%d・横から入れて覗いた %d/%d・また上から入れて覗く %d・閉じたらやめる %d/%d・大きいウィンドウで覗いた %d・余白の無いウィンドウで覗いた %d・1匹で覗いた %d",
                     stayed, stayRuns, outReleased, outRuns, outChased, outRuns, sidePeeks, sideRuns, again,
                     closed, closedRuns, bigPeeks, roomPeeks, soloPeeks))
        check(reached == 12 && faceOff < 1e-6 && tipOff <= 1 && besideBad == 0 && overlap == 0,
              "2匹が追うカーソルを上から小さいウィンドウへ入れると、2匹とも縁へ行き、手前を向いて並んで前足の先を縁の線に乗せる（\(reached)/12・前足の先のずれ \(String(format: "%.2f", tipOff))pt）")
        check(settledMoved < 0.01 && settledTurned < 1e-6 && entered == 0 && overTop == 0 && peekWarps == 0,
              "縁にいる間は体を動かさず回さず・カーソルを動かさない・ウィンドウの上を横切らない（動かした \(peekWarps) tick）")
        check(stayRuns >= 10 && stayed == stayRuns, "カーソルを止めても、ウィンドウの中にいる間は縁に居続ける（\(stayed)/\(stayRuns)）")
        check(sideRuns >= 10 && sidePeeks == 0, "横から入れても覗かない（\(sidePeeks)/\(sideRuns)）")
        check(again >= 10 && outRuns >= 10 && outReleased == outRuns && outChased == outRuns && closedRuns >= 10 && closed == closedRuns,
              "また上から入れるとまた覗く・外へ出したらすぐ降りて追う・ウィンドウが閉じたらやめる")
        check(bigPeeks == 0 && roomPeeks == 0 && soloPeeks == 0, "大きいウィンドウ・縁の上に余白の無いウィンドウ・1匹では覗かない")
    }

    // ミュージックで再生中は2匹でゆらゆら①＝頭脳の側：ミュージックのウィンドウ（MusicEdge）を渡すと、起きている2匹は
    // ウィンドウの中に並んで座り（手前向き）、その間カーソルを動かしても追わない・触らない・揺れの位相（groove）が出る。
    // 触っている最中ならその一続きを終えてから・寝ていたら寝たまま・1匹ではしない・無くなったらふだんへ・覗くより先。
    do {
        let musicWin = CGRect(x: 380, y: 180, width: 640, height: 420)
        let small = CGRect(x: 1100, y: 260, width: 260, height: 200)
        let edge = MusicEdge(window: PeekWindow(frame: musicWin), tempo: 100)
        let debug = ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil
        var runs = 0, reached = 0, reach: [Double] = [], faceOff: CGFloat = 0, centerOff: CGFloat = 0, besideBad = 0, overlap = 0, sideGap: [CGFloat] = []
        var musicWarps = 0, chased = 0, seatedMoved: CGFloat = 0, seatedTurned: CGFloat = 0, grooveBad = 0, grooveMissing = 0
        var lagOff = 0.0, peeksDuring = 0, back = 0
        for seed in UInt64(1)...12 {
            var g = SplitMix64(seed: seed &* 7919)
            // 2匹の初めの所＝ウィンドウの下・横・上のどこでも（ウィンドウの中は除く）。
            func start() -> CGPoint {
                while true {
                    let p = CGPoint(x: CGFloat.random(in: 80...1360, using: &g), y: CGFloat.random(in: 60...840, using: &g))
                    if !musicWin.insetBy(dx: -30, dy: -30).contains(p) && !small.contains(p) { return p }
                }
            }
            var f = CatFriends([CatBrain(start: start(), now: 0, seed: seed &+ 300, tuning: elder),
                                CatBrain(start: start(), now: 0, seed: seed &+ 1300, tuning: munchkin)], seed: seed &+ 31)
            var cursor = CGPoint(x: 720, y: 820), t = 0.0
            var music: MusicEdge?
            let windows = [PeekWindow(frame: small), PeekWindow(frame: musicWin)]
            func tick(_ user: CGPoint?) {
                t += 1 / fps
                if let user { cursor = Run.quantize(user) }
                let out = f.step(now: t, pointer: cursor, screens: screens, windows: windows, music: music)
                if let w = out.warp {
                    cursor = Run.quantize(w)
                    if music != nil { musicWarps += 1 }
                }
                guard music != nil else { return }
                for i in 0..<2 {
                    if [.chase, .notice, .pushAway, .dribble, .carry, .cling, .pounce, .windUp, .dash].contains(f.cats[i].mode) { chased += 1 }
                }
            }
            // 先に2匹にカーソルを追わせる（追っている最中に鳴り出す）。
            let c0 = cursor
            for k in 1...Int(1.5 * fps) { tick(CGPoint(x: c0.x + 200 * sin(Double(k) / 25), y: c0.y - 40 * sin(Double(k) / 17))) }
            music = edge
            runs += 1
            let from = t
            var done: Double?
            // 鳴っている間、画面じゅうでカーソルを動かし続ける（小さいウィンドウへ上から入れる・ミュージックのウィンドウの中も通す）。
            let w1 = Double.random(in: 0.7...1.1, using: &g), w2 = Double.random(in: 0.5...0.9, using: &g)
            for k in 1...Int(16 * fps) {
                let u = Double(k) / fps
                let prev = f.cats.map { ($0.pose.position, $0.pose.heading) }
                let sp0 = f.tuneSpots
                let wasSeated = sp0.map { sp in (0..<2).allSatisfy { f.cats[$0].pose.position.distance(to: sp[$0]) <= 1 && f.cats[$0].pose.action == .sit } } ?? false
                tick(CGPoint(x: 720 + 560 * sin(w1 * u), y: 450 + 380 * sin(w2 * u)))
                guard let sp = f.tuneSpots else { continue }
                let seated = (0..<2).allSatisfy { f.cats[$0].pose.position.distance(to: sp[$0]) <= 1 && f.cats[$0].pose.action == .sit }
                if wasSeated, seated {
                    for i in 0..<2 {
                        seatedMoved = max(seatedMoved, prev[i].0.distance(to: f.cats[i].pose.position))
                        seatedTurned = max(seatedTurned, abs(prev[i].1 - f.cats[i].pose.heading))
                    }
                }
                if seated, done == nil {
                    done = t - from
                    reached += 1
                    reach.append(t - from)
                    let a = f.cats[0].pose, b = f.cats[1].pose
                    for p in [a, b] { faceOff = max(faceOff, abs(p.heading + .pi / 2)) }
                    // 2匹の真ん中とウィンドウの真ん中のずれ（足元は真ん中より少し下）・2匹とも中・横に並ぶ。
                    centerOff = max(centerOff, abs((a.position.x + b.position.x) / 2 - musicWin.midX))
                    sideGap.append(abs(a.position.x - b.position.x))
                    if abs(a.position.x - b.position.x) < 60 || abs(a.position.y - b.position.y) > 1
                        || !musicWin.insetBy(dx: 60, dy: 60).contains(a.position) || !musicWin.insetBy(dx: 60, dy: 60).contains(b.position) { besideBad += 1 }
                    if Silhouette(a, tilt: tilt).overlaps(Silhouette(b, tilt: tilt), penetration: 0) { overlap += 1 }
                }
            }
            if done == nil, debug {
                print("    R ゆらゆら：座らない seed \(seed) modes=\(f.cats.map(\.mode.rawValue)) actions=\(f.cats.map(\.pose.action.rawValue)) at=\(f.cats.map(\.pose.position)) spots=\(String(describing: f.tuneSpots))")
            }
            peeksDuring += f.peeks
            // 揺れの位相（出力の姿勢）＝もう1 tick 回して見る（弟は兄より tuneLag 拍＝0.5π 遅れる）。
            let out = f.step(now: t + 1 / fps, pointer: cursor, screens: screens, windows: windows, music: music)
            t += 1 / fps
            if done != nil {
                if let a = out.cats[0].pose.groove, let b = out.cats[1].pose.groove {
                    lagOff = max(lagOff, abs((a - b) - 0.5 * .pi))
                } else {
                    grooveMissing += 1
                }
                if out.frameRate < 30 { grooveBad += 1 }
            }
            // 鳴り終わったら（ミュージックが止まった）ふだんへ＝カーソルを動かすと2匹とも追う。
            music = nil
            let c1 = cursor
            var both = false
            for k in 1...Int(4 * fps) {
                tick(CGPoint(x: c1.x + 150 * sin(Double(k) / 20), y: c1.y + 60 * sin(Double(k) / 13)))
                if f.cats.allSatisfy({ [.chase, .notice].contains($0.mode) }) { both = true }
            }
            if both && !f.grooving { back += 1 }
        }
        let sortedReach = reach.sorted()
        print(String(format: "  ゆらゆら場面：%d 回・2匹ともウィンドウの中に並んで座った %d（着くまで 中央 %.1f 秒・最大 %.1f 秒）・手前向きのずれ 最大 %.3f・2匹の真ん中とウィンドウの真ん中 最大 %.2fpt・横の間 %@pt・並び方がおかしい %d・体が重なる %d",
                     runs, reached, sortedReach.isEmpty ? 0 : sortedReach[sortedReach.count / 2], sortedReach.last ?? 0, faceOff, centerOff,
                     sideGap.map { String(Int($0)) }.joined(separator: "/"), besideBad, overlap))
        print(String(format: "  ゆらゆら場面：鳴っている間にカーソルを動かした %d tick・追う／触る状態だった %d tick・座った後に動いた 1 tick 最大 %.2fpt・回った 最大 %.4f・覗いた %d・揺れの位相が無い %d・弟の遅れのずれ %.3f rad・回す回数が足りない %d・止まったら2匹とも追う %d/%d",
                     musicWarps, chased, seatedMoved, seatedTurned, peeksDuring, grooveMissing, lagOff, grooveBad, back, runs))
        check(reached == runs && faceOff < 1e-6 && centerOff <= 1 && besideBad == 0 && overlap == 0,
              "ミュージックで再生中は、起きている2匹がウィンドウの中に手前を向いて並んで座る（\(reached)/\(runs)）")
        check(musicWarps == 0 && chased == 0 && seatedMoved < 0.01 && seatedTurned < 1e-6,
              "その間はカーソルを動かしても追わない・動かない・触らない（動かした \(musicWarps) tick）")
        check(peeksDuring == 0, "覗くより先（鳴っている間は覗かない・\(peeksDuring)）")
        check(grooveMissing == 0 && lagOff < 1e-6 && grooveBad == 0, "座っている2匹に揺れの位相が出る（弟は半拍遅れ）")
        check(back == runs, "鳴り終わったら、ふだんどおり2匹とも追う（\(back)/\(runs)）")

        // 触っている最中に鳴り出した＝その一続きを終えてからウィンドウへ行く（触っている間は始めない）。
        var touchRuns = 0, touchEarly = 0, touchLater = 0, touchWarpAfter = 0
        for seed in UInt64(1)...10 {
            var f = CatFriends([CatBrain(start: CGPoint(x: 560, y: 400), now: 0, seed: seed &+ 500, tuning: elder),
                                CatBrain(start: CGPoint(x: 380, y: 380), now: 0, seed: seed &+ 1500, tuning: munchkin)], seed: seed &+ 51)
            var cursor = CGPoint(x: 700, y: 420), t = 0.0
            var music: MusicEdge?
            var groovingSince: Double?
            func tick(_ user: CGPoint?) {
                t += 1 / fps
                if let user { cursor = Run.quantize(user) }
                let out = f.step(now: t, pointer: cursor, screens: screens, music: music)
                if let w = out.warp {
                    cursor = Run.quantize(w)
                    if groovingSince != nil { touchWarpAfter += 1 }
                }
                if music != nil, f.grooving, groovingSince == nil { groovingSince = t }
                // （holder は次の tick に外れる＝見るのは頭脳の状態）
                if f.grooving, f.cats.contains(where: { CatFriends.touching($0.mode) }) { touchEarly += 1 }
            }
            let c0 = cursor
            for k in 1...Int(1 * fps) { tick(CGPoint(x: c0.x + 30 * sin(Double(k) / 9), y: c0.y)) }
            var waited = 0
            while f.holder == nil, waited < Int(10 * fps) { tick(nil); waited += 1 }
            guard f.holder != nil else { continue }
            touchRuns += 1
            music = edge
            for _ in 1...Int(60 * fps) { tick(nil); if groovingSince != nil, t - groovingSince! > 3 { break } }
            if groovingSince != nil { touchLater += 1 } else if debug {
                print("    R ゆらゆら（触っている最中）：始まらない seed \(seed) holder=\(String(describing: f.holder)) modes=\(f.cats.map(\.mode.rawValue)) actions=\(f.cats.map(\.pose.action.rawValue)) cursor=\(cursor) at=\(f.cats.map(\.pose.position))")
            }
        }
        print("  ゆらゆら場面（触っている最中に鳴り出した）：\(touchRuns) 回・触り終えてから始めた \(touchLater)・触っている間に始めた tick \(touchEarly)・始めた後にカーソルを動かした \(touchWarpAfter)")
        check(touchRuns >= 6 && touchLater == touchRuns && touchEarly == 0 && touchWarpAfter == 0,
              "触っている最中に鳴り出したら、その一続きを終えてからウィンドウへ行く（\(touchLater)/\(touchRuns)）")

        // 寝ている時に鳴り出した＝カーソルを動かしても寝たまま（ウィンドウへは行かない）。
        var sleepRuns = 0, woke = 0, sleepSeats = 0
        var sleepyElder = elder, sleepyYoung = munchkin
        sleepyElder.sleepAfter = 6
        sleepyYoung.sleepAfter = 8
        for seed in UInt64(1)...8 {
            var f = CatFriends([CatBrain(start: CGPoint(x: 300, y: 700), now: 0, seed: seed &+ 700, tuning: sleepyElder),
                                CatBrain(start: CGPoint(x: 500, y: 700), now: 0, seed: seed &+ 1700, tuning: sleepyYoung)], seed: seed &+ 71)
            var cursor = CGPoint(x: 1200, y: 800), t = 0.0
            var music: MusicEdge?
            func tick(_ user: CGPoint?) {
                t += 1 / fps
                if let user { cursor = Run.quantize(user) }
                _ = f.step(now: t, pointer: cursor, screens: screens, music: music)
            }
            var waited = 0
            while !f.cats.allSatisfy(\.asleep), waited < Int(240 * fps) { tick(nil); waited += 1 }
            guard f.cats.allSatisfy(\.asleep) else { continue }
            sleepRuns += 1
            music = edge
            let c0 = cursor, p = f.cats[0].pose.position
            for k in 1...Int(10 * fps) {
                // 寝ている兄のすぐそばを大きく動かす（ふだんなら起きる）。
                let u = Double(k) / fps
                tick(CGPoint(x: p.x + 160 * sin(2.1 * u), y: p.y + 80 * sin(1.3 * u)))
                if f.tuneSpots != nil { sleepSeats += 1 }
            }
            _ = c0
            if !f.cats.allSatisfy({ $0.mode == .sleep }) { woke += 1 }
        }
        print("  ゆらゆら場面（寝ている時に鳴り出した）：\(sleepRuns) 回・起きた \(woke)・座りに行く所を渡した tick \(sleepSeats)")
        check(sleepRuns >= 6 && woke == 0 && sleepSeats == 0, "寝ている時に鳴り出したら、カーソルを動かしても寝たまま（起きた \(woke)/\(sleepRuns)）")

        // 1匹（kiddy）ではしない＝ふだんどおり追う。
        var solo = CatFriends([CatBrain(start: CGPoint(x: 300, y: 700), now: 0, seed: 9, tuning: kittenTuning)], seed: 9)
        var soloCursor = CGPoint(x: 600, y: 760), soloChased = false
        for k in 1...Int(4 * fps) {
            let t = Double(k) / fps
            soloCursor = Run.quantize(CGPoint(x: 600 + 200 * sin(t), y: 760))
            if let w = solo.step(now: t, pointer: soloCursor, screens: screens, music: edge).warp { soloCursor = Run.quantize(w) }
            if solo.cats[0].mode == .chase { soloChased = true }
        }
        print("  ゆらゆら場面（1匹）：始めた \(solo.tunes)・追った \(soloChased)")
        check(solo.tunes == 0 && !solo.grooving && soloChased, "1匹ではしない（ふだんどおり追う）")
    }

    // じゃれあい①＝追いかけっこ：カーソルを止めたまま放っておくと、2匹で追いかけっこを始めて、途中で入れ替わる（弟は速足）。
    // 途中でカーソルを動かす＝基本は2匹ともすぐ追う・たまーに2匹そろって目線だけで見て、うずうず（足踏み）してから走り出す。
    var plays = 0, swaps = 0, playTicks = 0, youngerRan = 0, youngerTrot = 0, elderRan = 0, playWarps = 0, playClose = 0, playOff = 0
    var playGap: CGFloat = .infinity
    var breaks = 0, slowBreaks = 0, stareRuns = 0, stareNoItch = 0, stareLate = 0, stareShort = 0
    var chaserLooks = 0, chaserTicks = 0
    var swapByChaser = [0, 0], swapTimeouts = 0
    // 入れ替わった tick の2匹の間（追う方ごと・画面の上と床の上）・追いきれずに入れ替わった回・しっぽチョンで走り出した区切り（兄がいちばん速く逃げる）か
    var swapGaps: [[(screen: CGFloat, floor: CGFloat, timeout: Bool, bolt: Bool)]] = [[], []]
    // 捕まえた後に寄った分（入れ替わった tick の床の上の間 − その後 1.5 秒の最小・追った方ごと）
    var swapClose: [[CGFloat]] = [[], []]
    // 1区切り（追い始めてから捕まえる・おしまいまで）に追う方が走った道の長さ（追った方ごと・床の上と画面の上）。
    // 途中でカーソルが動いて切れた区切りは数えない。
    var legLens: [[(floor: CGFloat, screen: CGFloat)]] = [[], []]
    for seed in UInt64(1)...40 {
        var g = SplitMix64(seed: seed &* 7919)
        var f = CatFriends([CatBrain(start: CGPoint(x: 500, y: 400), now: 0, seed: seed, tuning: elder),
                            CatBrain(start: CGPoint(x: 700, y: 420), now: 0, seed: seed &+ 1000, tuning: munchkin)], seed: seed &+ 11)
        var cursor = CGPoint(x: 1100, y: 700)
        var t = 0.0
        var after: (until: Double, chaser: Int, gap: CGFloat, low: CGFloat)?
        var leg: (c: Int, floor: CGFloat, screen: CGFloat)?
        func tick(_ user: CGPoint?) {
            t += 1 / fps
            if let user { cursor = Run.quantize(user) }
            if let a = after, t > a.until || !f.playing { swapClose[a.chaser].append(a.gap - a.low); after = nil }
            let (p0, s0) = (f.plays, f.playSwaps)
            let chaser0 = f.playChaser
            let bolt0 = f.bolting
            let pos0 = f.cats.map(\.pose.position)
            let out = f.step(now: t, pointer: cursor, screens: screens)
            if let w = out.warp { cursor = Run.quantize(w); if f.playing { playWarps += 1 } }
            if let c = chaser0, var l = leg, l.c == c {
                let q = f.cats[c].pose.position
                l.floor += floorGap(pos0[c], q); l.screen += pos0[c].distance(to: q); leg = l
                if f.playSwaps > s0 || out.event?.contains("おしまい") == true { legLens[c].append((l.floor, l.screen)); leg = nil }
            }
            if !f.playing { leg = nil } else if leg == nil || leg?.c != f.playChaser, let c = f.playChaser { leg = (c, 0, 0) }
            plays += f.plays - p0
            if f.playSwaps > s0, let c = chaser0 {
                let a = f.cats[0].pose.position, b = f.cats[1].pose.position
                let timeout = out.event?.contains("追いきれない") == true
                swapGaps[c].append((a.distance(to: b), floorGap(a, b), timeout, bolt0))
                if let a = after { swapClose[a.chaser].append(a.gap - a.low) }
                after = timeout ? nil : (t + 1.5, c, floorGap(a, b), floorGap(a, b))
                if ProcessInfo.processInfo.environment["CATSIM_SWAP"] != nil {
                    print(String(format: "    入れ替わり seed %d t=%.2f 追った %@ 画面 %.0f 床 %.0f (dx %.0f dy %.0f)%@%@", Int(seed), t, c == 0 ? "兄" : "弟",
                                 a.distance(to: b), floorGap(a, b), abs(a.x - b.x), abs(a.y - b.y), timeout ? " 追いきれない" : "", bolt0 ? " bolt" : ""))
                }
            }
            if f.playSwaps > s0, let c = chaser0 { swaps += 1; swapByChaser[c] += 1; if out.event?.contains("追いきれない") == true { swapTimeouts += 1; if ProcessInfo.processInfo.environment["CATSIM_PLAY"] != nil { print("    追いきれない 追う方 \(c)") } } }
            if ProcessInfo.processInfo.environment["CATSIM_PLAY"] != nil, Int(t * fps) % 60 == 0, !f.playing {
                print(String(format: "    play? seed %d t=%.0f %@/%@ %@/%@ free %d%d 間 %.0f", Int(seed), t, f.cats[0].mode.rawValue, f.cats[0].pose.action.rawValue,
                             f.cats[1].mode.rawValue, f.cats[1].pose.action.rawValue, f.cats[0].freeToPlay ? 1 : 0, f.cats[1].freeToPlay ? 1 : 0,
                             floorGap(f.cats[0].pose.position, f.cats[1].pose.position)))
            }
            if f.playing, ProcessInfo.processInfo.environment["CATSIM_PLAYTRACE"] != nil, seed == 3, Int(t * fps) % 10 == 0 {
                let a = f.cats[0].pose.position, b = f.cats[1].pose.position
                print(String(format: "    trace t=%.2f 追う方 %@ 間 %.0f 兄 %@ (%.0f,%.0f) 弟 %@ (%.0f,%.0f) %@", t, "\(f.playChaser.map(String.init) ?? "-")", floorGap(a, b),
                             f.cats[0].pose.action.rawValue, a.x, a.y, f.cats[1].pose.action.rawValue, b.x, b.y, out.event ?? ""))
            }
            if var a = after { a.low = min(a.low, floorGap(f.cats[0].pose.position, f.cats[1].pose.position)); after = a }
            if f.playing {
                playTicks += 1
                if f.cats[1].pose.action == .run { youngerRan += 1 }
                if f.cats[1].pose.action == .trot { youngerTrot += 1 }
                if f.cats[0].pose.action == .run { elderRan += 1 }
                let d = floorGap(f.cats[0].pose.position, f.cats[1].pose.position)
                playGap = min(playGap, d)
                if d < 45 {
                    playClose += 1
                    if ProcessInfo.processInfo.environment["CATSIM_PLAY"] != nil {
                        print(String(format: "    近い seed %d t=%.2f 間 %.0f 追う方 %@ %@/%@ %@/%@", Int(seed), t, d, "\(f.playChaser.map(String.init) ?? "-")",
                                     f.cats[0].mode.rawValue, f.cats[0].pose.action.rawValue, f.cats[1].mode.rawValue, f.cats[1].pose.action.rawValue))
                    }
                }
                for o in out.cats where !screens.contains(where: { $0.insetBy(dx: -12, dy: -12).contains(o.pose.position) }) { playOff += 1 }
                // 追う方は相手を見る
                if let c = f.playChaser, [.run, .trot, .walk].contains(f.cats[c].pose.action) {
                    chaserTicks += 1
                    // （見る先は相手のその tick の前の足元＝弟は兄の後に動く）
                    if let l = f.cats[c].pose.lookAt, l.distance(to: f.cats[1 - c].pose.position) < 12 { chaserLooks += 1 }
                }
            }
        }
        while t < 700 {
            // 止めたまま、追いかけっこが始まるまで（2匹が飽きて散歩・休むまで＋始めるまで）
            let limit = t + 120
            while t < limit && !f.playing { tick(nil) }
            guard f.playing else { break }
            // 半分は最後まで追いかけっこさせる（入れ替わり・おしまいを見る）・半分は少しさせてから、カーソルを動かす（0.6 秒）
            if Double.random(in: 0..<1, using: &g) < 0.5 {
                while t < limit + 60 && f.playing { tick(nil) }
                continue
            }
            for _ in 0..<Int(Double.random(in: 1...6, using: &g) * fps) { tick(nil) }
            guard f.playing else { continue }
            let from = cursor
            var to = CGPoint(x: CGFloat.random(in: 200...1240, using: &g), y: CGFloat.random(in: 150...750, using: &g))
            // （気づかないほど小さく動かした回は数えない＝しっかり動かす）
            if to.distance(to: from) < 300 { to = CGPoint(x: from.x < 720 ? from.x + 400 : from.x - 400, y: to.y) }
            var reacted: Double?, stared = false, stareStart = 0.0, itched = [false, false], chasedAt: [Double?] = [nil, nil]
            let n = Int(0.6 * fps)
            let start = t
            for k in 0..<Int(10 * fps) {
                tick(k < n ? from.lerp(to, CGFloat(k + 1) / CGFloat(n)) : nil)
                if f.staring && !stared { stared = true; stareStart = t }
                if reacted == nil, f.cats.allSatisfy({ $0.mode != .wander }) { reacted = t - start }
                for i in 0..<2 {
                    if f.cats[i].mode == .windUp { itched[i] = true }
                    if chasedAt[i] == nil, f.cats[i].mode == .chase { chasedAt[i] = t - start }
                }
                // 目線だけで見ている間（うずうずの前）は、追わずにその場にいる
                if stared, t - stareStart < 1.0, f.cats.contains(where: { $0.mode != .wander && $0.mode != .windUp }) { stareShort += 1 }
            }
            if stared {
                stareRuns += 1
                if !itched.allSatisfy({ $0 }) { stareNoItch += 1 }
                if chasedAt.contains(where: { ($0 ?? 99) > 6.5 }) { stareLate += 1 }
            } else {
                breaks += 1
                // 基本＝2匹ともすぐ（その tick に気づいて）散歩から出る
                if (reacted ?? 99) > 0.2 { slowBreaks += 1 }
                if ProcessInfo.processInfo.environment["CATSIM_DEBUG"] != nil, (reacted ?? 99) > 0.2 {
                    print("    R 追いかけっこ中に動かして気づくのが遅い seed \(seed) t=\(start) reacted=\(String(describing: reacted)) modes=\(f.cats.map(\.mode.rawValue))")
                }
            }
        }
    }
    let catchLine = String(format: "（追う方が兄 %d・弟 %d の時・追いきれずに %d）", swapByChaser[0], swapByChaser[1], swapTimeouts)
    print(String(format: "  追いかけっこ：始めた %d 回・入れ替わった %d 回%@・その間 弟が速足 %.0f%%・走った %d tick・兄が走った %.0f%%・2匹の間 最小 %.0fpt（45pt 未満 %d/%d tick）・追う方が相手を見ていた %.0f%%",
                 plays, swaps, catchLine, Double(youngerTrot) / Double(max(1, playTicks)) * 100, youngerRan, Double(elderRan) / Double(max(1, playTicks)) * 100,
                 playGap, playClose, playTicks, Double(chaserLooks) / Double(max(1, chaserTicks)) * 100))
    for c in 0..<2 {
        let g = swapGaps[c], caught = g.filter { !$0.timeout }
        func pct(_ v: [CGFloat], _ q: Double) -> CGFloat { v.isEmpty ? 0 : v.sorted()[min(v.count - 1, Int(Double(v.count) * q))] }
        let sc = caught.map(\.screen), fl = caught.map(\.floor)
        print(String(format: "  追いかけっこの入れ替わり（%@が追った）：%d 回・追いきれずに %d（うち しっぽチョンで走り出した区切り %d）・捕まえた時の間 画面の上 中央 %.0f／9割 %.0f／最大 %.0fpt・床の上 中央 %.0f／最大 %.0fpt・捕まえた後に寄った分（床の上）中央 %.0f／最大 %.0fpt",
                     c == 0 ? "兄" : "弟", g.count, g.filter(\.timeout).count, g.filter { $0.timeout && $0.bolt }.count,
                     pct(sc, 0.5), pct(sc, 0.9), sc.max() ?? 0, pct(fl, 0.5), fl.max() ?? 0, pct(swapClose[c], 0.5), swapClose[c].max() ?? 0))
    }
    for c in 0..<2 {
        let fl = legLens[c].map(\.floor), sc = legLens[c].map(\.screen)
        print(String(format: "  追いかけっこの1区切りで走った道（%@が追った・%d 区切り）：床の上 平均 %.0f／最小 %.0fpt・画面の上 平均 %.0f／最小 %.0fpt",
                     c == 0 ? "兄" : "弟", fl.count, fl.reduce(0, +) / CGFloat(max(1, fl.count)), fl.min() ?? 0, sc.reduce(0, +) / CGFloat(max(1, sc.count)), sc.min() ?? 0))
    }
    print("  追いかけっこの途中で動かした：2匹ともすぐ追った \(breaks) 回（遅れた \(slowBreaks)）・2匹そろって目線で見た \(stareRuns) 回（1 秒たたずに追った \(stareShort) tick・うずうずしなかった \(stareNoItch)・6.5 秒より遅く走り出した \(stareLate)）")
    check(plays >= 20 && swaps >= plays && youngerRan == 0 && youngerTrot > 0 && elderRan > 0 && swapByChaser[0] > 0 && swapByChaser[1] > 0,
          "放っておくと、2匹で追いかけっこを始め、途中で入れ替わる・弟は走らずに速足（\(plays) 回・入れ替わり \(swaps)）")
    check(playWarps == 0 && playOff == 0 && chaserLooks * 10 >= chaserTicks * 9 && playClose == 0 && swapTimeouts * 4 <= swaps,
          "追いかけっこの間はカーソルに触らない（\(playWarps)）・画面の外へ出ない（\(playOff)）・追う方は相手を見る・捕まえても重ならない（45pt 未満 \(playClose) tick）・たいてい捕まえて入れ替わる")
    // 交代するのは本当に追いついた時＝捕まえた時の2匹の間（床の上）が、鼻先がお尻に届く間（friendGap × 1.2＝108pt）まで。
    // ⚠️ 前は「追う方が止まりきる分」だけ手前で捕まえていた＝弟が追った回で中央 189・最大 228pt（画面の上 最大 155pt）
    let caughtFar = swapGaps.joined().filter { !$0.timeout }.map(\.floor).max() ?? 0
    check(caughtFar <= 112 && swapTimeouts == 0, String(format: "追いかけっこで交代するのは本当に追いついた時（捕まえた時の間 床の上 最大 %.0fpt・追いきれずに交代 %d）", caughtFar, swapTimeouts))
    check(breaks >= 20 && slowBreaks == 0, "追いかけっこの途中でカーソルが動いたら、基本は2匹ともすぐ追う（\(breaks) 回・遅れた \(slowBreaks)）")
    check(stareRuns >= 3 && stareRuns * 100 <= (breaks + stareRuns) * 40 && stareShort == 0 && stareNoItch == 0 && stareLate == 0,
          "たまーに2匹そろって目線だけで見て、うずうずしてから走り出す（\(stareRuns)/\(breaks + stareRuns) 回）")

    // 自由行動の間も2匹は一緒にいる：
    // 一仕事（動かして止めたカーソルを端まで押す）の後、止めたまま放っておく＝2匹とも散歩・休んでいる間（追いかけっこ・寝に行く間は除く）の
    // 2匹の間（床の上）・弟が兄と別の方へ歩いて行かないか（兄から 2×friendGap より離れていて、兄から離れる向きへ歩いた tick）。
    var freeTicks = 0, freeFar = 0, togetherTicks = 0, togetherGapSum: CGFloat = 0, strayTicks = 0, youngerWalk = 0, elderWalk = 0, bothWalk = 0, freeClose = 0
    var freeGapSum: CGFloat = 0, freeGapMax: CGFloat = 0
    let gapUnit = CatTuning().friendGap
    // 2匹が同じ動きを同じ時にしない：
    // 2匹とも休んでいる tick のうち同じ動きの tick・弟の動きが変わった回（立ち止まるのは除く＝ついて歩いて兄と一緒に止まるのは数えない）のうち、
    // 兄が同じ動きに変わってから 0.3 秒以内だった回（歩き出しはどの歩き方も同じに見る）。
    var bothRest = 0, sameRest = 0, youngerTurns = 0, syncTurns = 0
    // 自由行動にも性格の差：弟が疲れて休む・兄が振り返って戻る（着いた所の2匹の間）・弟が速足で間を詰める（その間の足の運び）・
    // 兄の方が速い（2匹ともついて歩いている tick の速さ＝弟が間を詰めている間は除く）。
    var tiredRests = 0, returns = 0, arrived = 0, returnsCut = 0, catchUps = 0, returnFar: CGFloat = 0, returnNear = CGFloat.infinity, returnNearScreen = CGFloat.infinity, visitGap: CGFloat = 0, visitGapMax: CGFloat = 0
    var hurryTicks = 0, hurryTrot = 0, hurryRun = 0, paceTicks = 0
    var elderPace: CGFloat = 0, youngerPace: CGFloat = 0
    // 休んでいる兄のしっぽを弟がチョンチョンする：
    // 突いた（前足を伸ばしきった）tick の、弟の前足の先と兄のしっぽの先のずれ（画面の上）・しっぽの先が弟から見て前・横のどこか（チョンと同じ所か）・
    // 画面の上で横に離れているか・その間 兄は動かない。兄の反応＝ビクッ→威嚇（その後カーソルを追わない）／走り出す→追いかけっこ（兄が逃げて弟が追う）。
    var teaseSoonest = Double.infinity, teaseRuns = 0, sleptRuns = 0
    var teases = 0, jolts = 0, teaseHisses = 0, teaseBolts = 0, pokeTicks = 0, pokeMoved = 0
    var pokeGap: CGFloat = 0, pokeForward: ClosedRange<CGFloat>?, pokeSide: CGFloat = 0, pokeApartX = CGFloat.infinity
    var hissSeen = 0, hissChased = 0, boltSeen = 0, boltFled = 0
    var teaseMeows = 0, meowSeen = 0, meowChased = 0, meowMoved = 0, meowAway = 0, meowTicks = 0
    // 反応の間とその後（ビクッから afterWindow 秒）の2匹の体の重なり（画面の上の形＝Silhouette）＝反応ごと（威嚇・にゃー・走り出す）×
    // （ビクッ＝兄が跳ねる間・振り向き〜威嚇・にゃー・その後＝散歩へ戻る（走り出す回は、はじめのいちばん速く逃げる間 bolting））の tick と回。比べに突いている間（ビクッの前）の重なりも出す。
    // （ビクッの間（0.5 秒）は弟が突いていた所から下がり始めたところ＝突いている間と同じく重なる・数えるだけ）
    let afterWindow = 6.0
    var afterTicks = [[Int]](repeating: [0, 0, 0], count: 3), afterHit = [[Int]](repeating: [0, 0, 0], count: 3), afterRuns = [0, 0, 0], afterRunsHit = [0, 0, 0]
    var afterMin = [CGFloat](repeating: .infinity, count: 3), pokeOverlap = 0, pokeOverlapTicks = 0
    for seed in UInt64(1)...30 {
        var g = SplitMix64(seed: seed &* 4513)
        var f = CatFriends([CatBrain(start: CGPoint(x: 400, y: 400), now: 0, seed: seed, tuning: elder),
                            CatBrain(start: CGPoint(x: 560, y: 420), now: 0, seed: seed &+ 1000, tuning: munchkin)], seed: seed &+ 23)
        var cursor = CGPoint(x: 700, y: 450)
        let to = CGPoint(x: CGFloat.random(in: 250...1200, using: &g), y: CGFloat.random(in: 200...700, using: &g))
        var t = 0.0, freeSince: Double?, seenArrived = 0, wasReturning = false, tripArrived = false
        var last = f.cats.map(\.pose.position)
        func kind(_ a: CatAction) -> String { CatAction.gaits.contains(a) ? "walk" : a.rawValue }
        var was = f.cats.map { kind($0.pose.action) }
        var turnedAt: [(kind: String, at: Double)?] = [nil, nil]
        var reaction: (hiss: Bool, meow: Bool, at: Double, seen: Bool, chased: Bool, fled: Bool)?
        var meowAt: CGPoint?
        var pokedElder: CGPoint?, touched = -Double.infinity, wasTeasing = false
        var aftermath: (kind: Int, at: Double, hit: Bool)?
        let n = Int(0.6 * fps)
        for k in 0..<Int(200 * fps) {
            t += 1 / fps
            if k < n { cursor = Run.quantize(CGPoint(x: 700, y: 450).lerp(to, CGFloat(k + 1) / CGFloat(n))) }
            let out = f.step(now: t, pointer: cursor, screens: screens)
            if let w = out.warp { cursor = Run.quantize(w) }
            if f.holder != nil { touched = t }
            if f.teasing, !wasTeasing { teaseSoonest = min(teaseSoonest, t - touched) }
            wasTeasing = f.teasing
            let e = f.cats[0].pose.position, y = f.cats[1].pose.position
            let ve = CGVector(dx: (e.x - last[0].x) * fps, dy: (e.y - last[0].y) * fps)
            let vy = CGVector(dx: (y.x - last[1].x) * fps, dy: (y.y - last[1].y) * fps)
            last = [e, y]
            // しっぽのチョンチョン：突いた tick の前足の先としっぽの先・反応。
            if f.teasing, !f.teaseJolted, f.cats[1].share.pokeAt != nil {
                if let p = pokedElder, p.distance(to: e) > 0.01 { pokeMoved += 1 }
                pokedElder = e
                let yb = f.cats[1].pose
                if yb.action.isPaw, yb.pawExtension >= 1 {
                    pokeTicks += 1
                    let tail = f.cats[0].tuning.tailPoint(at: e, heading: f.cats[0].pose.heading)
                    let tip = CGPoint(x: tail.floor.x, y: tail.floor.y + tail.height * sqrt(1 - tilt * tilt))
                    pokeGap = max(pokeGap, tip.distance(to: CGPoint(x: y.x + yb.pawTip.dx, y: y.y + yb.pawTip.dy)))
                    let yaw = floorYaw(screenHeading: yb.heading, tilt: tilt)
                    let fx = tail.floor.x - y.x, fy = (tail.floor.y - y.y) / tilt
                    let fwd = fx * cos(yaw) + fy * sin(yaw), side = abs(fx * sin(yaw) - fy * cos(yaw))
                    pokeForward = pokeForward.map { min($0.lowerBound, fwd)...max($0.upperBound, fwd) } ?? fwd...fwd
                    pokeSide = max(pokeSide, side)
                    pokeApartX = min(pokeApartX, abs(y.x - e.x))
                }
            } else {
                pokedElder = nil
            }
            if let ev = out.event, ev.hasPrefix("兄がビクッ") {
                reaction = (ev.contains("威嚇"), ev.contains("にゃー"), t, false, false, false)
                aftermath = (ev.contains("威嚇") ? 0 : ev.contains("にゃー") ? 1 : 2, t, false)
                afterRuns[aftermath!.kind] += 1
            }
            if f.teasing, !f.teaseJolted, f.cats[1].share.pokeAt != nil {
                pokeOverlapTicks += 1
                if Silhouette(f.cats[0].pose, tilt: tilt).overlaps(Silhouette(f.cats[1].pose, tilt: tilt)) { pokeOverlap += 1 }
            }
            if var a = aftermath {
                if t - a.at > afterWindow || f.holder != nil {
                    if a.hit { afterRunsHit[a.kind] += 1 }
                    aftermath = nil
                } else {
                    // ビクッ＝ビクッから 0.5 秒（兄が跳ねて、弟が突いていた所から身を引き始める間）・反応＝振り向き〜威嚇・にゃー（startle のまま）・
                    // その後＝兄が散歩へ戻ってから（走り出す回は、はじめの逃げる間だけ）。
                    let E = f.cats[0]
                    let phase = t - a.at < 0.5 ? 0 : (E.mode == .startle || E.mode == .hiss ? 1 : 2)
                    let counted = phase < 2 || a.kind < 2 || f.bolting
                    if counted { afterTicks[a.kind][phase] += 1 }
                    if counted, phase > 0 { afterMin[a.kind] = min(afterMin[a.kind], hypot(e.x - y.x, e.y - y.y)) }
                    if counted, Silhouette(f.cats[0].pose, tilt: tilt).overlaps(Silhouette(f.cats[1].pose, tilt: tilt)) {
                        afterHit[a.kind][phase] += 1
                        if phase > 0 { a.hit = true }
                        if ProcessInfo.processInfo.environment["CATSIM_TEASE"] != nil {
                            print(String(format: "    重なり seed %d t=%.2f（ビクッから %.2f 秒）%@ %@ 兄 %@/%@ (%.0f,%.0f) 向き %.2f 弟 %@/%@ (%.0f,%.0f) 向き %.2f", Int(seed), t, t - a.at,
                                         ["威嚇", "にゃー", "走り出す"][a.kind], ["ビクッ", "反応の間", "その後"][phase],
                                         f.cats[0].mode.rawValue, f.cats[0].pose.action.rawValue, e.x, e.y, f.cats[0].pose.heading,
                                         f.cats[1].mode.rawValue, f.cats[1].pose.action.rawValue, y.x, y.y, f.cats[1].pose.heading))
                        }
                    }
                    aftermath = a
                }
            }
            if var r = reaction {
                if r.meow {
                    // にゃーの間＝兄はその場で動かず、弟の方（奥へは maxUpTilt まで）を向いている。
                    if f.cats[0].pose.action == .meow {
                        r.seen = true
                        meowTicks += 1
                        if let p = meowAt, p.distance(to: e) > 0.01 { meowMoved += 1 }
                        meowAt = e
                        let to = atan2(y.y - e.y, y.x - e.x)
                        let want = sin(to) > sin(f.cats[0].tuning.maxUpTilt) ? (cos(to) >= 0 ? f.cats[0].tuning.maxUpTilt : .pi - f.cats[0].tuning.maxUpTilt) : to
                        let dh = f.cats[0].pose.heading - want
                        if abs(atan2(sin(dh), cos(dh))) > 0.35 { meowAway += 1 }
                    } else {
                        meowAt = nil
                    }
                    if f.cats[0].mode == .chase || f.cats[0].mode == .hiss { r.chased = true }
                } else if r.hiss {
                    if f.cats[0].mode == .hiss { r.seen = true }
                    if f.cats[0].mode == .chase { r.chased = true }
                } else if f.playing, f.playChaser == 1, f.bolting {
                    r.seen = true
                    if f.cats[0].pose.action == .run { r.fled = true }
                }
                reaction = r
                if t - r.at > 4 {
                    if r.meow { meowSeen += r.seen ? 1 : 0; meowChased += r.chased ? 1 : 0 } else if r.hiss { hissSeen += r.seen ? 1 : 0; hissChased += r.chased ? 1 : 0 } else { boltSeen += r.seen ? 1 : 0; boltFled += r.fled ? 1 : 0 }
                    reaction = nil
                }
            }
            let free = f.cats.allSatisfy(\.freeToPlay) && !f.playing && !f.staring && !f.gazing && f.holder == nil
            freeSince = free ? (freeSince ?? t) : nil
            if let w = ProcessInfo.processInfo.environment["CATSIM_STROLLTRACE"]?.split(separator: ","), seed == UInt64(w[0])!, t >= Double(w[1])!, t <= Double(w[2])!, Int(t * fps) % 6 == 0 {
                print(String(format: "      stroll t=%.2f 兄 %@/%@ (%.0f,%.0f) 向き %.2f 弟 %@/%@ (%.0f,%.0f) 間 %.0f 弟へ %@ 待つ %d", t, f.cats[0].mode.rawValue, f.cats[0].pose.action.rawValue, e.x, e.y, f.cats[0].pose.heading,
                             f.cats[1].mode.rawValue, f.cats[1].pose.action.rawValue, y.x, y.y, floorGap(e, y),
                             f.cats[1].share.strollTo.map { String(format: "(%.0f,%.0f)%@", $0.x, $0.y, f.cats[1].share.strollRest == nil ? "" : "休") } ?? "-", f.cats[1].share.strollWait ? 1 : 0))
            }
            let now = f.cats.map { kind($0.pose.action) }
            let walking = now.map { $0 == "walk" }
            for i in 0..<2 where now[i] != was[i] {
                if i == 1, freeSince != nil, now[1] != CatAction.stand.rawValue {
                    youngerTurns += 1
                    if let o = turnedAt[0], o.kind == now[1], t - o.at <= 0.3 {
                        syncTurns += 1
                        if ProcessInfo.processInfo.environment["CATSIM_SYNC"] != nil {
                            print(String(format: "    同じ変わり目 seed %d t=%.2f %@ 兄 %@/%@ 弟 %@/%@ 間 %.0f", Int(seed), t, now[1],
                                         f.cats[0].mode.rawValue, f.cats[0].pose.action.rawValue, f.cats[1].mode.rawValue, f.cats[1].pose.action.rawValue,
                                         floorGap(f.cats[0].pose.position, f.cats[1].pose.position)))
                        }
                    }
                }
                turnedAt[i] = (now[i], t)
            }
            was = now
            // （戻る途中で寝る・遊びに切られた回＝どちらかが自由でなくなった＝着かないのが正しい・別に数える＝寝ると下の guard で飛ばされるのでその前で）
            if f.returnsArrived > seenArrived { tripArrived = true }
            if wasReturning, !f.elderReturning, !tripArrived, !(f.cats[0].freeToPlay && f.cats[1].freeToPlay) { returnsCut += 1 }
            if !wasReturning, f.elderReturning { tripArrived = false }
            wasReturning = f.elderReturning
            guard let since = freeSince else { continue }
            // （そばで休んでいる時だけ＝弟が疲れて休む間に、離れた所の兄がたまたま同じ動きをしているのは、並んで同じことをしているに見えない）
            // （しっぽのチョンチョンの反応の間（ビクッから4秒）は数えない＝にゃー・威嚇の後は兄が散歩へ戻って立ち、弟は兄を見て立って待つ
            //   ＝2匹が向き合って立つ場面で、並んで同じことをしているのとは違う・にゃーを足して 9.6→10.2% に出た）
            if !walking[0], !walking[1], floorGap(e, y) <= 3.5 * gapUnit, reaction == nil {
                bothRest += 1
                if f.cats[0].pose.action == f.cats[1].pose.action { sameRest += 1 }
            }
            let d = floorGap(e, y)
            let yMoving = hypot(vy.dx, vy.dy / tilt) > 25, eMoving = hypot(ve.dx, ve.dy / tilt) > 25
            if d < 45 {
                freeClose += 1
                if ProcessInfo.processInfo.environment["CATSIM_STROLL"] != nil {
                    print(String(format: "    近い seed %d t=%.2f 間 %.0f 兄 %@/%@ 弟 %@/%@", Int(seed), t, d, f.cats[0].mode.rawValue, f.cats[0].pose.action.rawValue,
                                 f.cats[1].mode.rawValue, f.cats[1].pose.action.rawValue))
                }
            }
            if yMoving {
                youngerWalk += 1
                // （兄から離れる向き＝床の上で、兄への向きと歩く向きの内積が負）
                if d > 2 * gapUnit, vy.dx * (e.x - y.x) + vy.dy * (e.y - y.y) / (tilt * tilt) < 0 {
                    strayTicks += 1
                    if ProcessInfo.processInfo.environment["CATSIM_STROLL"] != nil, Int(t * fps) % 30 == 0 {
                        print(String(format: "    別の方へ seed %d t=%.1f 間 %.0f 兄 %@/%@ 弟 %@/%@", Int(seed), t, d, f.cats[0].mode.rawValue, f.cats[0].pose.action.rawValue,
                                     f.cats[1].mode.rawValue, f.cats[1].pose.action.rawValue))
                    }
                }
            }
            // （弟が疲れて休んでいる・兄が戻っている間は、ついて歩く数に入れない）
            let resting = f.youngerTired || f.elderReturning
            if eMoving, !resting { elderWalk += 1; if yMoving { bothWalk += 1 } }
            if f.youngerHurrying {
                hurryTicks += 1
                if f.cats[1].pose.action == .trot { hurryTrot += 1 }
                if f.cats[1].pose.action == .run { hurryRun += 1 }
            } else if eMoving, yMoving, !resting, f.cats[0].strolling {
                paceTicks += 1
                elderPace += hypot(ve.dx, ve.dy / tilt)
                youngerPace += hypot(vy.dx, vy.dy / tilt)
            }
            if f.returnsArrived > seenArrived {
                seenArrived = f.returnsArrived
                arrived += 1
                visitGap += d
                visitGapMax = max(visitGapMax, d)
                if ProcessInfo.processInfo.environment["CATSIM_STROLL"] != nil {
                    print(String(format: "    兄が戻った seed %d t=%.2f 間 %.0f", Int(seed), t, d))
                }
            }
            if let ev = out.event, ProcessInfo.processInfo.environment["CATSIM_STROLL"] != nil, ev.contains("弟") || ev.contains("兄が") {
                print(String(format: "    ★ seed %d t=%.2f %@ 間 %.0f", Int(seed), t, ev, d))
            }
            if out.event == "兄が振り返って弟の所へ戻る" { returnFar = max(returnFar, d); returnNear = min(returnNear, d); returnNearScreen = min(returnNearScreen, e.distance(to: y)) }
            // （2匹とも自由になった直後は、弟が兄の所まで来る間＝間は 6 秒たってから数える。
            // 疲れて休む・兄が戻る・間を詰める間は離れているのが正しい＝離れすぎは数えない・平均も休む・戻る間を除いて見る
            // ＝兄が戻るのを「だいぶ離れてから」にしたら、休む間の離れが全体の平均を押し上げた。
            //   外すと平均が下がる（204→166pt）＝上限も 2.5→2 倍の gapUnit に締めた＝ふだんの散歩で離れていくのを見逃さない）
            guard t - since > 6 else { continue }
            freeTicks += 1
            freeGapSum += d
            freeGapMax = max(freeGapMax, d)
            if !resting { togetherTicks += 1; togetherGapSum += d }
            // （弟は兄より遅い＝兄の後ろの所から strollLag 離されてから速足で詰める＝床の上で約 305pt までは離れていてよい）
            if d > 3.5 * gapUnit, !resting, !f.youngerHurrying { freeFar += 1 }
        }
        // （一度動かして止めたまま寝るまで＝200 秒のうちに兄が寝に行く＝この1回でしっぽのチョンチョンが出たか）
        if f.teases > 0 { teaseRuns += 1 }
        // （寝に行った＝寝ている・寝に行く途中・寝る前のふみふみ・寝る向きへ回る＝200 秒の終わりがふみふみの途中の回もある
        //   ＝seed によっては、ちょうど寝る前のふみふみで終わる）
        // （寝ている兄を弟が起こした回は、200 秒の終わりに起きて遊んでいることがある＝起こした時に寝ていた）
        if f.cats[0].mode == .sleep || (f.cats[0].mode == .wander && !f.cats[0].freeToPlay) || f.nudges > 0 { sleptRuns += 1 }
        teases += f.teases
        jolts += f.teaseJolts
        teaseHisses += f.teaseHisses
        teaseMeows += f.teaseMeows
        teaseBolts += f.teaseBolts
        tiredRests += f.tiredRests
        returns += f.returns
        catchUps += f.catchUps
    }
    print(String(format: "  自由行動の間（一仕事の後・止めたまま 200 秒×30）：2匹の間（床の上）平均 %.0fpt（休む・戻る間を除くと %.0fpt）・最大 %.0fpt・%.0fpt より離れていた %.1f%%（%d tick）・弟が兄から離れる向きへ歩いた %d/%d tick・兄が歩く間に弟も歩いていた %.0f%%・45pt 未満 %d tick",
                 freeGapSum / CGFloat(max(1, freeTicks)), togetherGapSum / CGFloat(max(1, togetherTicks)), freeGapMax, 3.5 * gapUnit, Double(freeFar) / Double(max(1, freeTicks)) * 100, freeTicks,
                 strayTicks, youngerWalk, Double(bothWalk) / Double(max(1, elderWalk)) * 100, freeClose))
    print(String(format: "  自由行動の間に2匹とも休んでいた %d tick のうち同じ動き %.0f%%・弟の動きが変わった %d 回のうち兄と 0.3 秒以内に同じ動きへ %d 回",
                 bothRest, Double(sameRest) / Double(max(1, bothRest)) * 100, youngerTurns, syncTurns))
    check(freeTicks > 0 && freeFar * 100 <= freeTicks * 3 && togetherGapSum / CGFloat(max(1, togetherTicks)) <= 2 * gapUnit && freeClose == 0,
          "自由行動の間も2匹は一緒にいる・重ならない（2匹の間 平均 \(Int(togetherGapSum / CGFloat(max(1, togetherTicks))))pt（休む・戻る間を除く）・\(Int(3.5 * gapUnit))pt より離れていた \(freeFar)/\(freeTicks) tick・45pt 未満 \(freeClose)）")
    check(strayTicks * 100 <= youngerWalk && bothWalk * 10 >= elderWalk * 7,
          "弟は兄と別の方へ散歩に出ない＝兄の後をついて歩く（離れる向きへ \(strayTicks)/\(youngerWalk) tick・兄が歩く間に弟も \(bothWalk)/\(elderWalk)）")
    check(bothRest > 0 && sameRest * 10 <= bothRest && youngerTurns > 0 && syncTurns * 10 <= youngerTurns,
          "休む間の2匹は同じ動きを同じ時にしない（同じ動き \(sameRest)/\(bothRest) tick・同じ変わり目 \(syncTurns)/\(youngerTurns) 回）")
    let ep = elderPace / CGFloat(max(1, paceTicks)), yp = youngerPace / CGFloat(max(1, paceTicks))
    print(String(format: "  自由行動の性格の差（200 秒×30）：弟が疲れて休んだ %d 回・兄が振り返って戻った %d 回（弟のそばに着いた %d・途中で寝る等に切られた %d・戻り始めた時の間 床の上 最小 %.0f〜最大 %.0fpt・画面の上 最小 %.0fpt・着いた所の間 平均 %.0fpt・最大 %.0fpt）・弟が速足で間を詰めた %d 回（その間 速足 %.0f%%・走り %d tick）・2匹ともついて歩く間の速さ 兄 %.0f／弟 %.0f pt/秒（床の上）",
                 tiredRests, returns, arrived, returnsCut, returns > 0 ? returnNear : 0, returnFar, returns > 0 ? returnNearScreen : 0, visitGap / CGFloat(max(1, arrived)), visitGapMax, catchUps,
                 Double(hurryTrot) / Double(max(1, hurryTicks)) * 100, hurryRun, ep, yp))
    check(tiredRests >= 30, "弟が散歩の途中で疲れて休む（\(tiredRests) 回）")
    // （戻るのは「ついてきてると思ってたら、結構後ろで休憩してた」時だけ＝ついて歩く間の離れ方（約 305pt）より十分遠くから＝床の上でも画面の上でも）
    check(returns >= 10 && arrived * 10 >= (returns - returnsCut) * 9 && visitGapMax <= 2 * gapUnit && returnNear >= 500 && returnNearScreen >= 400,
          "兄はだいぶ離れた時だけ振り返って弟の所へ戻る（\(returns) 回・戻り始めた時の間 最小 床の上 \(Int(returnNear))pt・画面の上 \(Int(returnNearScreen))pt・着いた \(arrived)・切られた \(returnsCut)・着いた所の間 最大 \(Int(visitGapMax))pt）")
    // （詰める間の速足の割合は詰め終わりで落とす分（strollEase）があり、乱数の流れで 49〜56% に揺れる・
    //   前の動きのまま乱数の回数だけ増やしても 52%＝半分を下限にすると関係なく落ちる）
    check(catchUps >= 30 && hurryRun == 0 && hurryTrot * 10 >= hurryTicks * 4 && ep >= yp * 1.1,
          "散歩は兄の方が速く、弟は離されたら速足で間を詰める・走らない（\(catchUps) 回・兄 \(Int(ep))／弟 \(Int(yp)) pt/秒）")

    print(String(format: "  しっぽのチョンチョン（200 秒×30）：行った %d 回・兄がビクッとした %d 回（威嚇 %d・走り出す %d）・突いた tick %d：前足の先としっぽの先のずれ 最大 %.2fpt・しっぽの先は弟から見て前 %.1f〜%.1fpt・横 最大 %.1fpt・画面の上で横に 最小 %.0fpt 離れていた・その間に兄が動いた %d tick",
                 teases, jolts, teaseHisses, teaseBolts, pokeTicks, pokeGap, pokeForward?.lowerBound ?? 0, pokeForward?.upperBound ?? 0, pokeSide, pokeApartX, pokeMoved))
    print("  寝るまで放っておいた 30 回のうち、しっぽのチョンチョンが出た \(teaseRuns) 回（兄が寝た・寝に行く途中 \(sleptRuns) 回）")
    print(String(format: "  しっぽをチョンチョンされた兄の反応：威嚇した %d/%d（その後カーソルを追った %d）・にゃー %d/%d（その後カーソルを追った・威嚇した %d・にゃーの %d tick のうち兄が動いた %d・弟の方を向いていない %d）・走り出して弟が追う追いかけっこ %d/%d（走って逃げた %d）",
                 hissSeen, teaseHisses, hissChased, meowSeen, teaseMeows, meowChased, meowTicks, meowMoved, meowAway, boltSeen, teaseBolts, boltFled))
    check(jolts >= 10 && teaseHisses >= 3 && teaseMeows >= 3 && teaseBolts >= 3 && pokeGap <= 0.5 && pokeMoved == 0
          && (pokeForward.map { $0.lowerBound >= munchkin.tapZone.lowerBound - 1 && $0.upperBound <= munchkin.pawFollow } ?? false)
          && pokeSide <= munchkin.pawWide && pokeApartX >= munchkin.friendGap * 0.55,
          "弟が休んでいる兄に追いついてしっぽをチョンチョンする（\(jolts) 回・前足の先はしっぽの先の上・チョンと同じ前足の届く所・兄の真上・真下に立たない）")
    check(hissSeen == teaseHisses && hissChased == 0 && boltSeen == teaseBolts && boltFled == teaseBolts
          && meowSeen == teaseMeows && meowChased == 0 && meowMoved == 0 && meowAway == 0,
          "兄の反応＝ビクッ→振り向いて威嚇（カーソルは追わない）／振り向いてにゃー（その場で弟の方を向いて・カーソルは追わない）／走り出す→そのまま追いかけっこ（兄が逃げて弟が追う）")
    // （兄が座る前に決めて、横向きに座って弟を待つ＝出なかった回は、最後にカーソルに触ったのが遅く（端まで押し終えるまで長い・
    //   また触りに行った）、寝に行くまでに teaseAfterPlay の後の散歩の区切りがほとんど残っていなかった回）
    print(String(format: "  しっぽのチョンチョンの反応の間とその後（ビクッから %.0f 秒）の2匹の体の重なり（画面の上）：威嚇 %d/%d 回（ビクッから 0.5 秒 %d/%d・振り向き〜威嚇 %d/%d・その後 %d/%d tick・その間 最小 %.0fpt）・にゃー %d/%d 回（%d/%d・%d/%d・%d/%d tick・%.0fpt）・走り出す %d/%d 回（%d/%d・-・逃げ始め %d/%d tick・%.0fpt）・（比べ：突いている間 %d/%d tick）",
                 afterWindow, afterRunsHit[0], afterRuns[0], afterHit[0][0], afterTicks[0][0], afterHit[0][1], afterTicks[0][1], afterHit[0][2], afterTicks[0][2], afterMin[0],
                 afterRunsHit[1], afterRuns[1], afterHit[1][0], afterTicks[1][0], afterHit[1][1], afterTicks[1][1], afterHit[1][2], afterTicks[1][2], afterMin[1],
                 afterRunsHit[2], afterRuns[2], afterHit[2][0], afterTicks[2][0], afterHit[2][2], afterTicks[2][2], afterMin[2], pokeOverlap, pokeOverlapTicks))
    // （直す前＝弟は突いた所（床の上で兄から friendGap×0.7）のまま兄を見て、兄はそこで振り向いた＝威嚇・にゃーの間の 9 割・その後の 4〜5 割が重なっていた・
    //   走り出す回は、兄が弟の目の前を横切って逃げる回があった（`CATSIM_TEASE=1` で重なった tick）
    check(afterRuns.allSatisfy { $0 >= 3 } && afterRunsHit.allSatisfy { $0 == 0 } && afterTicks[0][1] > 0 && afterTicks[1][2] > 0 && afterTicks[2][2] > 0,
          "しっぽをチョンチョンされた兄が振り向いて威嚇・にゃーする間とその後・走り出して逃げ始める間に、2匹の体が画面の上で重ならない（重なった回 威嚇 \(afterRunsHit[0])・にゃー \(afterRunsHit[1])・走り出す \(afterRunsHit[2])）")
    check(teaseRuns * 10 >= 30 * 7 && sleptRuns == 30, "寝るまで放っておいても、たいてい1回はしっぽのチョンチョンが出る（\(teaseRuns)/30 回）")
    // （チョンチョンごと出さない）
    check(teaseSoonest >= 45, String(format: "カーソルを端まで押し終えた直後の休憩ではチョンチョンしない（触ってから始めるまで 最短 %.0f 秒）", teaseSoonest))

    // 弟は寝ている所から起きて動き出すまでに時間がかかる：
    // 2匹とも寝た後にカーソルを大きく動かし、寝姿から起き上がり始めるまで（秒）を比べる。その間、弟は目を開けて寝そべっている（groggy）。
    var wakeRuns = 0, wakeGroggy = 0
    var elderWake = 0.0, youngerWake = 0.0, youngerWakeMin = Double.infinity
    for seed in UInt64(1)...12 {
        var f = CatFriends([CatBrain(start: CGPoint(x: 400, y: 400), now: 0, seed: seed, tuning: elder),
                            CatBrain(start: CGPoint(x: 600, y: 420), now: 0, seed: seed &+ 1000, tuning: munchkin)], seed: seed &+ 29)
        var cursor = CGPoint(x: 700, y: 450)
        var t = 0.0, pokeAt: Double?, rose: [Double?] = [nil, nil], groggy = false
        while t < 420 {
            t += 1 / fps
            if pokeAt == nil, t > 200, f.cats.allSatisfy({ $0.mode == .sleep && $0.pose.action.posture == .lying }) { pokeAt = t + 3 }
            if let p = pokeAt, t >= p, t < p + 0.5 { cursor = Run.quantize(CGPoint(x: cursor.x + 600 / CGFloat(fps), y: cursor.y)) }
            let out = f.step(now: t, pointer: cursor, screens: screens)
            if let w = out.warp { cursor = Run.quantize(w) }
            guard let p = pokeAt, t >= p else { continue }
            if f.cats[1].pose.groggy { groggy = true }
            for i in 0..<2 where rose[i] == nil && f.cats[i].pose.action.posture != .lying { rose[i] = t - p }
            if rose.allSatisfy({ $0 != nil }) || t > p + 10 { break }
        }
        guard let a = rose[0], let b = rose[1] else { continue }
        wakeRuns += 1
        if groggy { wakeGroggy += 1 }
        elderWake += a
        youngerWake += b
        youngerWakeMin = min(youngerWakeMin, b - a)
    }
    print(String(format: "  起こしてから起き上がり始めるまで（%d 回）：兄 平均 %.2f 秒・弟 平均 %.2f 秒（兄との差 最小 %.2f 秒）・弟が目を開けて寝そべっていた %d 回",
                 wakeRuns, elderWake / Double(max(1, wakeRuns)), youngerWake / Double(max(1, wakeRuns)), youngerWakeMin, wakeGroggy))
    check(wakeRuns >= 8 && youngerWakeMin >= 0.8 && wakeGroggy == wakeRuns, "弟は寝ている所から起きるのが遅い（\(wakeRuns) 回・兄より最小 \(String(format: "%.2f", youngerWakeMin)) 秒遅い）")

    // 寝るまわり：
    // 止めたまま寝るまで放っておく＝兄が先に寝て、弟は兄の横（画面の上で左右）へ行って、兄と近い向きで寝る・ときどき、くっついて寝る（重ならない）。
    // 寝姿の間＝`CatFriends.sleepEdge`（3D の寝姿の絵で測った幅）・奥と手前の差・向きの差・弟が寝る所へ歩く間に兄の足元へ寄った最小（床の上）。
    // 直す前＝2匹とも止まってから sleepAfter で同時に寝に行き、寝る所は相手から friendGap 離す・向きはそれぞれ。
    var bedRuns = 0, elderFirst = 0, besideRuns = 0, snuggled = 0, overlapped = 0, solo = 0, facedAway = 0
    var beatRuns = 0, beatTicks = 0, beatWrong = 0, beatSlow = 0, beatTop: CGFloat = 0
    // しっぽの上下の始めと終わり＝
    // 兄が寝姿になってから動き出すまで（秒・最大）・弟が座って見る前から動いていた回・弟が寝てから最後に動いた所まで（秒）・その後も動いた tick。
    var beatStart = 0.0, beatBeforeWatch = 0, beatEnds: [Double] = [], beatLate = 0
    var nudges = 0, nudgeTails = 0, nudgeWakes = 0, nudgeChases = 0, nudgeSnoozes = 0, nudgeChaseSeen = 0, nudgeTicks = 0, nudgeMoved = 0, nudgeCursor = 0
    var nudgeGap: CGFloat = 0, nudgeForward: ClosedRange<CGFloat>?, nudgeSide: CGFloat = 0, nudgeResleep: CGFloat = 0, nudgeResleepAction = 0
    var bedEdges: [CGFloat] = [], snuggleEdges: [CGFloat] = [], bedDepth: CGFloat = 0, faceGap: CGFloat = 0, walkNear = CGFloat.infinity, bedLate: [Double] = []
    // 眺めた所と向き＝
    // 弟が座ってしっぽを見始めた tick の弟の向き（顔＝手前寄り・横顔・背中＝奥寄り）・眺めた所（兄の寝姿の真ん中から見た床の上の向き＝8つに分けた区画）・
    // 眺めた所から寝る所へ歩いて寝たか・眺める所が寝る所と同じだった回。直す前＝寝る所（兄の横）で眺めていた＝奥寄りが多かった。
    var watchFace = 0, watchSide = 0, watchBack = 0, watchSectors = [Int](repeating: 0, count: 8), watchApart = 0, watchSame = 0
    // （アプリのマンチカンは棒寝・うつ伏せ寝・ふみふみも持つ＝`tuned(for:)` が model.has で入れる）
    var sleepyMunchkin = munchkin
    sleepyMunchkin.sleepsFlat = true
    sleepyMunchkin.sleepsProne = true
    sleepyMunchkin.kneads = true
    for seed in UInt64(1)...30 {
        let ex = 250 + CGFloat((seed * 37) % 900), ey = 250 + CGFloat((seed * 53) % 400)
        var f = CatFriends([CatBrain(start: CGPoint(x: ex, y: ey), now: 0, seed: seed, tuning: elder),
                            CatBrain(start: CGPoint(x: ex + 200, y: ey + 20), now: 0, seed: seed &+ 1000, tuning: sleepyMunchkin)], seed: seed &+ 41)
        var cursor = CGPoint(x: 700, y: 450)
        var t = 0.0, lay: [Double?] = [nil, nil], snug = false, before = f.bedsides
        var watched = false, watchSeen = false, firstLift: Double?, firstWatch: Double?, lastLift: Double?
        var nudgeFrom: (at: CGPoint, heading: CGFloat, action: CatAction)?, nudgeWoke = false, lastElder: CGPoint?
        while t < 480 {
            t += 1 / fps
            let out = f.step(now: t, pointer: cursor, screens: screens)
            if let w = out.warp { cursor = Run.quantize(w) }
            // 寝ている兄を起こす：突いた tick の前足の先と突く所・兄は寝たまま動かない・起きた兄はカーソルを追わない・寝直す回は同じ所・同じ向き。
            if let ev = out.event {
                if ev.hasPrefix("弟が寝ている兄") { nudgeFrom = (f.cats[0].pose.position, f.cats[0].pose.heading, f.cats[0].pose.action) }
                if ev == "兄がまた寝る", let n = nudgeFrom {
                    let E = f.cats[0].pose
                    nudgeResleep = max(nudgeResleep, E.position.distance(to: n.at), abs(atan2(sin(E.heading - n.heading), cos(E.heading - n.heading))) * 100)
                    if E.action != n.action { nudgeResleepAction += 1 }
                }
                if ev == "追いかけっこ（起こされた兄が追う）" { nudgeChaseSeen += 1 }
                if ProcessInfo.processInfo.environment["CATSIM_NUDGE"] != nil, ev.contains("兄") || ev.contains("追いかけっこ") {
                    print(String(format: "    ★ seed %llu t=%.2f %@", seed, t, ev))
                }
            }
            if f.nudging, !f.nudgeWoke, let tip = f.nudgeTip, f.cats[1].share.pokeAt != nil {
                let e = f.cats[0].pose
                if f.cats[0].mode != .sleep || e.action.posture != .lying || lastElder.map({ $0.distance(to: e.position) > 0.01 }) ?? false { nudgeMoved += 1 }
                lastElder = e.position
                let yb = f.cats[1].pose
                if yb.action.isPaw, yb.pawExtension >= 1 {
                    nudgeTicks += 1
                    var want = tip.floor, h = tip.height
                    // （しっぽ＝寝姿のしっぽの先を、ここで測り直す）
                    if tip.tail { (want, h) = f.cats[0].tuning.tailPoint(at: e.position, heading: e.heading, action: e.action) }
                    let p = CGPoint(x: want.x, y: want.y + h * sqrt(1 - tilt * tilt))
                    nudgeGap = max(nudgeGap, p.distance(to: CGPoint(x: yb.position.x + yb.pawTip.dx, y: yb.position.y + yb.pawTip.dy)))
                    let yaw = floorYaw(screenHeading: yb.heading, tilt: tilt)
                    let fx = want.x - yb.position.x, fy = (want.y - yb.position.y) / tilt
                    let fwd = fx * cos(yaw) + fy * sin(yaw)
                    nudgeForward = nudgeForward.map { min($0.lowerBound, fwd)...max($0.upperBound, fwd) } ?? fwd...fwd
                    nudgeSide = max(nudgeSide, abs(fx * sin(yaw) - fy * cos(yaw)))
                }
            } else {
                lastElder = nil
            }
            if f.nudgeWoke { nudgeWoke = true }
            if nudgeWoke, f.cats[0].mode == .chase || f.cats[0].mode == .notice { nudgeCursor += 1 }
            // しっぽの上下を見る＝兄が寝ていて弟が起きて座っている間だけ・弟の見る先は兄の寝姿のしっぽの先・持ち上げ量は2匹で同じ。
            let eo = out.cats[0].pose, yo = out.cats[1].pose
            if eo.tailLift > 0.01 {
                if firstLift == nil { firstLift = t }
                lastLift = t
            }
            if yo.watchLift != nil, firstWatch == nil { firstWatch = t }
            if eo.tailLift > 0 || yo.watchLift != nil {
                beatTicks += 1
                let tip = f.cats[0].tuning.tailPoint(at: eo.position, heading: eo.heading, action: eo.action).floor
                if f.cats[0].mode != .sleep || eo.action.posture != .lying { beatWrong += 1 }
                if yo.watchLift != nil, f.cats[1].mode != .wander || yo.action != .sit
                    || yo.watchLift != eo.tailLift || yo.lookAt.map({ $0.distance(to: tip) > 0.5 }) ?? true { beatWrong += 1 }
                if eo.tailLift > 0.01, out.cats[0].frameRate < 30 || (yo.watchLift != nil && out.cats[1].frameRate < 30) { beatSlow += 1 }
                beatTop = max(beatTop, eo.tailLift)
                if eo.tailLift > 0.9 { watched = true }
                if !watchSeen, yo.watchLift != nil {
                    watchSeen = true
                    let sn = sin(yo.heading)
                    if sn < -0.3 { watchFace += 1 } else if sn <= 0.35 { watchSide += 1 } else { watchBack += 1 }
                    let span = CatFriends.sleepSpan(eo.action, heading: eo.heading)
                    let a = atan2((yo.position.y - eo.position.y) / tilt, yo.position.x - (eo.position.x + (span.left + span.right) / 2))
                    watchSectors[Int(((a + .pi) / (2 * .pi) * 8).rounded(.down)) % 8] += 1
                    if let b = f.youngerBed {
                        if b.spot.distance(to: yo.position) > 20 { watchApart += 1 } else { watchSame += 1 }
                    }
                    if ProcessInfo.processInfo.environment["CATSIM_BED"] != nil {
                        print(String(format: "    seed %llu t=%.1f 眺める：弟 (%.0f,%.0f) 向き %.2f（sin %.2f）・兄 (%.0f,%.0f) %@", seed, t,
                                     yo.position.x, yo.position.y, yo.heading, sn, eo.position.x, eo.position.y, eo.action.rawValue))
                    }
                }
            }
            if let b = f.youngerBed { snug = b.snuggle }
            for i in 0..<2 where lay[i] == nil && f.cats[i].mode == .sleep && f.cats[i].pose.action.posture == .lying { lay[i] = t }
            // 弟が寝る所へ歩く間（兄は寝ている）に、兄の足元へ寄った最小（床の上）
            if f.cats[0].mode == .sleep, f.cats[1].mode == .wander, CatAction.gaits.contains(f.cats[1].pose.action) {
                walkNear = min(walkNear, floorGap(f.cats[0].pose.position, f.cats[1].pose.position))
            }
            // （弟が寝た後も、しっぽの上下がおしまいになるまで見る）
            if let b = lay[1], lay[0] != nil, t > b + 45 { break }
        }
        if watched { beatRuns += 1 }
        if let a = lay[0], let l = firstLift { beatStart = max(beatStart, l - a) }
        if let l = firstLift, let w = firstWatch, l < w { beatBeforeWatch += 1 }
        if let b = lay[1], let l = lastLift {
            beatEnds.append(l - b)
            if l - b > 25 + 10 { beatLate += 1 }
        }
        nudges += f.nudges
        nudgeTails += f.nudgeTails
        nudgeWakes += f.nudgeWakes
        nudgeChases += f.nudgeChases
        nudgeSnoozes += f.nudgeSnoozes
        guard let a = lay[0], let b = lay[1] else { continue }
        bedRuns += 1
        if a < b { elderFirst += 1 }
        bedLate.append(b - a)
        let E = f.cats[0].pose, Y = f.cats[1].pose
        if f.bedsides > before { besideRuns += 1 } else { solo += 1; continue }
        let edge = CatFriends.sleepEdge((E.position, E.action, E.heading), (Y.position, Y.action, Y.heading))
        if edge < 0 { overlapped += 1 }
        if snug { snuggled += 1; snuggleEdges.append(edge) } else { bedEdges.append(edge) }
        bedDepth = max(bedDepth, abs(E.position.y - Y.position.y))
        faceGap = max(faceGap, abs(atan2(sin(E.heading - Y.heading), cos(E.heading - Y.heading))))
        // （左右反対を向いた＝2匹とも横寄りを向いていて、片方が右・片方が左）
        if cos(E.heading) * cos(Y.heading) < 0, abs(cos(E.heading)) > 0.3, abs(cos(Y.heading)) > 0.3 { facedAway += 1 }
        if ProcessInfo.processInfo.environment["CATSIM_BED"] != nil {
            print(String(format: "    seed %llu：兄 %.0f秒 %@ 向き %.2f (%.0f,%.0f)・弟 %.0f秒 %@ 向き %.2f (%.0f,%.0f)・間 %.0fpt%@",
                         seed, a, E.action.rawValue, E.heading, E.position.x, E.position.y, b, Y.action.rawValue, Y.heading, Y.position.x, Y.position.y, edge, snug ? "（くっついて）" : ""))
        }
    }
    func range(_ v: [CGFloat]) -> String { v.isEmpty ? "-" : String(format: "%.0f〜%.0fpt", v.min()!, v.max()!) }
    print(String(format: "  寝るまで放っておいた %d 回：兄が先に寝た %d 回（弟が寝たのは兄の %.0f〜%.0f 秒後）・弟が兄のそばで寝た %d 回（ひとりで寝た %d）・そのうち、くっついて寝た %d 回・寝姿が重なった %d 回",
                 bedRuns, elderFirst, bedLate.min() ?? 0, bedLate.max() ?? 0, besideRuns, solo, snuggled, overlapped))
    print(String(format: "    寝姿の間（画面の上）：そば %@・くっついて %@・奥と手前の差 最大 %.0fpt・向きの差 最大 %.2f rad（兄が棒寝で横・弟が丸まって手前寄り、の回）・左右反対を向いた %d 回・弟が寝る所へ歩く間に兄の足元へ寄った最小 %.0fpt（床の上）",
                 range(bedEdges), range(snuggleEdges), bedDepth, faceGap, facedAway, walkNear))
    check(bedRuns >= 28 && elderFirst == bedRuns, "眠くなるのは兄が先（\(bedRuns) 回のうち兄が先に寝た \(elderFirst) 回）")
    check(besideRuns >= bedRuns - 1 && overlapped == 0 && bedDepth <= 12, "弟は兄の横で寝る・寝姿が重ならない（そば \(besideRuns)/\(bedRuns)・重なった \(overlapped)）")
    check(snuggled >= 4 && snuggled < besideRuns, "ときどき、くっついて寝る（\(snuggled)/\(besideRuns) 回）")
    let watchRuns = watchFace + watchSide + watchBack
    print(String(format: "    眺めた所と向き（%d 回）：顔 %d・横顔 %d・背中（奥寄り）%d・眺めた所の区画（兄の真ん中から・右から左回りに8つ）%@・寝る所と別の所で眺めた %d（同じ所 %d）",
                 watchRuns, watchFace, watchSide, watchBack, watchSectors.map(String.init).joined(separator: "/"), watchApart, watchSame))
    check(watchRuns >= besideRuns - 2 && watchBack == 0 && watchFace * 2 >= watchRuns && watchSectors.filter({ $0 > 0 }).count >= 4
          && (watchSectors.max() ?? 0) * 2 <= watchRuns,
          "寝ている兄のしっぽを眺める所は回ごとに違い、顔か横顔がこちらを向く（顔 \(watchFace)・横顔 \(watchSide)・背中 \(watchBack)・区画 \(watchSectors.filter { $0 > 0 }.count)）")
    // （上限＝棒寝の奥寄りの端 asin(flatBedUp)≈0.30 と、丸まりの手前寄りの端 −π/2＋curlBedSpread≈−0.82 の差 1.13＝決まりの範囲の端・
    //   起こされた兄が寝直した回（seed 23）にちょうど 1.12 が出た＝前の上限 1.1 は決まりより少し狭かった）
    check(faceGap <= 1.13 && facedAway == 0, String(format: "2匹は近い向きで寝る（向きの差 最大 %.2f rad・左右反対 %d 回）", faceGap, facedAway))
    print(String(format: "  寝ている兄を起こす（30 回のうち）：起こしに行った %d 回（しっぽ %d）・兄が起きた %d・追いかけっこ %d（兄が追う %d）・また寝た %d（同じ所・向きから最大 %.1f・寝姿が変わった %d）・突いた tick %d：前足の先と突く所のずれ 最大 %.2fpt・突く所は弟から見て前 %.1f〜%.1fpt・横 最大 %.1fpt・突く間に兄が動いた・起きた %d tick・起きた兄がカーソルを追った %d tick",
                 nudges, nudgeTails, nudgeWakes, nudgeChases, nudgeChaseSeen, nudgeSnoozes, nudgeResleep, nudgeResleepAction, nudgeTicks, nudgeGap,
                 nudgeForward?.lowerBound ?? 0, nudgeForward?.upperBound ?? 0, nudgeSide, nudgeMoved, nudgeCursor))
    // （しっぽの回は少ない＝CatSim は寝姿のしっぽの先が無く、座った時のしっぽの先（体の後ろ）のまま＝ほとんど体を突く）
    check(nudges >= 6 && nudgeTails >= 1 && nudges - nudgeTails >= 2 && nudgeWakes == nudges && nudgeChases >= 2 && nudgeSnoozes >= 2
          && nudgeChases + nudgeSnoozes == nudgeWakes && nudgeChaseSeen == nudgeChases,
          "ときどき弟が寝ている兄（しっぽ・体）をチョンチョンして起こす→兄は追いかけっこを始めるか、また寝る（\(nudges) 回・追いかけっこ \(nudgeChases)・また寝る \(nudgeSnoozes)）")
    check(nudgeGap <= 0.5 && nudgeMoved == 0 && nudgeCursor == 0 && nudgeResleep <= 0.5 && nudgeResleepAction == 0
          && (nudgeForward.map { $0.lowerBound >= munchkin.tapZone.lowerBound - 1 && $0.upperBound <= munchkin.pawFollow } ?? false) && nudgeSide <= munchkin.pawWide,
          "起こす前足は突く所の上・チョンと同じ前足の届く所・兄は寝たまま突かれる・起きてもカーソルは追わない・寝直すのは同じ所・同じ向き・同じ寝姿")
    // 1匹（kiddy）は寝ていても、しっぽを上下させない・見る相手もいない（今までどおり）。
    var lone = CatFriends([CatBrain(start: CGPoint(x: 600, y: 400), now: 0, seed: 5, tuning: elder)], seed: 46)
    var loneBeat = 0, loneSlept = false
    for k in 1...Int(400 * fps) {
        let out = lone.step(now: Double(k) / fps, pointer: CGPoint(x: 700, y: 450), screens: screens)
        if out.cats[0].pose.tailLift != 0 || out.cats[0].pose.watchLift != nil { loneBeat += 1 }
        if lone.cats[0].mode == .sleep { loneSlept = true }
    }
    print(String(format: "    しっぽの上下を見る：兄のしっぽが上がりきった回 %d/30・見ていた %.0f 秒・決まりどおりでない tick %d・回す回数が 30 未満 %d・1匹の時に上下させた tick %d（1匹は寝た %@）",
                 beatRuns, Double(beatTicks) / fps, beatWrong, beatSlow, loneBeat, loneSlept ? "○" : "×"))
    print(String(format: "    しっぽの上下の始めと終わり：兄が寝姿になってから動き出すまで 最大 %.1f 秒・弟が座って見る前から動いていた %d 回・弟が寝てから最後に動いた所まで %.0f〜%.0f 秒（遅すぎ %d）",
                 beatStart, beatBeforeWatch, beatEnds.min() ?? 0, beatEnds.max() ?? 0, beatLate))
    // （弟が座って見る前から動いていた回は参考＝弟がすぐそばにいた回は、動き出す前に座り終える）
    check(beatStart <= 4 && beatEnds.count >= besideRuns - 2 && (beatEnds.min() ?? 0) >= 15 && beatLate == 0,
          "兄のしっぽは寝始めたらすぐ上下し始め、弟が寝てからしばらくしておしまい（動き出すまで 最大 \(String(format: "%.1f", beatStart)) 秒・弟が寝てから \(String(format: "%.0f〜%.0f", beatEnds.min() ?? 0, beatEnds.max() ?? 0)) 秒）")
    check(beatRuns >= besideRuns - 2 && beatWrong == 0 && beatSlow == 0 && beatTop <= 1,
          "寝ている兄のしっぽが上下し、そばで座っている弟がしっぽの先を見て同じだけ頭を上げ下げする（\(beatRuns)/\(besideRuns) 回・決まりどおりでない \(beatWrong) tick）")
    check(loneSlept && loneBeat == 0, "1匹の時は寝ていても、しっぽを上下させない（\(loneBeat) tick）")
}

// MARK: - S. 自由時間は画面の真ん中も使い、曲がりながら歩く（5c3d）
// 一度動かして止めたまま 175 秒（寝に行く前）・2匹とも自由（散歩・休む・追いかけっこ）の tick の、歩いている間に端から 150pt 以内にいた割合・
// そのうち端に沿って（いちばん近い端と 30° 以内の向きへ）歩いた割合・散歩の行き先に着いた所（1匹／兄）が端から 100pt 以内・真ん中の四角の内側の割合・
// 道が真ん中の四角を通った・曲がった割合。直す前（5c3c）＝実機に近い画面で 端から 150pt 以内 1匹 9%・2匹 27%／着いた所が端から 100pt 以内 5%・40%／
// 真ん中の四角 28%・23%／曲がった 0%（2匹は clearPath が行き先を画面の内側の縁へ押し込んでいた）。
// 追いかけっこ＝動いている tick の端から 150pt 以内・真ん中の四角・逃げる方が決めた逃げる所が縁（端から 100pt 以内）。
// 直す前（逃げる所を画面の内側の縁へ押し込んでいた）＝150pt 以内 17%・17%／真ん中の四角 49%・55%／縁 20%・14%。
// 逃げる道（まっすぐ逃げていた時）＝走っている間 曲がりながら 25%・10%／切り返し 1.2・0.5 回/分／1区切りの道が曲がった 80%・58%。
print("S. 自由時間は画面の真ん中も使い、曲がりながら歩く（1匹・2匹）")
do {
    var munchkin = CatTuning()
    munchkin.runs = false; munchkin.overshootChance = 0; munchkin.windUpChance = 0
    munchkin.walkSpeed *= 0.8; munchkin.stalkSpeed *= 0.8; munchkin.followSpeed *= 0.8; munchkin.runSpeed *= 0.8
    munchkin.asYounger()
    var elder = kittenTuning
    elder.asElder()
    let tilt = CatTuning().floorTilt
    var nearOne = 0.0
    for (name, layout) in [("1440×900+1920×1080", screens),
                           ("実機に近い 2560×1440×2", [CGRect(x: 0, y: 0, width: 2560, height: 1440), CGRect(x: 2560, y: 0, width: 2560, height: 1440)])] {
        for friend in [false, true] {
            var moving = 0, near = 0, along = 0, arrived = 0, arrivedNear = 0
            /// 散歩の行き先に着いた所が真ん中の四角（幅・高さの半分）の内側・道が真ん中の四角を通った・道が曲がった（道の長さ 300pt 以上の回のうち）
            var arrivedMid = 0, crossedMid = 0, long = 0, curved = 0
            var path: [CGPoint] = []
            /// 追いかけっこ（2匹）：動いている tick・そのうち端から 150pt 以内・真ん中の四角の内側／逃げる方が決めた逃げる所・そのうち縁（端から 100pt 以内）
            var playMoving = 0, playNear = 0, playMid = 0, flees = 0, fleeEdge = 0
            /// 逃げる方の道：走っている tick・そのうち 0.5 秒前と進む向きが 0.25 rad より違う（曲がりながら）・切り返し（1.2 rad より・回数）／
            /// 1区切りの逃げた道（床の上 300pt 以上）・そのうち曲がった（弦から道の長さの 5% より横）
            var runTicks = 0, runTurning = 0, cuts = 0, legsLong = 0, legsCurved = 0
            for seed in UInt64(1)...30 {
                var g = SplitMix64(seed: seed &* 4513)
                let s0 = layout[0], start = CGPoint(x: s0.midX - 160, y: s0.midY)
                var brains = [CatBrain(start: start, now: 0, seed: seed, tuning: friend ? elder : kittenTuning)]
                if friend { brains.append(CatBrain(start: CGPoint(x: start.x + 160, y: start.y + 20), now: 0, seed: seed &+ 1000, tuning: munchkin)) }
                var f = CatFriends(brains, seed: seed &+ 23)
                let from = CGPoint(x: s0.midX, y: s0.midY)
                let to = CGPoint(x: CGFloat.random(in: s0.minX + 250...s0.maxX - 250, using: &g), y: CGFloat.random(in: s0.minY + 200...s0.maxY - 200, using: &g))
                var cursor = from, t = 0.0
                var last = f.cats.map(\.pose.position), was = f.cats.map(\.strolling)
                var fleeSeen: CGPoint?
                var legRunner: Int?, legPath: [CGPoint] = [], runHist: [CGPoint] = [], cutting = false
                func closeLeg() {
                    if let a = legPath.first, let b = legPath.last {
                        let ax = b.x - a.x, ay = (b.y - a.y) / tilt, l = legPath.indices.dropFirst().reduce(CGFloat(0)) {
                            $0 + hypot(legPath[$1].x - legPath[$1 - 1].x, (legPath[$1].y - legPath[$1 - 1].y) / tilt) }
                        if l >= 300 {
                            legsLong += 1
                            let c = max(hypot(ax, ay), 1)
                            let off = legPath.map { abs(($0.x - a.x) * ay - ($0.y - a.y) / tilt * ax) / c }.max() ?? 0
                            if off > l * 0.05 { legsCurved += 1 }
                        }
                    }
                    legPath = []; runHist = []; cutting = false
                }
                for k in 0..<Int(175 * fps) {
                    t += 1 / fps
                    if k < 36 { cursor = Run.quantize(from.lerp(to, CGFloat(k + 1) / 36)) }
                    let out = f.step(now: t, pointer: cursor, screens: layout)
                    if let w = out.warp { cursor = Run.quantize(w) }
                    // 逃げる所＝逃げる方の playTo（追う方の playTo は相手の足元＝相手から離れていない）。決め直すたびに1回数える。
                    // 逃げる方の道：区切り（逃げる方が替わる・おしまい）ごとに切る・走っている間だけ向きを見る。
                    let runner = f.playChaser.map { 1 - $0 }
                    if runner != legRunner { closeLeg(); legRunner = runner }
                    if let r = runner {
                        let p = f.cats[r].pose.position
                        let moved = legPath.last.map { hypot(p.x - $0.x, (p.y - $0.y) / tilt) * fps > 25 } ?? false
                        if moved || legPath.isEmpty { legPath.append(p) }
                        if moved {
                            runHist.append(p)
                            if runHist.count > 36 { runHist.removeFirst() }
                            if runHist.count == 36 {
                                let h = runHist
                                let a1 = atan2((h[35].y - h[29].y) / tilt, h[35].x - h[29].x), a0 = atan2((h[5].y - h[0].y) / tilt, h[5].x - h[0].x)
                                let turn = abs(atan2(sin(a1 - a0), cos(a1 - a0)))
                                runTicks += 1
                                if turn > 0.25 { runTurning += 1 }
                                if turn > 1.2, !cutting { cuts += 1 }
                                cutting = turn > 0.8
                            }
                        } else { runHist = [] }
                    }
                    if f.playing, f.cats.count == 2 {
                        let fleeing = f.fleeSpot
                        if let to = fleeing, fleeSeen.map({ hypot($0.x - to.x, $0.y - to.y) > 1 }) ?? true,
                           let s = layout.first(where: { $0.insetBy(dx: -1, dy: -1).contains(to) }) {
                            flees += 1
                            if min(to.x - s.minX, s.maxX - to.x, to.y - s.minY, s.maxY - to.y) < 100 { fleeEdge += 1 }
                        }
                        fleeSeen = fleeing
                    } else { fleeSeen = nil }
                    if k == Int(175 * fps) - 1 { closeLeg() }
                    for i in 0..<f.cats.count {
                        let c = f.cats[i], p = c.pose.position
                        let v = CGVector(dx: p.x - last[i].x, dy: p.y - last[i].y)
                        last[i] = p
                        defer { was[i] = c.strolling }
                        if f.playing, hypot(v.dx, v.dy / tilt) * fps > 25, let s = layout.first(where: { $0.insetBy(dx: -1, dy: -1).contains(p) }) {
                            playMoving += 1
                            if min(p.x - s.minX, s.maxX - p.x, p.y - s.minY, s.maxY - p.y) < 150 { playNear += 1 }
                            if s.insetBy(dx: s.width / 4, dy: s.height / 4).contains(p) { playMid += 1 }
                        }
                        guard c.freeToPlay || f.playing, let s = layout.first(where: { $0.insetBy(dx: -1, dy: -1).contains(p) }) else { continue }
                        let dx = min(p.x - s.minX, s.maxX - p.x), dy = min(p.y - s.minY, s.maxY - p.y)
                        if i == 0, c.strolling { if !was[i] { path = [] }; path.append(p) }
                        if i == 0, was[i], !c.strolling, !f.playing, let a = path.first {
                            arrived += 1
                            if min(dx, dy) < 100 { arrivedNear += 1 }
                            let mid = s.insetBy(dx: s.width / 4, dy: s.height / 4)
                            if mid.contains(p) { arrivedMid += 1 }
                            if path.contains(where: { mid.contains($0) }) { crossedMid += 1 }
                            // 曲がった＝道の途中が、歩き出した所→着いた所の線から床の上で道の長さの 5% より横へ離れた（S 字は出だし 20° で振れ 6%）
                            let ax = p.x - a.x, ay = (p.y - a.y) / tilt, l = hypot(ax, ay)
                            if l >= 300 {
                                long += 1
                                let off = path.map { abs(($0.x - a.x) * ay - ($0.y - a.y) / tilt * ax) / l }.max() ?? 0
                                if off > l * 0.05 { curved += 1 }
                            }
                        }
                        guard hypot(v.dx, v.dy / tilt) * fps > 25 else { continue }
                        moving += 1
                        guard min(dx, dy) < 150 else { continue }
                        near += 1
                        let ang = atan2(abs(v.dy), abs(v.dx))
                        if dy < dx ? ang < .pi / 6 : ang > .pi / 3 { along += 1 }
                    }
                }
            }
            print(String(format: "  %@・%@：歩いている間 端から 150pt 以内 %.0f%%（そのうち端に沿って %.0f%%）・散歩の行き先に着いた所が端から 100pt 以内 %.0f%%・真ん中の四角 %.0f%%（%d 回）・道が真ん中の四角を通った %.0f%%・曲がった %.0f%%（300pt 以上の %d 回）",
                         name, friend ? "2匹" : "1匹", 100 * Double(near) / Double(max(1, moving)), 100 * Double(along) / Double(max(1, near)),
                         100 * Double(arrivedNear) / Double(max(1, arrived)), 100 * Double(arrivedMid) / Double(max(1, arrived)), arrived,
                         100 * Double(crossedMid) / Double(max(1, arrived)), 100 * Double(curved) / Double(max(1, long)), long))
            if friend {
                print(String(format: "  %@・追いかけっこ：動いている間 端から 150pt 以内 %.0f%%・真ん中の四角 %.0f%%（%d tick）・逃げた先が縁（端から 100pt 以内）%.0f%%（%d 回）",
                             name, 100 * Double(playNear) / Double(max(1, playMoving)), 100 * Double(playMid) / Double(max(1, playMoving)), playMoving,
                             100 * Double(fleeEdge) / Double(max(1, flees)), flees))
                print(String(format: "  %@・追いかけっこで逃げる道：走っている間 曲がりながら（0.5 秒前と 0.25 rad より違う向き）%.0f%%（%d tick）・切り返し %.1f 回/分・1区切りの道が曲がった %.0f%%（300pt 以上の %d 回）",
                             name, 100 * Double(runTurning) / Double(max(1, runTicks)), runTicks, Double(cuts) / (Double(runTicks) / fps / 60),
                             100 * Double(legsCurved) / Double(max(1, legsLong)), legsLong))
                check(runTicks > 5000 && Double(runTurning) >= Double(runTicks) * 0.45 && Double(legsCurved) >= Double(legsLong) * 0.85 && cuts > 0,
                      "  └ 追いかけっこで逃げる道は曲がる（走っている間 曲がりながら 45% 以上・1区切りの道の 85% 以上）・ときどき切り返す")
                check(flees > 300 && Double(playNear) <= Double(playMoving) * 0.08 && Double(fleeEdge) <= Double(flees) * 0.05,
                      "  └ 追いかけっこは画面の真ん中で（動いている間 端から 150pt 以内 8% まで・逃げた先が縁 5% まで）")
            }
            let nearShare = Double(near) / Double(max(1, moving))
            if friend {
                check(nearShare <= nearOne + 0.06, String(format: "  └ 2匹でも1匹と同じくらいしか端沿い（150pt 以内）を歩かない（%.0f%%・1匹 %.0f%%）", 100 * nearShare, 100 * nearOne))
            } else { nearOne = nearShare }
            check(arrived > 50 && Double(arrivedNear) <= Double(arrived) * 0.05 && Double(arrivedMid) >= Double(arrived) * 0.5
                  && Double(crossedMid) >= Double(arrived) * 0.8,
                  "  └ 散歩の行き先は真ん中寄り（端から 100pt 以内 5% まで・真ん中の四角 半分以上）・道は真ん中を横切る（8割以上）")
            check(long > 50 && Double(curved) >= Double(long) * 0.7, "  └ 散歩の道は曲がる（300pt 以上の道の 7割以上）")
        }
    }
}

// MARK: - U. 放っておくと寝て、30分くらいで自分で起きて伸びをする

print("U. 寝たまま放っておくと、自分で起きて伸びをしてから自由時間へ（カーソルは動かさない・friend は2匹そろって起きる）")
do {
    // 検算は寝る長さを縮める（ふだんは selfWake＝25〜35 分）
    var quick = kittenTuning
    quick.selfWake = 60...90
    quick.stretches = true
    quick.stretchTime = 4.0
    var woke = 0, stretched = 0, longStretch = 0, resleptEarly = 0, touched = 0, wanderAfter = 0
    var sleptFor: [Double] = []
    for seed in UInt64(1)...8 {
        var r = Run(seed: seed, cursor: CGPoint(x: 700, y: 500), tuning: quick)
        r.run(seconds: 600) { $0.brain.mode == .sleep && $0.brain.pose.action.posture == .lying }
        guard r.brain.mode == .sleep else { check(false, "seed \(seed): 寝なかった（\(r.brain.mode)）"); continue }
        let fell = r.t
        r.run(seconds: 200) { $0.brain.mode != .sleep }
        guard r.brain.mode != .sleep else { continue }
        woke += 1
        sleptFor.append(r.t - fell)
        // 伸び：立ち上がってから stretch・終えたら立って自由時間へ（そのまま寝直さない）
        var sawStretch: (from: Double, to: Double)?
        let wokeAt = r.t
        var resleptAt: Double?
        while r.t < wokeAt + 400 {
            r.tick()
            if r.brain.pose.action == .stretch {
                sawStretch = (sawStretch?.from ?? r.t, r.t)
            }
            if r.brain.mode == .sleep { resleptAt = r.t; break }
            if r.brain.mode != .wander { break }
        }
        if let st = sawStretch {
            stretched += 1
            if st.to - st.from > quick.stretchTime + 0.1 { longStretch += 1 }
        }
        if r.brain.mode == .wander || resleptAt != nil { wanderAfter += 1 }
        // 自分で起きてから sleepAfter より前に寝直していない（カーソルが動いていないので、前はすぐ寝直していた）
        if let a = resleptAt, a - wokeAt < quick.sleepAfter { resleptEarly += 1 }
        touched += r.warps
    }
    check(woke == 8, "8 回とも自分で起きた（\(woke) 回・寝ていた長さ \(sleptFor.map { String(format: "%.0f", $0) }.joined(separator: "・")) 秒＝60〜90 のはず）")
    check(sleptFor.allSatisfy { $0 >= 59 && $0 <= 93 }, "寝ていた長さが selfWake の範囲")
    check(stretched == woke && longStretch == 0, "起きたら伸びを1回（\(stretched)/\(woke)・長すぎた \(longStretch)）")
    check(wanderAfter == woke && resleptEarly == 0, "伸びの後は自由時間・すぐ寝直さない（自由時間 \(wanderAfter)・早すぎる寝直し \(resleptEarly)）")
    check(touched == 0, "カーソルに触らない（\(touched)）")

    // 起きている途中・伸びの途中にカーソルを動かすと、カーソルが先（伸びはやめて気づく）
    var r = Run(seed: 3, cursor: CGPoint(x: 700, y: 500), tuning: quick)
    r.run(seconds: 800) { $0.brain.pose.action == .stretch }
    let atStretch = r.brain.pose.action == .stretch
    r.drag(from: r.cursor, to: CGPoint(x: 900, y: 560), duration: 0.5)
    r.run(seconds: 0.2)
    check(atStretch && r.brain.pose.action != .stretch && r.brain.mode != .wander, "伸びの途中で動かすとカーソルへ（\(r.brain.mode)・\(r.brain.pose.action)）")

    // friend：兄が先に寝て、弟がそばで寝る→どちらかが自分で起きたら、もう1匹も少しして起きて、2匹とも伸び
    var elder = quick
    elder.asElder()
    var younger = quick
    younger.runs = false
    younger.asYounger()
    var pairs = 0, both = 0, bothStretch = 0, gapMax = 0.0
    for seed in UInt64(1)...6 {
        var f = CatFriends([CatBrain(start: CGPoint(x: 300, y: 300), now: 0, seed: seed, tuning: elder),
                            CatBrain(start: CGPoint(x: 460, y: 300), now: 0, seed: seed &+ 1000, tuning: younger)], seed: seed)
        var t = 0.0
        let cursor = CGPoint(x: 700, y: 450)
        var bothAsleep = false
        var wakeTimes: [Double?] = [nil, nil]
        var stretchSeen = [false, false]
        var warps = 0
        while t < 900 {
            t += 1 / fps
            if f.step(now: t, pointer: cursor, screens: screens).warp != nil { warps += 1 }
            if !bothAsleep { bothAsleep = f.cats.allSatisfy(\.asleep); continue }
            for i in 0..<2 {
                if wakeTimes[i] == nil, f.cats[i].mode != .sleep { wakeTimes[i] = t }
                if f.cats[i].pose.action == .stretch { stretchSeen[i] = true }
            }
            if wakeTimes.allSatisfy({ $0 != nil }), t - wakeTimes.compactMap { $0 }.max()! > 15 { break }
        }
        guard bothAsleep else { check(false, "friend seed \(seed): 2匹とも寝なかった"); continue }
        pairs += 1
        if let a = wakeTimes[0], let b = wakeTimes[1] {
            both += 1
            gapMax = max(gapMax, abs(a - b))
        }
        if stretchSeen[0] && stretchSeen[1] { bothStretch += 1 }
        check(warps == 0, "friend seed \(seed): カーソルに触らない")
    }
    check(pairs == 6 && both == pairs, "friend：片方が自分で起きたら、もう1匹も起きる（\(both)/\(pairs)）")
    check(gapMax < 10, String(format: "friend：2匹が起きる間は短い（最大 %.1f 秒）", gapMax))
    check(bothStretch == pairs, "friend：2匹とも伸び（\(bothStretch)/\(pairs)）")
}

// MARK: - D. ぐちゃぐちゃに使っても壊れない

print("D. ランダム操作 50通り × 10分（奇数の seed は子猫＝ドリブルせず跳びかかる）")
var totalWarpViolations = 0
var totalLookAlike = 0
var glideAll: [CatMode: (forward: CGFloat, side: CGFloat, back: CGFloat)] = [:]
var totalFalseMisses = 0
var totalSlid: CGFloat = 0
var totalStartsAway = 0
var totalOff = 0
var maxStep: CGFloat = 0
var maxPawGap: CGFloat = 0
var maxPawGapAt = ""
var modeSeen = Set<CatMode>()
var kneadModesAll = Set<CatMode>(), flatModesAll = Set<CatMode>(), hopModesAll = Set<CatMode>()
var hopGlideAll: (forward: CGFloat, side: CGFloat, back: CGFloat) = (0, 0, 0)
var hissAll = 0
for seed in UInt64(100)..<150 {
    var g = SplitMix64(seed: seed &* 31)
    var r = Run(seed: seed, cursor: CGPoint(x: 800, y: 400), tuning: seed % 2 == 1 ? kittenTuning : CatTuning())
    while r.t < 600 {
        let roll = Double.random(in: 0..<1, using: &g)
        if roll < 0.35 {
            let s = screens.randomElement(using: &g)!
            let to = CGPoint(x: CGFloat.random(in: s.minX...s.maxX - 1, using: &g),
                             y: CGFloat.random(in: s.minY...s.maxY - 1, using: &g))
            r.drag(from: r.cursor, to: to, duration: Double.random(in: 0.05...2, using: &g))
        } else {
            r.run(seconds: Double.random(in: 0.1...(roll < 0.95 ? 20 : 250), using: &g))
        }
        modeSeen.formUnion(r.modes)
    }
    totalWarpViolations += r.warpWhileUserMoved
    kneadModesAll.formUnion(r.actionModes[.knead] ?? [])
    flatModesAll.formUnion(r.actionModes[.sleepFlat] ?? [])
    flatModesAll.formUnion(r.actionModes[.sleepProne] ?? [])
    hopModesAll.formUnion(r.actionModes[.hop] ?? [])
    hopGlideAll.forward += r.hopGlide.forward; hopGlideAll.side += r.hopGlide.side; hopGlideAll.back += r.hopGlide.back
    totalLookAlike += r.lookAlike
    hissAll += r.hissCount
    for (m, g) in r.glide {
        var a = glideAll[m] ?? (0, 0, 0)
        a.forward += g.forward; a.side += g.side; a.back += g.back
        glideAll[m] = a
    }
    totalFalseMisses += r.falseMisses
    totalSlid += r.slid
    totalStartsAway += r.strokeStartsAway
    totalOff += r.offScreen
    maxStep = max(maxStep, r.maxWarpStep)
    if r.maxPawGap > maxPawGap { maxPawGapAt = r.maxPawGapAt }
    maxPawGap = max(maxPawGap, r.maxPawGap)
}
check(totalWarpViolations == 0, "ユーザーが動かした tick にカーソルを動かさない（違反 \(totalWarpViolations)・猫が動かした先と同じ所へ動かされて見分けられない回 \(totalLookAlike)）")
check(totalOff == 0, "猫が画面外に出ない（\(totalOff) tick）")
check(totalSlid < 1, String(format: "歩く動きをしていない時は、体が動かない（滑り %.1fpt）", totalSlid))
check(totalStartsAway == 0, "チョンの出だしは、前足がカーソルの上にある（外れ \(totalStartsAway) 回）")
check(totalFalseMisses == 0, "動かせているのに「warp が効いていない」と数えない（\(totalFalseMisses) 回）")
check(maxStep <= CatTuning().warpStep + 0.01, "1 tick のカーソル移動量が上限以内（最大 \(maxStep)pt）")
check(maxPawGap <= 4, String(format: "カーソルを動かす時、前足の先がカーソルの上にある（ずれ最大 %.1fpt・%@）", maxPawGap, maxPawGapAt))
check(kneadModesAll.subtracting([.wander]).isEmpty && flatModesAll.subtracting([.sleep]).isEmpty,
      "ふみふみは散歩の間・棒寝・うつ伏せ寝は寝ている間だけ＝カーソルと遊んでいる間は出ない（ふみふみ \(kneadModesAll.map(\.rawValue))・棒寝 \(flatModesAll.map(\.rawValue))）")
check(hopGlideAll.forward > 0 && hopModesAll.subtracting([.chase]).isEmpty
      && hopGlideAll.side + hopGlideAll.back <= hopGlideAll.forward * 0.02,
      String(format: "ぴょんこは寄って行く時だけ（%@）・跳ねている間も向いている方へ進む（前 %.0f・横や後ろへ %.1f pt）",
             hopModesAll.map(\.rawValue).description, hopGlideAll.forward, hopGlideAll.side + hopGlideAll.back))
let missing = Set(CatMode.allCases).subtracting(modeSeen)
check(missing.isEmpty, "全状態を通る（未通過: \(missing.map(\.rawValue))）")
for (mode, g) in glideAll.sorted(by: { $0.key.rawValue < $1.key.rawValue }) where g.forward + g.side + g.back > 0 {
    print(String(format: "    体の動き %@: 前 %.0f・横 %.0f・後ろ %.0f pt", mode.rawValue, g.forward, g.side, g.back))
}
do {
    // 足の動きは前へ歩く形しか無い＝向きを変えずに横や後ろへ動くと滑って見える（空振りの行き過ぎ・ビクッは別）。
    // （しがみつき cling は引きずられているので、ここでは数えない）
    let walking: [CatMode] = [.wander, .chase, .pushAway, .dribble, .dash, .carry]
    let f = walking.reduce(CGFloat(0)) { $0 + (glideAll[$1]?.forward ?? 0) }
    let s = walking.reduce(CGFloat(0)) { $0 + (glideAll[$1].map { $0.side + $0.back } ?? 0) }
    check(s <= f * 0.02, String(format: "歩く・走る間、体は向いている方へ進む（横や後ろへ %.1f%%）", s / max(f, 1) * 100))
    let h = glideAll[.hiss] ?? (0, 0, 0)
    check(h.forward + h.back <= h.side * 0.02,
          String(format: "威嚇（\(hissAll) 回）の間は横へだけ動く（横 %.0f・前や後ろ %.1f pt）", h.side, h.forward + h.back))
}

check(noticeSlideTurn < 0.5, String(format: "気づいた時は、足を動かさずに体をカーソルへ回さない（%.2f rad・全部の場面を合わせて）", noticeSlideTurn))
if ProcessInfo.processInfo.environment["CATSIM_TURN"] != nil {
    print("足を動かさずに向きが変わった量（mode/前の動き→動き・多い順）")
    for (k, v) in turnLog.sorted(by: { $0.value.rad > $1.value.rad }).prefix(25) {
        print(String(format: "  %7.1f rad %6d tick  %@", v.rad, v.ticks, k))
    }
}
print(failures == 0 ? "\n全部合格" : "\n\(failures) 件失敗")
exit(failures == 0 ? 0 : 1)
