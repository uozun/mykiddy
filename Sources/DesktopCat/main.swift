import AppKit
import ApplicationServices
import CatCore

// アプリ本体。モニターごとに透明・最前面・クリックスルーのウィンドウを1枚ずつ置き、
// その中の猫のレイヤーだけを動かす（ウィンドウを毎フレーム動かすと重い）。
// 猫は 3D（CatRenderer）。モデルが読めない時・DESKTOPCAT_2D=1 の時だけ、仮の 2D シルエット（CatDrawing）で描く。

let debug = ProcessInfo.processInfo.environment["DESKTOPCAT_DEBUG"] == "1"
/// 負荷の測定用。指定するとフレームレートを固定する。
let forcedRate = ProcessInfo.processInfo.environment["DESKTOPCAT_FPS"].flatMap(Double.init)
let force2D = ProcessInfo.processInfo.environment["DESKTOPCAT_2D"] == "1"

func log(_ s: @autoclosure () -> String) {
    if debug { FileHandle.standardError.write(Data((s() + "\n").utf8)) }
}

/// 画面に出す文字＝Mac の言語が日本語なら日本語、ほかは英語。
func tr(_ ja: String, _ en: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("ja") == true ? ja : en
}

/// カーソル位置の取得と移動。移動はポインタを動かすだけで、クリック等のイベントは一切作らない。
enum Pointer {
    static var location: CGPoint { NSEvent.mouseLocation }

    /// AppKit 座標（左下原点）→ Core Graphics 座標（メインディスプレイ左上原点）。単位はどちらもポイント。
    static func warp(to p: CGPoint) -> Bool {
        guard let primary = NSScreen.screens.first else { return false }
        let cg = CGPoint(x: p.x, y: primary.frame.height - p.y)
        let ok = CGWarpMouseCursorPosition(cg) == .success
        // warp 直後にユーザーのマウス操作が一瞬効かなくなるのを防ぐ（すぐ取り返せるように）。
        CGAssociateMouseAndMouseCursorPosition(1)
        return ok
    }
}

/// 猫1匹ぶんの大きさのレイヤー。ここだけを描き直す。
final class CatLayer: CALayer {
    static let size = CGSize(width: 240, height: 190)
    /// レイヤー内での猫の足元（下の端へ押す時は、前足が足元より下＝手前に伸びる）。
    static let anchor = CGPoint(x: 120, y: 50)
    var pose: CatPose?

