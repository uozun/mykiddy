import CatCore
import Darwin
import Foundation
import Metal
import simd

/// 負荷の測定（`DESKTOPCAT_BENCH=1`）。画面もカーソルも触らずに、3D の猫をテクスチャへ描いて CPU を測る。
/// 1. 決まった回数/秒で、同じ動き（立つ・歩く）を描き続けた時の CPU
/// 2. 頭脳を仮想のカーソルで本物の時間どおりに走らせ、頭脳が決める回数で描いた時の CPU（状態ごとの内訳つき）＝1匹と2匹（friend）を並べて
/// CPU＝このプロセスの全部のスレッドの使った時間 ÷ 経った時間（100%＝1コアを使いきり）。
@MainActor enum Bench {
    static func run() {
        guard let cat = loadCat(tuning: CatTuning()) else { return }
        let env = ProcessInfo.processInfo.environment
        let seconds = env["BENCH_SECONDS"].flatMap(Double.init) ?? 6
        let scale = env["BENCH_SCALE"].flatMap(Double.init) ?? 2
        let w = Int(cat.frameSize.width * scale), h = Int(cat.frameSize.height * scale)
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: w, height: h, mipmapped: false)
        desc.usage = [.renderTarget]
        desc.storageMode = .private
        guard let tex = cat.device.makeTexture(descriptor: desc) else { return }

        do {
            let m = cat.model.marks(cat.model.sample(.stand, 0))
            let arms = stride(from: 0, to: m.count, by: 2).map { simd_distance(m[$0], m[$0 + 1]) * cat.pointsPerUnit }
            print(String(format: "目印の腕の長さ %.1f〜%.1fpt", arms.min()!, arms.max()!))
        }
        // 温める（読み込み直後の1回目は重い）。
        _ = measure(seconds: 1.5) { t in
            var p = CatPose(position: .zero)
            p.action = .stand
            p.actionTime = t
            cat.update(p, now: t)
            return (30, cat.render(to: tex) ? 1 : 0)
        }

        for (action, rate) in [(CatAction.stand, 30.0), (.stand, 12), (.walk, 30), (.sleep, 4), (.stand, 0)] {
            let r = measure(seconds: seconds) { t in
                if rate > 0 {
                    var p = CatPose(position: .zero)
                    p.action = action
                    p.actionTime = t
                    p.gaitPhase = t * 2 * .pi
                    cat.update(p, now: t)
                    return (rate, cat.render(to: tex) ? 1 : 0)
                }
                return (30, 0)
            }
            let label = rate > 0 ? String(format: "%@ を %.0f回/秒で描く", action.rawValue, rate) : "描かない（30回/秒で起きるだけ）"
            print(String(format: "%@: CPU %.1f%%（描いた %.1f回/秒・1回 %.2fms）", label, r.cpu * 100, r.renders / r.wall,
                         r.renders > 0 ? r.cpuTime / r.renders * 1000 : 0))
        }