    override init() {
        super.init()
        bounds = CGRect(origin: .zero, size: Self.size)
        anchorPoint = CGPoint(x: Self.anchor.x / Self.size.width, y: Self.anchor.y / Self.size.height)
        needsDisplayOnBoundsChange = false
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(in ctx: CGContext) {
        guard let pose else { return }
        CatDrawing(ctx: ctx, pose: pose).draw(anchor: Self.anchor)
    }
}

/// 猫のモデル（.app の Resources、無ければ今いるフォルダの assets/models＝`swift run` はリポジトリの一番上で）。
@MainActor
/// bodyPoints＝体長を画面の何 pt にするか（倍率を json でなくこちらで決める＝json に倍率の無い古いモデル）。needs＝無いと読めない動き。
func loadCat(tuning: CatTuning, name: String = "cat", override: Bool = true, bodyPoints: Float? = nil,
             needs: [CatAction] = CatModel.catActions) -> CatRenderer? {
    func url(_ name: String, _ ext: String) -> URL {
        Bundle.main.url(forResource: name, withExtension: ext)
            ?? URL(fileURLWithPath: "assets/models/\(name).\(ext)")
    }
    do {
        // DESKTOPCAT_MODEL＝別の usdz を試す時（負荷の比べ等）。
        // 動きの区間の json は usdz と同じ所の「<名前>-clips.json」（マンチカン＝munchkin.usdz・munchkin-clips.json）。
        if override, let path = ProcessInfo.processInfo.environment["DESKTOPCAT_MODEL"] {
            let usdz = URL(fileURLWithPath: path)
            let json = usdz.deletingLastPathComponent().appendingPathComponent(usdz.deletingPathExtension().lastPathComponent + "-clips.json")
            let model = try CatModel(usdz: usdz, clipsJSON: json, needs: needs)
            return try CatRenderer(model: model, tuning: tuning)
        }
        let model = try CatModel(usdz: url(name, "usdz"), clipsJSON: url("\(name)-clips", "json"), needs: needs)
        return try CatRenderer(model: model, tuning: tuning, scale: bodyPoints.map { $0 / model.info.bodyLength })
    } catch {
        FileHandle.standardError.write(Data("3D の猫を読めなかった（2D で描く）: \(error)\n".utf8))
        return nil
    }
}

/// pawFront で測る時の伸び具合の上限（描く側で胸・首を回す分（aim）が少し上乗せになる＝検算の 0.99 より低く）。
/// 測る範囲は、その場で叩く範囲（外側へ pawWide まで）＝弾いたカーソルをさらに外側へ追う所は、描く側が前足を止める（pawStretchMax）。
let pawFrontLimit: Float = 0.98

/// 頭脳の数値を、3D の猫の大きさに合わせる（歩幅＝足が滑らないように）。
@MainActor
func tuned(for cat: CatRenderer?) -> CatTuning {
    var t = CatTuning()
    guard let cat else { return t }
    let s = CGFloat(cat.pointsPerUnit)
    // 前足の届く距離＝大きさ×モデルの前足（前足の短い猫は届く所が短い）
    t.pawReach = CGFloat(cat.model.info.pawTip.forward) * s
    if let walk = cat.model.info.stride["walk"] { t.walkStride = CGFloat(walk) * s }
    if let trot = cat.model.info.stride["trot"] { t.trotStride = CGFloat(trot) * s }
    if let run = cat.model.info.stride["run"] { t.runStride = CGFloat(run) * s }
    if let hop = cat.model.info.stride["hop"] { t.hopStride = CGFloat(hop) * s }
    if let dribble = cat.model.info.stride["dribble"] { t.dribbleStride = CGFloat(dribble) * s }
    if let cling = cat.model.info.clingTip { t.clingReach = CGFloat(cling.forward) * s }
    // チョンの前への距離＝この猫の前足で測る（子猫の値のままだと、マンチカンの横払いが伸びきってカーソルから外れた）。
    // 前足で追える前の端（pawFollow）が子猫の値より短ければ、構える所（tapReach）・その場で叩く範囲（tapZone）も同じだけ手前へ。
    // 手前を向いた時は、浮かせた前足の高さの分だけさらに縮む（pawFollowDown）。
    // チョンの無い猫（SHEET で別のモデルを見る時）は測らない
    if cat.model.has(.paw), cat.model.has(.pawLeft) {
        let front = cat.pawFront(from: Float(t.tapZone.lowerBound), rights: 2...Float(t.pawWide), limit: pawFrontLimit)
        let short = min(0, CGFloat(front.side) - t.pawFollow)
        t.pawFollow += short
        t.tapReach += short
        t.tapZone = (t.tapZone.lowerBound + short)...(t.tapZone.upperBound + short)
        t.pawFollowDown = CGFloat(front.down)
    }
    // 足の運びの速さ＝猫ごと（歩幅の短い猫を同じ速さで動かすと、足だけ速く回って「早送り」に見える）
    if let v = cat.model.info.speed {
        func set(_ key: String, _ value: inout CGFloat) { if let x = v[key] { value = CGFloat(x) } }
        set("walk", &t.walkSpeed)
        set("stalk", &t.stalkSpeed)
        set("follow", &t.followSpeed)
        set("hop", &t.hopSpeed)
        set("carry", &t.carrySpeed)
        set("carryTrot", &t.carryTrotSpeed)
        set("run", &t.runSpeed)
        set("trotAbove", &t.trotAbove)
        set("runAbove", &t.runAbove)
        set("depthEase", &t.depthEase)
        if let lo = v["wander"], let hi = v["wanderMax"] { t.wanderSpeed = CGFloat(lo)...CGFloat(hi) }
    }
    // 子猫はドリブルしない（あんなに上手にできるわけがない）＝走ってきたら跳びかかって押さえる。
    if cat.model.info.isKitten {
        t.dribbles = false
        t.pounces = cat.model.has(.pounce)
        // 自由行動の時のふみふみ・寝る時の棒寝
        t.kneads = cat.model.has(.knead)
        t.sleepsFlat = cat.model.has(.sleepFlat)
        t.sleepsProne = cat.model.has(.sleepProne)
        // 寄って行く途中のぴょんこ
        t.hops = cat.model.has(.hop)
        // チョンの主役＝肉球の横払い
        t.swipes = cat.model.has(.swipe) && cat.model.has(.swipeLeft)
        // カーソルが急に自分の方へ来た・周りでかちゃかちゃ動かされた時の威嚇とイカ耳
        t.hisses = cat.model.has(.hiss)
        // 止まったカーソルを、チョンの代わりにたまにくわえて少し運ぶ
        t.carries = cat.model.has(.carry) && cat.model.has(.carryPick) && cat.model.mouth(cat.model.sample(.carry, 0)) != nil
    }
    // 走らない猫（マンチカン）＝遠くへも速足で急ぐ・走ってきた勢いで出る動き（跳びかかり・追い越し・足踏みからのダッシュ）も無し。
    // ⚠️ 確率を 0 にして切る（乱数は今までどおり引く）
    if cat.model.info.runs == false {
        t.runs = false
        t.pounces = false
        t.overshootChance = 0
        t.windUpChance = 0
    }
    // 口先（高さは画面の上へ＝見下ろす角度の分だけ縮む）
    let up = sqrt(1 - t.floorTilt * t.floorTilt) * s
    if let tip = cat.model.info.carryTip {
        t.carryTip = CarryTip(forward: CGFloat(tip.forward) * s, right: CGFloat(tip.right) * s, up: CGFloat(tip.up) * up)
    }
    // 座っている時のしっぽの先（friend で弟がチョンチョンする所）＝sit の最後の骨（Tail_4）から、その骨の向きへ半分先
    // （骨の付け根はしっぽの先の手前・Tail_3→Tail_4 の長さの半分だけ先へ）。
    if cat.model.has(.sit), cat.model.tail.count >= 6 {
        let j = cat.model.sample(.sit, 0)
        let a = cat.model.position(j, cat.model.tail[4]), b = cat.model.position(j, cat.model.tail[5])
        let tip = b + (b - a) * 0.5
        t.tailTip = CarryTip(forward: CGFloat(tip.z) * s, right: CGFloat(-tip.x) * s, up: CGFloat(tip.y) * up)
    }
    // ウィンドウの上の縁から覗く時の前足の先＝伏せ（crouch）の両前足の指の付け根の真ん中（チョンの前足の先と同じ骨）。
    // 頭脳はここが縁の線に来る所に手前向きで伏せる。
    if cat.model.has(.crouch) {
        let j = cat.model.sample(.crouch, 0)
        let tip = (cat.model.position(j, cat.model.rightLeg.toe) + cat.model.position(j, cat.model.leftLeg.toe)) * 0.5
        t.peekTip = CarryTip(forward: CGFloat(tip.z) * s, right: CGFloat(-tip.x) * s, up: CGFloat(tip.y) * up)
    }
    // 寝姿ごとのしっぽの先（同じ測り方・friend で弟が寝ている兄のしっぽの上下を見る所）。
    if cat.model.tail.count >= 6 {
        for a in [CatAction.sleep, .sleepFlat, .sleepProne] where cat.model.has(a) {
            let j = cat.model.sample(a, 0)
            let ta = cat.model.position(j, cat.model.tail[4]), tb = cat.model.position(j, cat.model.tail[5])
            let tip = tb + (tb - ta) * 0.5
            t.sleepTailTips[a] = CarryTip(forward: CGFloat(tip.z) * s, right: CGFloat(-tip.x) * s, up: CGFloat(tip.y) * up)
        }
    }
    if let path = cat.model.info.carryPath?.points, !path.isEmpty {
        t.carryPath = path.map { CarryTip(forward: CGFloat($0.forward) * s, right: CGFloat($0.right) * s, up: CGFloat($0.up) * up) }
    }
    if let carry = cat.model.info.stride["carry"] { t.carryStride = CGFloat(carry) * s }
    if let trot = cat.model.info.stride["carryTrot"] { t.carryTrotStride = CGFloat(trot) * s }
    t.carryTrots = cat.model.has(.carryTrot)
    if cat.model.has(.hiss) { t.hissTime = cat.model.duration(.hiss) }
    t.meows = cat.model.has(.meow)
    if t.meows { t.meowTime = cat.model.duration(.meow) }
    t.stretches = cat.model.has(.stretch)
    if t.stretches { t.stretchTime = cat.model.duration(.stretch) }
    // 自分で起きるまで（すぐ確かめる用＝DESKTOPCAT_WAKE=秒・ふだんは 30 分くらい）
    if let w = ProcessInfo.processInfo.environment["DESKTOPCAT_WAKE"].flatMap(Double.init), w > 0 { t.selfWake = w...w }
    if cat.model.has(.pounce) { t.pounceTime = cat.model.duration(.pounce) }
    if let tap = cat.model.info.dribbleTaps?.taps.first(where: { $0.paw == "R" }) {
        t.dribbleTapForward = CGFloat(tap.forward) * s
        t.dribbleTapRight = CGFloat(tap.right) * s
    }
    return t
}

/// モニター1枚を覆う透明・最前面・クリックスルーのウィンドウ。中身は猫ごとのレイヤーだけ。
/// ウィンドウ自体は動かさない（毎フレーム動かすと WindowServer とのやり取りで重い）。
@MainActor
final class Overlay {
    let window: NSWindow
    let frame: CGRect
    /// 猫ごと（並びは AppDelegate の猫の並びと同じ）。3D は Metal のレイヤー・読めない時は仮の 2D。
    private let cats: [(layer: CALayer, renderer: CatRenderer?)]
    private let view: NSView
    private let scale: CGFloat

    init(screen: NSScreen, renderers: [CatRenderer?]) {
        frame = screen.frame
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true // クリックスルー
        // Dock より上。メニューバーとメニューは猫より上に残す。
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        self.view = view
        scale = screen.backingScaleFactor
        cats = renderers.map { renderer in
            let l: CALayer
            if let renderer {
                l = renderer.makeLayer(scale: screen.backingScaleFactor)
            } else {
                l = CatLayer()
                l.contentsScale = screen.backingScaleFactor
            }
            l.isHidden = true
            view.layer?.addSublayer(l)
            return (l, renderer)
        }
        window.contentView = view
        window.setFrame(frame, display: false)
        window.orderFrontRegardless()
    }

    /// 猫がこのモニターにかかっていれば、位置を合わせて描き直す（poses は猫の並びの順）。
    /// 3D は、先に renderer.update(pose) を済ませておく（モニターをまたぐ時は同じ姿勢を2枚に描く）。
    /// 奥（画面の上）にいる猫ほど後ろに描く。
    func show(_ poses: [CatPose]) {
        for (cat, pose) in zip(cats, poses) {
            let size = cat.renderer?.frameSize ?? CatLayer.size
            let reach = frame.insetBy(dx: -size.width, dy: -size.height)
            let visible = reach.contains(pose.position)
            cat.layer.isHidden = !visible
            guard visible else { continue }
            cat.layer.position = CGPoint(x: (pose.position.x - frame.minX).rounded(), y: (pose.position.y - frame.minY).rounded())
            cat.layer.zPosition = -pose.position.y
            if let renderer = cat.renderer, let metal = cat.layer as? CAMetalLayer {
                renderer.render(into: metal)
            } else if let flat = cat.layer as? CatLayer {
                flat.pose = pose
                flat.setNeedsDisplay()
            }
        }
    }

    func close() { window.close() }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var overlays: [Overlay] = []
    /// 猫たち（1匹＝kiddy も2匹＝friend も同じ CatFriends を通す）。renderers・names は同じ並び。
    private var friends: CatFriends!
    private var renderers: [CatRenderer?] = []
    private var names: [String] = []
    private var timer: Timer?
    private var rate: Double = 0
    private var statusItem: NSStatusItem!
    private var pushItem: NSMenuItem!
    private var lastModes: [CatMode?] = []
    /// 覗けるかもしれないウィンドウ（2匹の時だけ・`windowEvery` 秒ごとに読む）。
    private var windows: [PeekWindow] = []
    private var windowsAt = -Double.infinity
    private static let windowEvery = 0.25
    /// ミュージックで再生中は2匹でゆらゆら＝再生の状態を聞く・ウィンドウと一緒に読んで頭脳へ（2匹の時だけ）。
    private let music = MusicWatch()
    private var musicEdge: MusicEdge?
    private var musicWhy = ""