        // 頭脳を走らせる＝1匹（kiddy）と2匹（friend＝子猫＋マンチカン）を同じカーソルの動きで並べて測る。
        // BENCH_FRIEND=0＝1匹だけ。
        let total = env["BENCH_BRAIN_SECONDS"].flatMap(Double.init) ?? 60
        brainRun(label: "1匹", cats: [cat], seconds: total, idle: env["BENCH_IDLE"] != nil, size: (w, h))
        if env["BENCH_FRIEND"] != "0", let munchkin = loadCat(tuning: CatTuning(), name: "munchkin", override: false) {
            brainRun(label: "2匹（friend）", cats: [cat, munchkin], seconds: total, idle: env["BENCH_IDLE"] != nil, size: (w, h))
        }
    }

    /// 頭脳を仮想のカーソルで本物の時間どおりに走らせ、頭脳が決める回数で描く（猫ごとに自分のテクスチャへ）。
    /// カーソルはしばらく止まって、時々動く（仕事をしている人のつもり）。idle＝カーソルを動かさない（寝ている間を測る）。
    private static func brainRun(label: String, cats: [CatRenderer], seconds total: Double, idle: Bool, size: (Int, Int)) {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: size.0, height: size.1, mipmapped: false)
        desc.usage = [.renderTarget]
        desc.storageMode = .private
        let texs = cats.compactMap { $0.device.makeTexture(descriptor: desc) }
        guard texs.count == cats.count else { return }
        for c in cats { c.reset() }
        let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900)]
        var rng = SeededRNG(seed: 11)
        var friends = CatFriends(cats.indices.map {
            var tuning = tuned(for: cats[$0])
            if cats.count == 2 { if $0 == 0 { tuning.asElder() } else { tuning.asYounger() } }
            return CatBrain(start: CGPoint(x: 300 + CGFloat($0) * 160, y: 300), now: 0, seed: 7 &+ UInt64($0) * 1000, tuning: tuning)
        })
        var cursor = CGPoint(x: 700, y: 450)
        var move: (from: CGPoint, to: CGPoint, start: Double, length: Double)?
        var nextMove = idle ? Double.infinity : 3.0
        var byMode: [CatMode: (time: Double, renders: Double)] = [:]
        var byAction: [CatAction: (time: Double, renders: Double)] = [:]
        var last = 0.0
        var lastMode = CatMode.wander
        let r = measure(seconds: total) { t in
            if move == nil, t >= nextMove {
                let to = CGPoint(x: .random(in: 100...1340, using: &rng), y: .random(in: 100...800, using: &rng))
                move = (cursor, to, t, .random(in: 0.4...1.2, using: &rng))
            }
            if let m = move {
                let u = min(1, (t - m.start) / m.length)
                cursor = CGPoint(x: (m.from.x + (m.to.x - m.from.x) * u).rounded(.down),
                                 y: (m.from.y + (m.to.y - m.from.y) * u).rounded(.up))
                if u >= 1 {
                    move = nil
                    nextMove = t + .random(in: 2...14, using: &rng)
                }
            }
            let out = friends.step(now: t, pointer: cursor, screens: screens)
            if let w = out.warp { cursor = CGPoint(x: w.x.rounded(.down), y: w.y.rounded(.up)) }
            var drew = 0
            for (i, c) in cats.enumerated() {
                c.update(out.cats[i].pose, now: t)
                if c.render(to: texs[i]) { drew += 1 }
            }
            // 内訳は1匹目（子猫）の状態で
            let first = out.cats[0]
            byMode[lastMode, default: (0, 0)].time += t - last
            byMode[first.mode, default: (0, 0)].renders += Double(drew)
            byAction[first.pose.action, default: (0, 0)].time += t - last
            byAction[first.pose.action, default: (0, 0)].renders += Double(drew)
            last = t
            lastMode = first.mode
            let rate = cats.indices.map { cats[$0].frameRate(brain: out.cats[$0].frameRate) }.max() ?? 30
            return (rate, Double(drew))
        }
        print(String(format: "%@ 頭脳どおり %.0f 秒: CPU %.1f%%（描いた %.1f回/秒・頭脳は %.1f回/秒）", label, total, r.cpu * 100, r.renders / r.wall, r.ticks / r.wall))
        for (mode, v) in byMode.sorted(by: { $0.value.time > $1.value.time }) where v.time > 0 {
            print(String(format: "  %@: %.0f%% の時間・%.1f回/秒", mode.rawValue, v.time / r.wall * 100, v.renders / v.time))
        }
        print("動きごと（おおよそ）")
        for (a, v) in byAction.sorted(by: { $0.value.time > $1.value.time }) where v.time > 0 {
            print(String(format: "  %@: %.0f%% の時間・%.1f回/秒", a.rawValue, v.time / r.wall * 100, v.renders / v.time))
        }
    }

    /// step を本物の時間で回す（返り値＝次までの回数/秒と、描いたか）。
    private static func measure(seconds: Double, _ step: (Double) -> (Double, Double)) -> (cpu: Double, cpuTime: Double, wall: Double, renders: Double, ticks: Double) {
        let t0 = ProcessInfo.processInfo.systemUptime
        let c0 = cpuTime()
        var n = 0.0, ticks = 0.0
        var t = t0
        while t - t0 < seconds {
            let (rate, drew) = step(t - t0)
            n += drew
            ticks += 1
            let next = t + 1 / rate
            while ProcessInfo.processInfo.systemUptime < next {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: max(0.001, next - ProcessInfo.processInfo.systemUptime)))
            }
            t = ProcessInfo.processInfo.systemUptime
        }
        let wall = t - t0
        let used = cpuTime() - c0
        return (used / wall, used, wall, n, ticks)
    }

    private static func cpuTime() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6
            + Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6
    }
}

/// 測るたびに同じカーソルの動きになるように。
struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