    /// 何匹で遊ぶか（メニューで選ぶ・次の起動でも覚えておく）。kiddy＝1匹（モデルの名前＝cat（子猫）・munchkin（マンチカン））・friend＝2匹。
    /// UserDefaults：mode＝kiddy／friend・cat＝kiddy の猫。
    private static let kiddy = [(tr("子猫", "Kitten"), "cat"), (tr("マンチカン", "Munchkin"), "munchkin")]
    private static let friendCats = ["cat", "munchkin"]
    private var choice: String = {
        let d = UserDefaults.standard
        if d.string(forKey: "mode") == "friend" { return "friend" }
        let cat = d.string(forKey: "cat") ?? "cat"
        return AppDelegate.kiddy.contains { $0.1 == cat } ? cat : "cat"
    }()
    private var choiceItems: [NSMenuItem] = []
    // カーソル移動が黙って効いていない（権限が無い等）のを見つけるため。
    private var lastWarp: (from: CGPoint, to: CGPoint)?
    private var warpMisses = 0
    private var guideShown = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // カーソルを動かした（warp）直後、OS は既定で 0.25 秒ほどユーザーのマウスの動きを止める。
        // 続けて動かす（ドリブル）と、その間ずっとユーザーがカーソルを取り返せない（歩きチョンで端に着くまで操作できなかった）。
        // 止める間を 0 にする（入力は作らない＝止める間の設定だけ）。warp ごとの CGAssociateMouseAndMouseCursorPosition と合わせて。
        CGEventSource(stateID: .combinedSessionState)?.localEventsSuppressionInterval = 0
        let main = NSScreen.screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        // （モデルが読めなかった猫は 2D で描く）
        makeCats(choice, at: [CGPoint(x: main.midX - 200, y: main.minY + 140)], push: true)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { [weak self] in self?.makeOverlays() }
        }
        makeMenu()
        schedule(rate: 30)
    }

    /// 猫たちを作る（起動時とメニューで選んだ時）＝モデルを読み、頭脳をその猫の数値（速さ・歩幅・走るか等）で作る。
    /// spots＝前にいた所（同じ猫はそこから・増えた猫は1匹目の横から）。切り替えで読めないモデルがあれば作り直さない（false）。
    @discardableResult
    private func makeCats(_ choice: String, at spots: [CGPoint], keep previous: [String: CGPoint] = [:], push: Bool) -> Bool {
        let list = choice == "friend" ? Self.friendCats : [choice]
        // DESKTOPCAT_MODEL（別の usdz を試す）は1匹の時だけ。
        let loaded = force2D ? list.map { _ in nil } : list.map { loadCat(tuning: CatTuning(), name: $0, override: list.count == 1) }
        if !force2D, loaded.contains(where: { $0 == nil }), !renderers.isEmpty { return false }
        let first = spots.first ?? .zero
        let screens = NSScreen.screens.map(\.frame)
        let now = ProcessInfo.processInfo.systemUptime
        let brains = list.indices.map { i -> CatBrain in
            var start = previous[list[i]] ?? (previous.isEmpty && i < spots.count ? spots[i] : CGPoint(x: first.x + CGFloat(i) * 160, y: first.y))
            if let s = screens.first(where: { $0.contains(first) })?.insetBy(dx: 60, dy: 40) {
                start = CGPoint(x: min(max(start.x, s.minX), s.maxX), y: min(max(start.y, s.minY), s.maxY))
            }
            var tuning = tuned(for: loaded[i])
            // 兄弟の性格は friend の時だけ（1匹の時は今までどおり）＝並びの先が兄（子猫）・次が弟（マンチカン）。
            if list.count == 2 { if i == 0 { tuning.asElder() } else { tuning.asYounger() } }
            return CatBrain(start: start, now: now, seed: UInt64.random(in: 0...UInt64.max), tuning: tuning)
        }
        renderers = loaded
        names = list
        friends = CatFriends(brains, seed: UInt64.random(in: 0...UInt64.max))
        friends.pushEnabled = push
        // 縁で覗く時に居続ける上限（秒）＝`defaults write app.mykiddy peekStay 30`・無ければずっと居る（今の既定）。
        if let stay = (UserDefaults.standard.object(forKey: "peekStay") as? NSNumber)?.doubleValue, stay > 0 { friends.peekStayLimit = stay }
        lastModes = Array(repeating: nil, count: list.count)
        makeOverlays()
        return true
    }

    /// モニターの数や配置が変わったら作り直す。
    private func makeOverlays() {
        overlays.forEach { $0.close() }
        overlays = NSScreen.screens.map { Overlay(screen: $0, renderers: renderers) }
    }

    private func makeMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.title = "🐈‍⬛"
        let menu = NSMenu()
        pushItem = NSMenuItem(title: tr("カーソルにちょっかいを出す", "Let cats touch the cursor"),action: #selector(togglePush), keyEquivalent: "")
        pushItem.target = self
        pushItem.state = .on
        menu.addItem(pushItem)
        menu.addItem(.separator())
        func add(_ title: String, _ name: String) {
            let item = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = name
            item.state = name == choice ? .on : .off
            item.isEnabled = !force2D
            menu.addItem(item)
            choiceItems.append(item)
        }
        menu.addItem(.sectionHeader(title: tr("1匹（kiddy）", "One cat (kiddy)")))
        for (title, name) in Self.kiddy { add(title, name) }
        menu.addItem(.sectionHeader(title: tr("2匹（friend）", "Two cats (friend)")))
        add(tr("子猫とマンチカン", "Kitten & Munchkin"), "friend")
        menu.addItem(.separator())
        let quit = NSMenuItem(title: tr("終了", "Quit"),action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
    }

    @objc private func togglePush() {
        friends.pushEnabled.toggle()
        pushItem.state = friends.pushEnabled ? .on : .off
        warpMisses = 0
    }

    /// 1匹（子猫・マンチカン）／2匹（friend）を選ぶ＝猫たちを作り直す（今いる所から始め直す）。
    @objc private func choose(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, name != choice else { return }
        var previous: [String: CGPoint] = [:]
        for (i, n) in names.enumerated() { previous[n] = friends.cats[i].pose.position }
        let spots = friends.cats.map(\.pose.position)
        guard makeCats(name, at: spots, keep: previous, push: friends.pushEnabled) else { return }
        choice = name
        let d = UserDefaults.standard
        let together = name == "friend"
        d.set(together ? name : "kiddy", forKey: "mode")
        if !together { d.set(name, forKey: "cat") }
        choiceItems.forEach { $0.state = ($0.representedObject as? String) == name ? .on : .off }
        lastWarp = nil
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func schedule(rate newRate: Double) {
        timer?.invalidate()
        rate = newRate
        let t = Timer(timeInterval: 1 / newRate, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.tick() }
        }
        t.tolerance = 0.1 / newRate
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let pointer = Pointer.location
        let screens = NSScreen.screens.map(\.frame)

        // OS が整数に切り捨てて元の位置に戻る warp は、効いていないとは数えない（warpMustMove）。
        if let last = lastWarp, warpMustMove(from: last.from, to: last.to) {
            if pointer.distance(to: last.from) < 0.5 {
                warpMisses += 1
                log("warp が効いていない？ from=\(last.from) to=\(last.to) now=\(pointer) misses=\(warpMisses)")
            } else if pointer.distance(to: last.to) < 1.5 {
                warpMisses = 0
            }
        }
        lastWarp = nil

        if names.count == 2, now - windowsAt >= Self.windowEvery {
            windowsAt = now
            let scan = WindowList.scan()
            let read = WindowList.peekWindows(scan)
            if read != windows {
                windows = read
                log(String(format: "%.2f  ", now) + WindowList.describe(read))
            }
            let (edge, why) = music.edge(scan)
            if edge != musicEdge || (edge == nil && why != musicWhy) {
                musicEdge = edge
                musicWhy = why
                log(String(format: "%.2f  ", now) + MusicWatch.describe(edge, why: why))
            }
        } else if names.count != 2, !windows.isEmpty || musicEdge != nil {
            windows = []
            musicEdge = nil
        }
        let out = friends.step(now: now, pointer: pointer, screens: screens, windows: windows, music: musicEdge)
        if let e = out.event { log(String(format: "%.2f  friend: %@", now, e)) }

        if let w = out.warp, w.distance(to: pointer) > 0.01 {
            lastWarp = (pointer, w)
            if !Pointer.warp(to: w) {
                warpMisses += 1
                log("CGWarpMouseCursorPosition が失敗")
            }
        }
        if warpMisses >= 3 && friends.pushEnabled {
            friends.pushEnabled = false
            pushItem.state = .off
            showPermissionGuide()
        }

        for (i, o) in out.cats.enumerated() where o.mode != lastModes[i] {
            log(String(format: "%.2f  %@ %@ → %@  cat=(%.0f,%.0f) cursor=(%.0f,%.0f)",
                       now, names[i], lastModes[i]?.rawValue ?? "-", o.mode.rawValue,
                       o.pose.position.x, o.pose.position.y, pointer.x, pointer.y))
            lastModes[i] = o.mode
        }
        // 子猫たちの絵を今の姿勢に（⚠️ これが無いと、正面を向いたまま滑る）。
        for (renderer, o) in zip(renderers, out.cats) { renderer?.update(o.pose, now: now) }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        overlays.forEach { $0.show(out.cats.map(\.pose)) }
        CATransaction.commit()

        let wanted = forcedRate ?? zip(renderers, out.cats).map { $0?.frameRate(brain: $1.frameRate) ?? $1.frameRate }.max() ?? 30
        if wanted != rate { schedule(rate: wanted) }
    }

    /// カーソルを動かせない時だけ、分かりやすく案内する。
    private func showPermissionGuide() {
        guard !guideShown else { return }
        guideShown = true
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = tr("猫がカーソルを動かせませんでした", "The cat couldn’t move the cursor")
        alert.informativeText = tr("""
        macOS の許可が必要かもしれません。
        「システム設定」→「プライバシーとセキュリティ」→「アクセシビリティ」で MyKiddy をオンにしてから、\
        メニューバーの 🐈‍⬛ で「カーソルにちょっかいを出す」をもう一度オンにしてください。

        （このアプリはカーソルを少し動かすだけで、クリックやキー入力は一切しません）
        """, """
        macOS may need your permission.
        Turn on MyKiddy in System Settings → Privacy & Security → Accessibility, then click 🐈‍⬛ in the menu bar \
        and turn on “Let cats touch the cursor” again.

        (This app only moves the cursor a little. It never clicks or types.)
        """)
        alert.addButton(withTitle: tr("設定を開く", "Open Settings"))
        alert.addButton(withTitle: tr("あとで", "Later"))
        if alert.runModal() == .alertFirstButtonReturn {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
    }
}

private extension CGPoint {
    func distance(to o: CGPoint) -> CGFloat { hypot(o.x - x, o.y - y) }
}

if ProcessInfo.processInfo.environment["DESKTOPCAT_BENCH"] == "1" {
    MainActor.assumeIsolated { Bench.run() }
    exit(0)
}

if ProcessInfo.processInfo.environment["DESKTOPCAT_PAWCHECK"] == "1" {
    MainActor.assumeIsolated { PawCheck.run() }
    exit(0)
}

if let film = ProcessInfo.processInfo.environment["DESKTOPCAT_FILM"] {
    MainActor.assumeIsolated { Film.run(to: film) }
    exit(0)
}

if let sheet = ProcessInfo.processInfo.environment["DESKTOPCAT_SHEET"] {
    MainActor.assumeIsolated {
        // 動きの揃っていないモデルも描く＝あるものだけ並べる（PoseSheet3D が model.has で選ぶ）
        if !force2D, let cat = loadCat(tuning: CatTuning(), needs: [.stand]) {
            PoseSheet3D.render(cat, to: sheet)
        } else {
            PoseSheet.render(to: sheet)
        }
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()

/// 検算：頭脳を仮想のカーソルで走らせ、カーソルを動かした瞬間に「描いた前足」がカーソルの上にあるかを数える。
@MainActor enum PawCheck {
    static func run() {
        guard let cat = loadCat(tuning: CatTuning()) else { return }
        if ProcessInfo.processInfo.environment["PAWCHECK_SCENE"] == "circle" {
            chase(cat, circle: true)
            return
        }
        if ProcessInfo.processInfo.environment["PAWCHECK_DEBUG"] != nil {
            for swipe in cat.model.has(.swipe) ? [false, true] : [false] {
                print("右の前足の伸び具合（\(swipe ? "横払い" : "つま先")・行＝前 pt・列＝右 pt）")
                print("      " + stride(from: -20, through: 20, by: 4).map { String(format: "%6d", $0) }.joined())
                for f in stride(from: 20, through: 48, by: 2) {
                    let row = stride(from: -20, through: 20, by: 4).map {
                        String(format: "%6.2f", cat.reachRatio(left: false, swipe: swipe, forward: Float(f), right: Float($0)))
                    }
                    print(String(format: "%4d  ", f) + row.joined())
                }
            }
            let t = tuned(for: cat)
            let front = cat.pawFront(from: Float(CatTuning().tapZone.lowerBound), rights: 2...Float(CatTuning().pawWide), limit: pawFrontLimit)
            print(String(format: "前足で追える前の端（この猫の前足で測った値）奥・横向き %.1fpt・真下を向くと −%.1fpt → pawFollow %.1f（手前向きで −%.1f）・tapReach %.1f・tapZone %.1f〜%.1f",
                         front.side, front.down, t.pawFollow, t.pawFollowDown, t.tapReach, t.tapZone.lowerBound, t.tapZone.upperBound))
            print(String(format: "立ち姿の前足の先 前 %.1fpt・前足の届く距離 pawReach %.1fpt", cat.standingPawForward, t.pawReach))
            print("伸ばしきった時の指の付け根の高さ（pt）: " + ([.paw, .pawLeft, .swipe, .swipeLeft] as [CatAction]).filter { cat.model.has($0) }
                .map { String(format: "%@ %.1f", $0.rawValue, cat.pawTipHeight($0)) }.joined(separator: "・"))
        }
        let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900)]
        // カーソルの動かし方は毎回変える（seed を出す＝PAWCHECK_SEED に入れると同じ回を出し直せる）。
        let seed = UInt64(ProcessInfo.processInfo.environment["PAWCHECK_SEED"] ?? "") ?? UInt64.random(in: 1...999_999)
        print("カーソルの seed \(seed)（PAWCHECK_SEED で同じ回を出し直せる）")
        var rng = SplitMix64(seed: seed)
        var brain = CatBrain(start: CGPoint(x: 300, y: 300), now: 0, seed: 7, tuning: tuned(for: cat))
        var cursor = CGPoint(x: 700, y: 450)
        var t = 0.0
        var gaps: [String: [CGFloat]] = [:]
        var exts: [CGFloat] = []
        for _ in 0..<40 {
            let target = CGPoint(x: .random(in: 100...1340, using: &rng), y: .random(in: 100...800, using: &rng))
            let moveTicks = Int.random(in: 30...90, using: &rng)
            let start = cursor
            for k in 0..<(moveTicks + 60 * 10) {
                t += 1 / 60
                if k < moveTicks {
                    let u = CGFloat(k + 1) / CGFloat(moveTicks)
                    cursor = CGPoint(x: (start.x + (target.x - start.x) * u).rounded(.down), y: (start.y + (target.y - start.y) * u).rounded(.up))
                }
                let out = brain.step(now: t, pointer: cursor, screens: screens)
                cat.update(out.pose, now: t)
                if ProcessInfo.processInfo.environment["PAWCHECK_DEBUG"] != nil, out.pose.action.isPaw,
                   out.pose.pawExtension >= 1, cat.lastReach.ratio > Float(ProcessInfo.processInfo.environment["PAWCHECK_RATIO"] ?? "") ?? 0.99 {
                    let r = cat.lastReach
                    let yaw = floorYaw(screenHeading: out.pose.heading, tilt: CatTuning().floorTilt)
                    let fx = out.pose.pawTip.dx, fy = out.pose.pawTip.dy / CatTuning().floorTilt
                    print(String(format: "  伸びきり %.3f %@ 描く側 前 %.0f 右 %.0f／頭脳 前 %.0f 右 %.0f rolling=%@ 向きのずれ %.3f", r.ratio, out.pose.action.rawValue,
                                 r.forward, r.right, fx * cos(yaw) + fy * sin(yaw), fx * sin(yaw) - fy * cos(yaw), out.rolling ? "yes" : "no", cat.yawError))
                }
                if let w = out.warp, w != cursor {
                    // ドリブルで叩いた後に転がっている間は、前足から離れている（叩いた瞬間だけを数える）。
                    if !out.rolling {
                        let want = CGVector(dx: w.x - out.pose.position.x, dy: w.y - out.pose.position.y)
                        let d = hypot(cat.drawnPawTip.dx - want.dx, cat.drawnPawTip.dy - want.dy)
                        gaps["\(out.mode.rawValue)/\(out.pose.action.rawValue)", default: []].append(d)
                        if ProcessInfo.processInfo.environment["PAWCHECK_DEBUG"] != nil, d > CGFloat(Double(ProcessInfo.processInfo.environment["PAWCHECK_GAP"] ?? "") ?? 2) {
                            let r = cat.lastReach
                            let yaw = floorYaw(screenHeading: out.pose.heading, tilt: CatTuning().floorTilt)
                            let fx = out.pose.pawTip.dx, fy = out.pose.pawTip.dy / CatTuning().floorTilt
                            let fwd = fx * cos(yaw) + fy * sin(yaw), right = fx * sin(yaw) - fy * cos(yaw)
                            print(String(format: "  ずれ %.1f %@ 描く側: 前 %.0f 右 %.0f 伸び %.2f ／頭脳: 前 %.0f 右 %.0f heading %.2f ext %.2f 経過 %.2f 秒（%.2f 秒）", d, out.pose.action.rawValue, r.forward, r.right, r.ratio, fwd, right, out.pose.heading, out.pose.pawExtension, out.pose.actionTime, t))
                        }
                        if out.mode != .carry { exts.append(out.pose.pawExtension) }  // （くわえて運ぶ間は口先＝前足は下ろしている）
                    }
                    cursor = CGPoint(x: w.x.rounded(.down), y: w.y.rounded(.up))
                }
            }
        }
        for (m, g) in gaps.sorted(by: { $0.key < $1.key }) {
            let s = g.sorted()
            print(String(format: "%@: warp %d 回  前足とカーソルのずれ 中央 %.1fpt / 90%% %.1fpt / 最大 %.1fpt", m, s.count, s[s.count / 2], s[Int(Double(s.count) * 0.9)], s.last!))
        }
        print("pawExtension 最小 \(exts.min() ?? -1)")
        print(String(format: "チョンで前足を合わせた時の伸び具合 最大 %.3f（付け根〜手首 ÷ 2本の長さ・1 で伸びきり）", cat.maxReachRatio))
        chase(cat)
    }

    /// 追いかける間の検算：カーソルを動かし続け、アプリと同じ回数（頭脳の推奨 fps）で回して、体が進んだ tick ごとに
    /// ①新しい絵にしたか ②いちばん動かなかった足も体と一緒に動いたか（＝足が止まったまま体だけ滑って見える）を数える。
    /// circle＝カーソルを猫のまわりで回し続ける（OrbitCursor）＝追いかける間に加えて、気づいた・チョンの間も数え、その場で回った tick の足も見る。
    static func chase(_ cat: CatRenderer, circle: Bool = false) {
        let env = ProcessInfo.processInfo.environment
        let debug = env["PAWCHECK_DEBUG"] != nil
        let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900)]
        let gaits = CatAction.gaits
        var total = (ticks: 0, moved: 0.0, undrawn: 0, frozen: 0, slip: 0.0, slid: 0)
        var byAction: [CatAction: (ticks: Int, moved: Double, frozen: Int, slip: Double)] = [:]
        var switches: [String: Int] = [:]
        var chaseTime = 0.0
        var why: [String: (moved: Double, slip: Double)] = [:]
        var spins: [String: (ticks: Int, rad: Double, slip: Double, swing: Double)] = [:]
        var cadence: [CatAction: [Double]] = [:]
        // 絵の跳び（骨の目印が、前の tick の動きをそのまま続けた所からいちばん離れた距離）＝切り替えた tick とふだんの tick。
        var kicks: (switched: [Float], usual: [Float]) = ([], [])
        var trunkKicks: (switched: [Float], usual: [Float]) = ([], [])
        var kickBy: [String: [Float]] = [:]
        // 比べる元：混ぜも切り替えも無く、まっすぐ一定の速さで進む時の「いちばん動かなかった足」。
        let tuning = tuned(for: cat)
        var ideal: [String] = []
        for (action, stride, speed) in [(CatAction.walk, tuning.walkStride, tuning.walkSpeed), (.stalk, tuning.walkStride, tuning.stalkSpeed),
                                        (.trot, tuning.trotStride, tuning.followSpeed), (.run, tuning.runStride, tuning.runSpeed)]
            + (tuning.hops ? [(.hop, tuning.hopStride, tuning.hopSpeed)] : [])
            + (tuning.carries ? [(.carry, tuning.carryStride, tuning.carrySpeed)] : [])
            + (tuning.carries && tuning.carryTrots ? [(.carryTrot, tuning.carryTrotStride, tuning.carryTrotSpeed)] : []) {
            cat.reset()
            var pose = CatPose(position: .zero)
            pose.action = action
            if action.isCarry { pose.pawTip = tuning.carryMouth(0) }
            var moved = 0.0, slip = 0.0
            var last: (CGPoint, [CGVector])?
            for k in 0..<120 {
                let dt = 1.0 / 30
                pose.position.x += speed * CGFloat(dt)
                pose.gaitPhase += Double(speed * CGFloat(dt) / stride) * 2 * .pi
                cat.update(pose, now: Double(k) * dt)
                if let (p, toes) = last, k > 30 {
                    moved += Double(pose.position.x - p.x)
                    slip += zip(toes, cat.drawnToes).map { a, b in Double(hypot(pose.position.x + b.dx - p.x - a.dx, b.dy - a.dy)) }.min()!
                }
                last = (pose.position, cat.drawnToes)
            }
            ideal.append(String(format: "%@ %.0f%%", action.rawValue, slip / moved * 100))
        }
        print("まっすぐ一定の速さ（右向き）の いちばん動かなかった足: " + ideal.joined(separator: "・"))
        for seed in 1...6 as ClosedRange<UInt64> {
            cat.reset()
            var brain = CatBrain(start: CGPoint(x: 300, y: 300), now: 0, seed: seed, tuning: tuned(for: cat))
            var cursor = RestlessCursor(seed: seed)
            var orbit = OrbitCursor(seed: seed)
            var t = 0.0, rate = 30.0
            var last: (position: CGPoint, toes: [CGVector], picture: Int, action: CatAction, yaw: Float)?
            var lastPhase = 0.0
            while t < 90 {
                t += 1 / rate
                cursor.step(now: t, dt: 1 / rate)
                orbit.step(now: t, dt: 1 / rate, cat: brain.pose.position)
                let out = brain.step(now: t, pointer: circle ? orbit.point : cursor.point, screens: screens)
                if let w = out.warp { cursor.warp(to: w) }
                cat.update(out.pose, now: t)
                rate = cat.frameRate(brain: out.frameRate)
                if let trace = env["PAWCHECK_TRACE"]?.split(separator: ",").compactMap({ Double($0) }), trace.count == 3,
                   UInt64(trace[0]) == seed, t >= trace[1], t <= trace[2] {
                    print(String(format: "    %.3f %@/%@ pos (%.2f, %.2f) 向き %.3f 足の運び %.3f 絵 %d cursor (%.0f, %.0f)", t, out.mode.rawValue,
                                 out.pose.action.rawValue, out.pose.position.x, out.pose.position.y, out.pose.heading, out.pose.gaitPhase,
                                 cat.picture, cursor.point.x, cursor.point.y))
                }
                let now = (position: out.pose.position, toes: cat.drawnToes, picture: cat.picture, action: out.pose.action, yaw: cat.bodyYaw)
                defer { last = now; lastPhase = out.pose.gaitPhase }
                guard let last, out.mode == .chase || (circle && [.notice, .pushAway].contains(out.mode)) else { continue }
                // 足の回る速さ（周期/秒）＝同じ足の運びが続いた tick ごと（その場で回る足踏みが速すぎないか）。
                if last.action == now.action, gaits.contains(now.action) {
                    cadence[now.action, default: []].append(abs(out.pose.gaitPhase - lastPhase) / (2 * .pi) * rate)
                }
                chaseTime += 1 / rate
                if last.action != now.action {
                    switches["\(last.action.rawValue)→\(now.action.rawValue)", default: 0] += 1
                    kicks.switched.append(cat.tickKick)
                    trunkKicks.switched.append(cat.tickTrunkKick)
                    kickBy["\(last.action.rawValue)→\(now.action.rawValue)", default: []].append(cat.tickTrunkKick)
                } else {
                    kicks.usual.append(cat.tickKick)
                    trunkKicks.usual.append(cat.tickTrunkKick)
                    kickBy["ふだん \(now.action.rawValue)", default: []].append(cat.tickTrunkKick)
                }
                let body = Double(hypot(now.position.x - last.position.x, now.position.y - last.position.y))
                // その場で回った tick（体はほとんど進まずに向きが変わった）＝足が台ごと回っていないか
                // （足が床に留まっていれば、いちばん動かなかった足は動かない・台の上で回すと4本とも回った分だけ動く）。
                let spin = abs(atan2(sin(now.yaw - last.yaw), cos(now.yaw - last.yaw)))
                if body < 0.5, spin > 0.01 {
                    let feet = zip(last.toes, now.toes).map { a, b in
                        Double(hypot(now.position.x + b.dx - last.position.x - a.dx, now.position.y + b.dy - last.position.y - a.dy))
                    }
                    let swing = zip(last.toes, now.toes).map { a, _ in Double(hypot(a.dx, a.dy)) * Double(spin) }
                    let key = "\(out.mode.rawValue)/\(now.action.rawValue)"
                    spins[key, default: (0, 0, 0, 0)].ticks += 1
                    spins[key, default: (0, 0, 0, 0)].rad += Double(spin)
                    spins[key, default: (0, 0, 0, 0)].slip += feet.min() ?? 0
                    spins[key, default: (0, 0, 0, 0)].swing += swing.min() ?? 0
                }
                guard gaits.contains(now.action), body >= 0.5, body < 40 else { continue }
                // 足の、画面の上での動き（体の動き＋足元から見た足の動き）。着いている足ほど動かない。
                let feet = zip(last.toes, now.toes).map { a, b in
                    Double(hypot(now.position.x + b.dx - last.position.x - a.dx, now.position.y + b.dy - last.position.y - a.dy))
                }
                let slip = feet.min() ?? body
                let undrawn = now.picture == last.picture
                // 固まった＝体は進んだのに、4本の足（足元から見た位置）がどれもほとんど変わらなかった。
                let bones = zip(last.toes, now.toes).map { Double(hypot($1.dx - $0.dx, $1.dy - $0.dy)) }.max() ?? 0
                let frozen = undrawn || bones < 0.25
                // 滑った＝いちばん動かなかった足も、体の 8割以上動いた（走り＝ギャロップ・ぴょんこは4本とも浮く間があるので数えない）。
                if now.action != .run, now.action != .hop, slip > body * 0.8 { total.slid += 1 }
                if debug {
                    let turn = abs(atan2(sin(now.yaw - last.yaw), cos(now.yaw - last.yaw))) * Float(rate)
                    let yawOff = abs(cat.yawError)
                    let key = "\(now.action.rawValue) " + (cat.blending ? "混ぜ中" : (turn > 1 ? "回る>1/s" : (yawOff > 0.1 ? "向き遅れ" : "その他")))
                    why[key, default: (0, 0)].moved += body
                    why[key, default: (0, 0)].slip += slip
                }
                total.ticks += 1
                total.moved += body
                total.undrawn += undrawn ? 1 : 0
                total.frozen += frozen ? 1 : 0
                total.slip += slip
                byAction[now.action, default: (0, 0, 0, 0)].ticks += 1
                byAction[now.action, default: (0, 0, 0, 0)].moved += body
                byAction[now.action, default: (0, 0, 0, 0)].frozen += frozen ? 1 : 0
                byAction[now.action, default: (0, 0, 0, 0)].slip += slip
                if debug, frozen {
                    print(String(format: "  固まった %d %.2f %@ 体 %.1fpt 足 %.1fpt 描いた=%@", Int(seed), t, now.action.rawValue, body, slip, undrawn ? "no" : "yes"))
                }
            }
        }
        if circle { print("カーソルを猫のまわりで回す（追う・気づく・チョンの間）") }
        print(String(format: "追いかける間（%.0f 秒・体が進んだ %d tick・%.0fpt）: 描かなかった %d tick・骨が変わらなかった %d tick（どちらも 0 のはず）", chaseTime,
                     total.ticks, total.moved, total.undrawn, total.frozen - total.undrawn))
        print(String(format: "  足が体と一緒に滑った %d tick（いちばん動かなかった足も体の 8割以上動いた・走りとぴょんこは数えない）", total.slid))
        for (a, v) in byAction.sorted(by: { $0.value.ticks > $1.value.ticks }) {
            print(String(format: "  %@: %d tick・体 %.0fpt・いちばん動かなかった足 %.0f%%（まっすぐなら上の値）・固まった %d", a.rawValue, v.ticks, v.moved, v.slip / v.moved * 100, v.frozen))
        }
        for (k, v) in why.sorted(by: { $0.key < $1.key }) {
            print(String(format: "    %@: 体 %.0fpt・いちばん動かなかった足 %.0f%%", k, v.moved, v.slip / v.moved * 100))
        }
        func stats(_ v: [Float]) -> String {
            let s = v.sorted()
            guard !s.isEmpty else { return "-" }
            return String(format: "平均 %.2fpt・90%% %.2fpt・最大 %.1fpt", s.reduce(0, +) / Float(s.count), s[Int(Float(s.count) * 0.9)], s.last!)
        }
        print("  絵の跳び（前の tick の動きを続けた所からのずれ）：切り替えた tick \(kicks.switched.count) 回 " + stats(kicks.switched)
              + "／ふだんの tick " + stats(kicks.usual))
        print("    足を除いた胴・頭・しっぽ：切り替えた tick " + stats(trunkKicks.switched) + "／ふだんの tick " + stats(trunkKicks.usual))
        for (k, v) in kickBy.sorted(by: { $0.value.count > $1.value.count }).filter({ debug || !$0.key.hasPrefix("ふだん") }).prefix(debug ? 16 : 6) {
            print("    \(k) \(v.count) 回: " + stats(v))
        }
        print(String(format: "  足を床に留めた時の伸び具合 最大 %.3f", cat.maxPlantRatio))
        for (a, v) in cadence.sorted(by: { $0.value.count > $1.value.count }) {
            let s = v.sorted()
            print(String(format: "  足の回る速さ %@: 中央 %.2f・90%% %.2f・最大 %.2f 周期/秒（%d tick・2 周期/秒を超えた %d tick）", a.rawValue, s[s.count / 2],
                         s[Int(Double(s.count) * 0.9)], s.last!, s.count, s.filter { $0 > 2 }.count))
        }
        for (k, v) in spins.sorted(by: { $0.value.rad > $1.value.rad }).prefix(8) {
            print(String(format: "  その場で回った %@: %d tick・%.1f rad・いちばん動かなかった足 %.0fpt（台ごと回したら %.0fpt）", k, v.ticks, v.rad, v.slip, v.swing))
        }
        let top = switches.sorted(by: { $0.value > $1.value }).prefix(6).map { "\($0.key) \($0.value)" }.joined(separator: "・")
        print(String(format: "  動きの切り替え %.1f回/秒（%@）", Double(switches.values.reduce(0, +)) / max(chaseTime, 1), top))
    }
}

/// 確かめ用の仮想カーソル：猫のまわりをぐるぐる回る。
/// 円の中心は猫の後を遅れてついて行く（人は猫を見ながら回す）。半径・1周の秒・回る向きは数秒ごとに変える。
/// PawCheck（`PAWCHECK_SCENE=circle`）と FILM_SCENE=circle で使う。
struct OrbitCursor {
    private var rng: SeededRNG
    private var center: CGPoint?
    private var angle: CGFloat = 0
    private var radius: CGFloat = 80
    private var period: Double = 1.6
    private var dir: CGFloat = 1
    private var changeAt = 0.0
    private(set) var point = CGPoint(x: 700, y: 450)

    init(seed: UInt64) { rng = SeededRNG(seed: seed) }

    mutating func step(now t: Double, dt: Double, cat: CGPoint) {
        if t >= changeAt {
            radius = .random(in: 40...150, using: &rng)
            period = .random(in: 0.7...3.0, using: &rng)
            if Double.random(in: 0..<1, using: &rng) < 0.3 { dir = -dir }
            changeAt = t + .random(in: 2...5, using: &rng)
        }
        var c = center ?? cat
        let k = CGFloat(min(1, dt / 1.0))
        c.x += (cat.x - c.x) * k
        c.y += (cat.y - c.y) * k
        center = c
        angle += dir * 2 * .pi * CGFloat(dt / period)
        point = CGPoint(x: (c.x + radius * cos(angle)).rounded(.down), y: (c.y + radius * sin(angle)).rounded(.up))
    }
}

/// 確かめ用の仮想カーソル：止まらずに（ときどき一瞬だけ止まって）あちこちへ動き続ける。速さは、ゆっくりから素早くまで。
/// 位置は OS と同じく整数に切り捨てる。PawCheck の追いかける検算と FILM_SCENE=chase で使う。
struct RestlessCursor {
    private var rng: SeededRNG
    private var exact = CGPoint(x: 700, y: 450)
    private var goal = CGPoint(x: 700, y: 450)
    private var speed: CGFloat = 0
    private var pauseUntil = 0.0
    private(set) var point = CGPoint(x: 700, y: 450)

    init(seed: UInt64) { rng = SeededRNG(seed: seed) }

    mutating func step(now t: Double, dt: Double) {
        guard t >= pauseUntil else { return }
        let d = exact.distance(to: goal)
        if d < 1 {
            goal = CGPoint(x: .random(in: 100...1340, using: &rng), y: .random(in: 100...800, using: &rng))
            speed = .random(in: 40...500, using: &rng)
            if Double.random(in: 0..<1, using: &rng) < 0.25 { pauseUntil = t + .random(in: 0.2...0.8, using: &rng) }
        } else {
            let step = min(d, speed * CGFloat(dt))
            exact.x += (goal.x - exact.x) / d * step
            exact.y += (goal.y - exact.y) / d * step
        }
        point = CGPoint(x: exact.x.rounded(.down), y: exact.y.rounded(.up))
    }

    /// 猫が動かした先へ。
    mutating func warp(to w: CGPoint) {
        point = CGPoint(x: w.x.rounded(.down), y: w.y.rounded(.up))
        exact = point
    }
}
