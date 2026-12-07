import AppKit
import CatCore
import Metal
@preconcurrency import QuartzCore
import RealityKit

// 3D の猫を描く。RealityRenderer で「頼んだ時だけ描く」（ARView は勝手に 60回/秒で描き続けるので使わない）。
//
// 見え方：画面＝斜め上から見下ろした床。カメラは遠近の無い正射影で、見下ろし角は asin(floorTilt)
// ＝床の奥行きは画面の上下に floorTilt 倍に縮み、高さは cos 倍に縮む。大きさは場所によらず一定。
// 描く絵（viewSize）の feet の所＝猫の足元（頭脳の position）。猫の位置は絵ではなくレイヤーを動かして決める。
//
// 世界の座標：x＝画面の右・y＝上・-z＝床の奥（画面の上）。床の上の角度 a（0＝右・π/2＝奥）を向く時、
// 猫（正面 +Z）を縦軸で a + π/2 回す。

@MainActor
final class CatRenderer {
    /// 1枚の絵の大きさ（ポイント）。座る・跳ねる・こちらを向いて前足を伸ばす、が収まる大きさ（体長 120pt までの猫）。
    static let viewSize = CGSize(width: 320, height: 300)
    /// 絵の中の足元（左下から）。上には立てたしっぽ・奥へ伸びるしっぽ、下には手前へ伸ばす前足が来る。
    static let feet = CGPoint(x: 160, y: 115)
    /// この猫の絵の大きさと足元＝体長が 120pt を超える猫はその比で大きく
    /// （320×300 のままだと、こちらを向いた時に立てたしっぽの先が上で切れた）。足元の割合は同じ。
    let frameSize: CGSize
    let frameFeet: CGPoint

    let model: CatModel
    /// 画面の 1 ポイント＝モデルの単位で何分の1か（倍率）。猫ごと（cat-clips.json の pointsPerUnit）＝頭脳の pawReach はここから決まる（`tuned(for:)`）。
    let pointsPerUnit: Float
    let device: MTLDevice

    private let renderer: RealityRenderer
    private let body = Entity()
    private let tilt: Float
    private let cosTilt: Float
    private let tuning: CatTuning

    // なめらかに見せるための、描く側だけの状態
    private var yaw: Float?
    private var yawRate: Float = 0
    private var headYaw: Float = 0
    private var action: CatAction?
    private var blendFrom: JointTransforms?
    private var blendStart: Double = 0
    private var blendLength: Double = 0.25
    private var lastJoints: JointTransforms?
    /// lastJoints の1つ前と、その間の秒数（混ぜの元を「止め絵」でなく、それまでの動きの勢いのまま少し進ませるため）。
    private var prevJoints: JointTransforms?
    private var jointsDt: Float = 0
    private var blendVelocity: [CatModel.Velocity] = []
    /// 足の運び（歩き・忍び足・速足・走り）どうしの切り替えは、止め絵から混ぜずに、どちらも同じ足の運び（gaitPhase）で
    /// 動かしたまま重みを移す（止め絵から混ぜると、混ぜ終わるまで足が止め絵のまま体だけ進んで「滑って」見えた）。
    private var gaitWeights: [CatAction: Float] = [:]
    /// 足の運びごとの、周期の中の位置（0..<1）と進む速さ（周期/秒）。今の運びは頭脳の gaitPhase のまま、
    /// 移している途中の前の運びは、それまでの速さで進め続ける（運びごとに歩幅が違う＝頭脳の足の運びの速さは切り替えた tick に跳ぶ）。
    private var gaitPhases: [CatAction: (phase: Double, rate: Double)] = [:]
    private var lastGaitPhase: Double?
    private var lastTime: Double?
    private var frozenYaw: Float?
    /// 向きを変える時に、体の前半（胸・首）を先に回す分（ラジアン）。体はしなって曲がる。
    private var bend: Float = 0
    private var headPitch: Float = 0
    /// 首と頭のうつむきの合計（rad・+ で鼻先が下がる）。検算用（friend でしっぽの上下を見る頭＝FILM）。
    var nod: Float { headPitch + watchPitch }
    /// 走っている動きか（1）・うつむく動きか（1）を、切り替えた所から少しずつ移した値
    /// （頭を向ける速さ・角度が切り替えた tick に一気に変わると、鼻先がかくっと跳んだ）。
    private var fastness: Float = 0
    /// 足の運びが速い間（keenLook でも数える）＝頭を見る先へゆっくり向ける。
    private var swiftness: Float = 0
    private var nodding: Float = 0
    /// 姿勢のつなぎ（立つ⇄座る・立つ⇄寝る）。p＝つなぎの動きの中の位置（0＝立っている・1＝座った／寝た）。
    private struct Transition {
        let clip: String
        var p: Double
        var forward: Bool
        var length: Double
    }
    private var transition: Transition?
    /// 寝つく時のまぶた：寝姿へのつなぎが eyeHalfAt まで進んだら半分（眠そう）→ eyeCloseAfter 秒で閉じる。寝姿でなくなったらすぐ開く。
    private var drowsySince: Double?
    private static let eyeHalfAt: Double = 0.8
    private static let eyeCloseAfter: Double = 1.2
    /// 今の動きになってから、つなぎに使った秒数（あくびは、座り終わってから始める＝座る動きの陰で終わってしまわないように）。
    private var heldTime: Double = 0
    /// しっぽの遅れ：体が回ると反対へ振られ、止まると揺り戻す（左右）。速さが変わると上下に振られる。
    private var tailSwing = Spring()
    private var tailLift = Spring()
    private var tailWeight: Float = 1
    /// 速いほど低く後ろへ流す量（長いしっぽの猫・tailMotion）。
    private var tailDrop: Float = 0
    /// 寝ている間のしっぽの先の持ち上げ量（CatPose.tailLift へ少し遅れて寄せる）と、そのいちばん上で骨を起こす角度（rad・付け根から先への割り振り）。
    private var tailBeat: Float = 0
    private static let tailBeatAngle: Float = 2.4
    private static let tailBeatShare: [Float] = [0, 0.2, 0.25, 0.25, 0.15, 0.15]
    /// しっぽの上下を見ている時の頭の上げ（rad・しっぽが床＝ふだんの見る姿勢・いちばん上＝これだけ上げる）と、今の量（+ で鼻先が下がる）。
    /// 首と頭に分けて回す（watchNeck が首の分）・上げる向きだけ＝⚠️ ふだんの姿勢より下げると、頭の骨だけで回しても首に分けても、頭が肩に沈んで後頭部がこぶのように見えた。
    private static let watchBob: Float = 0.3
    private static let watchNeck: Float = 0.6
    private var watchPitch: Float = 0
    /// ミュージックで再生中のゆらゆら（`CatPose.groove`＝π で1拍）＝座っている間、拍ごとに首を縦に振る（うなずく）。
    /// ⚠️ 左右へかしげるのは、体→首→頭の順に遅らせ・拍ごとに大きさを変えても「機械感が強すぎる」。
    /// 1拍の形＝拍の少し前から素早く下ろし（grooveDown＝拍の何割で下りきるか・拍ちょうどでいちばん下）、残りでゆっくり上げる。首が先・頭は grooveHeadLag（拍）遅れて付いて行く。
    /// 胸もわずかに沈める（grooveChest）。拍ごとに振れの大きさを変え（grooveSpread）・ときどきほとんど振らない拍（grooveRestShare）。
    /// grooveFace＝揺れている間ずっと顔を上げる分＝うなずいて下りきってもふだんの姿勢より下がらない（下げると頭が肩に沈んで見えた＝watchBob と同じ理由）・
    /// 座った形のままだと子猫は頭のてっぺんしか見えなかった（FILM で見た）。
    private static let grooveChest: Float = 0.03
    private static let grooveNeck: Float = 0.09
    private static let grooveHead: Float = 0.11
    private static let grooveHeadLag = 0.08
    private static let grooveDown = 0.22
    private static let grooveFace: Float = 0.24
    /// 拍ごとの振れの大きさ（いっぱい＝1）と、ほとんど振らない拍の割合・その大きさ。
    private static let grooveSpread: ClosedRange<Float> = 0.6...1
    private static let grooveRestShare: Float = 0.12
    private static let grooveRest: Float = 0.15
    /// 揺れの重み（0＝揺れていない・1＝いっぱい）＝始め・終わりに少しずつ寄せる（座りきった tick に頭が跳ばない）・最後の位相。
    private var grooveWeight: Float = 0
    private var groovePhase: Double = 0
    /// 今のうなずき（rad・+ で鼻先が下がる・顔を上げる分は含めない）。検算用（FILM_MUSIC）。
    private(set) var grooveNod: Float = 0
    /// 拍ごとの振れを猫ごとに変える種（2匹が同じ並びで振らない）。
    private lazy var grooveSeed = UInt32(truncatingIfNeeded: Int(pointsPerUnit * 1000))

    /// 拍 k の振れの大きさ（0...1）＝乱数でなく拍の番号から決める（FILM で同じ絵になる）。
    private func grooveSize(_ k: Int) -> Float {
        func hash(_ salt: UInt32) -> Float {
            var x = UInt32(truncatingIfNeeded: k) &* 0x9E37_79B1 ^ grooveSeed &* 0x85EB_CA77 ^ salt
            x ^= x >> 15; x &*= 0x2C1B_3C6D; x ^= x >> 12; x &*= 0x297A_2D39; x ^= x >> 15
            return Float(x & 0xFFFF) / 65535
        }
        if hash(1) < Self.grooveRestShare { return Self.grooveRest }
        return Self.grooveSpread.lowerBound + (Self.grooveSpread.upperBound - Self.grooveSpread.lowerBound) * hash(2)
    }

    /// 位相（rad・π で1拍）の所の下げ（0＝上・1＝いちばん下）＝拍の grooveDown 前から素早く下ろし、拍ちょうどで下りきって、次の拍の前までにゆっくり上げる。
    private func grooveAt(_ phase: Double) -> Float {
        let b = phase / .pi + Self.grooveDown
        let k = Int(floor(b))
        let v = b - floor(b)
        func ease(_ x: Double) -> Float { let x = Float(min(1, max(0, x))); return x * x * (3 - 2 * x) }
        // （v＜grooveDown＝拍 k へ下ろす・その後＝拍 k から上げる）
        return v < Self.grooveDown ? grooveSize(k) * ease(v / Self.grooveDown) : grooveSize(k - 1) * (1 - ease((v - Self.grooveDown) / (1 - Self.grooveDown)))
    }
    private var lastPosition: CGPoint?
    private var speed: Float = 0
    /// 耳のぴくっ・しっぽの先のぱたっ（不規則に起こす＝毎回同じ間隔だと機械に見える）。
    private struct Flick {
        var next: Double?
        var start: Double = -10
        var length: Double = 0.2
        var size: Float = 0
        var left = false
    }
    private var ear = Flick()
    private var tip = Flick()
    /// 伸び（stretch）の間のイカ耳 0...1＝胸を下ろし始めたら倒し、
    /// 前足を戻し始めたら戻す（`clips.stretch` の bow・STRETCH_MOUTH の時刻とそろえる＝伸びきって口を開ける間はいっぱいに倒れている）。
    static func stretchEars(_ p: Double) -> Double {
        func s(_ x: Double) -> Double { let c = min(max(x, 0), 1); return c * c * (3 - 2 * c) }
        return s((p - 0.06) / 0.14) * (1 - s((p - 0.48) / 0.10))
    }
    /// イカ耳（耳を後ろへぺたんと倒す）の今の量 0...1。頭脳の earsBack へ、倒す時は速く・戻す時はゆっくり寄せる。
    private var earsBack: Float = 0
    /// イカ耳を倒しきった時の角度（ラジアン・entity の座標）：後ろへ・横へ寝かせる（前から見ると左右へぺたんと開く）。
    /// ⚠️ 深く倒す・開いた側を外へひねると、耳の皮（重みは位置から作った）が目のまわりに潜り込んで白く透けた
    /// ＝DESKTOPCAT_FILM（FILM_CLIP=hiss・FILM_ZOOM=4）で見て、ひねり無し・この角度までにした。
    private static let earsFlat: (back: Float, droop: Float) = (0.8, 0.6)
    private var rng = SeededRNG(seed: 0xCA7)

    /// ばね（遅れて付いてきて、行き過ぎて戻る）。
    private struct Spring {
        var x: Float = 0
        var v: Float = 0
        mutating func step(to target: Float, stiffness: Float, damping: Float, dt: Float) {
            // 起きる回数が少ない時（寝ている時は 4回/秒）でも暴れないように、細かく刻んで進める。
            var left = dt
            while left > 1e-5 {
                let h = min(left, 1.0 / 90)
                v += ((target - x) * stiffness - v * damping) * h
                x += v * h
                left -= h
            }
        }
    }
    private var pending = Set<ObjectIdentifier>()
    /// 絵が変わった時だけ描く（RealityKit は描く1回ごとの手間が大きい＝描く回数がそのまま CPU になる）。
    /// 最後に描くと決めた絵の、骨の目印の位置（体の向き込み・モデルの単位）と、その絵の番号。
    private var drawnMarks: [SIMD3<Float>] = []
    /// 新しい絵にした回数（検算用に読める）。
    private(set) var picture = 0
    /// 最後に新しい絵にした時の、4本の足の指の付け根（足元からの画面上の差・前右・前左・後ろ右・後ろ左）。検算用。
    private(set) var drawnToes: [CGVector] = []
    /// レイヤーごとに、どの番号の絵まで描いたか。
    private var drawnPicture: [ObjectIdentifier: Int] = [:]
    /// これより小さい動き（画面上・pt）は描き直さない（Retina の 1 画素）。
    private static let unseen: Float = 0.5
    /// チョンで前足を合わせる時の伸び具合の上限（越えそうなら、視線の上で前足の先を床の方へ下げる）。
    private static let pawStretch: Float = 0.97
    /// それでも越える時は、前足をこの伸び具合で止める（カーソルは前足から離れる）。
    private static let pawStretchMax: Float = 0.985
    /// 描いた前足（チョン・ドリブルで使っている方）の指の付け根（足元＝頭脳の position からの画面上の差）。検算用。
    private(set) var drawnPawTip = CGVector.zero
    /// 描いたしっぽの先（最後の骨から、その骨の向きへ半分先＝`tuned(for:)` の tailTip と同じ所・足元からの画面上の差）。検算用（friend のしっぽのチョンチョン）。
    private(set) var drawnTailTip = CGVector.zero
    /// 頭の付け根（Head_0）・両耳の付け根（足元からの画面上の差）と、口先合わせで首を回した角度（rad）。検算用（FILM_WALK）。
    private(set) var drawnHead: [CGVector] = []
    private(set) var mouthAimAngle: Float = 0
    /// 口先合わせの前の口先（足元からの画面上の差）。
    private(set) var mouthBefore = CGVector.zero
    /// チョンで前足を合わせた時の、付け根から手首までの距離 ÷ 2本の長さの最大（1 に近いと伸びきり）。検算用。
    private(set) var maxReachRatio: Float = 0
    /// 絵の跳び＝骨の目印が、前の tick の動きをそのまま続けた所からいちばん離れた距離（pt）。検算用。
    private(set) var tickKick: Float = 0
    /// この tick に骨の目印がいちばん動いた距離（pt）＝コマ飛びの大きさ。検算用。
    private(set) var tickStep: Float = 0
    private(set) var tickStepBone = ""
    /// tickKick を、足を除いた骨（胴・頭・しっぽ）だけで見たもの。
    private(set) var tickTrunkKick: Float = 0
    private var lastMarks: [SIMD3<Float>] = []
    private var lastSteps: [SIMD3<Float>] = []
    private var lastDt: Float = 0
    /// 足を床に留める（足の運びの間、着いている足は床の同じ所に置いたまま体だけが進む・回る＝回りながら進むと、
    /// 体ごと回った足が床の上で円を描いて滑って見えた）。
    private struct Plant {
        /// 留めている所（床の上・世界の x と奥行き z）。
        var lock: SIMD2<Float>?
        /// 描く足 − 動きの足（床の上）。足を上げたら、振り出しの間に 0 へ戻す。
        var offset = SIMD2<Float>.zero
        var liftOffset = SIMD2<Float>.zero
        /// 足を上げた時の振り出しの進み（そこから 1 までで戻す＝足の運びが替わって表の進みが跳んでも、ずれは跳ばない）。
        var swingFrom: Float?
        var swing: Float = 0
        /// 前の tick に描いた足の所（床の上）と、その時が足の運びでなかったか（立つ・構え等＝足は床に着いていた）。
        var drawn: SIMD2<Float>?
        var idle = true
    }
    private var plants = [Plant](repeating: Plant(), count: 4)
    /// 足の運びごとの、4本の足の指の付け根の1周期の真ん中（entity の座標）＝足踏みの時に、足の前後の振れをここへ縮める。
    private var footCenters: [CatAction: [SIMD3<Float>]] = [:]
    /// 足の運びの進みに対して、体が床の上を進んだ割合（1＝動きどおり・0＝その場で足踏み）と、前の tick の足元・足の運び。
    private var footTravel: Float = 1
    private var travelFrom: (position: CGPoint, phase: Double)?
    /// 足の運びの1周期を stanceSteps に分けた所ごとの、足ごとの「振り出しの進み」（nil＝床に着いている）。
    private var stances: [CatAction: [[Float?]]] = [:]
    private static let stanceSteps = 60
    /// 留めた足が動きの足からずれてよい距離（モデルの単位）。越えた分は足も一緒に動く（その場で大きく回る時など）。
    private static let plantSlack: Float = 0.15
    /// 留めた足の伸び具合の上限（伸びきると膝・肘が突っ張って見える）。越える分は足も一緒に動く。
    private static let plantStretch: Float = 0.95
    /// 足を留めた時の、伸び具合の最大（検算用）。
    private(set) var maxPlantRatio: Float = 0
    /// 体の向きが、頭脳の向きに追いついていない分（ラジアン）。検算用。
    private(set) var yawError: Float = 0
    /// 動きの切り替えを混ぜている途中か。検算用。
    var blending: Bool { blendFrom != nil }
    /// 姿勢のつなぎ（立つ⇄座る・立つ⇄寝る）を再生している途中か。検算用。
    var transitioning: Bool { transition != nil }
    /// つなぎの中の位置（0＝立っている・1＝座った／寝た・つなぎでない時は -1）。検算用。
    var transitionPoint: Double { transition?.p ?? -1 }
    /// 姿勢のつなぎ（立つ⇄座る・立つ⇄寝る）・混ぜの途中で描く回数（回/秒）の下限。
    private static let transitionRate: Double = 30
    /// 回す回数（回/秒）＝頭脳の推奨。ただし、つなぎ・混ぜの途中は transitionRate まで上げる
    /// （寝る間の 4回/秒のままだと、丸まる 1.5 秒を約6コマでしか描かず、カクカクする）。
    func frameRate(brain wanted: Double) -> Double {
        transition != nil || blending ? max(wanted, Self.transitionRate) : wanted
    }
    /// 今の体の向き（床の上の角度）。検算用。
    var bodyYaw: Float { yaw ?? 0 }
    /// 最後にチョンで前足を合わせた先（猫から見て前・右（pt）と伸び具合）。検算用。
    private(set) var lastReach: (forward: Float, right: Float, ratio: Float) = (0, 0, 0)

    /// scale＝倍率（pt/モデルの単位）を外から決める（json に倍率の無い古いモデル・無ければ json の pointsPerUnit）。
    init(model: CatModel, tuning: CatTuning, scale: Float? = nil) throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw CatModel.LoadError("Metal が使えない") }
        self.device = device
        self.model = model
        self.tuning = tuning
        tilt = Float(tuning.floorTilt)
        cosTilt = sqrt(1 - tilt * tilt)
        pointsPerUnit = scale ?? model.info.pointsPerUnit ?? Float(tuning.pawReach) / model.info.pawTip.forward
        let grow = max(1, CGFloat(pointsPerUnit * model.info.bodyLength) / 120)
        frameSize = CGSize(width: (Self.viewSize.width * grow).rounded(), height: (Self.viewSize.height * grow).rounded())
        frameFeet = CGPoint(x: frameSize.width / 2, y: (Self.feet.y * grow).rounded())

        renderer = try RealityRenderer()
        renderer.cameraSettings.colorBackground = .color(CGColor(gray: 0, alpha: 0))

        // 体は足元の真ん中。チョンでは左右どちらの前足も、体の前のカーソルへ曲げ伸ばしして届かせる（前足の先＝position + pawTip）。
        body.addChild(model.entity)
        body.addChild(Self.floorShadow())
        renderer.entities.append(body)

        Self.light(renderer)
        Self.aim(renderer, frame: frameSize, feet: frameFeet, pointsPerUnit: pointsPerUnit, tilt: tilt)
    }

    /// 光：正面やや左上から＋後ろから輪郭を拾う光＋弱い環境光（暗い毛が真っ黒につぶれないように）。
    static func light(_ renderer: RealityRenderer) {
        let key = DirectionalLight()
        key.light.intensity = 2600
        key.look(at: .zero, from: [-1.2, 2.4, 2.0], relativeTo: nil)
        let rim = DirectionalLight()
        rim.light.intensity = 1800
        rim.look(at: .zero, from: [1.5, 1.4, -2.2], relativeTo: nil)
        renderer.entities.append(key)
        renderer.entities.append(rim)
        if let sky = Self.skyImage(), let env = try? EnvironmentResource(equirectangular: sky, withName: "sky") {
            renderer.lighting.resource = env
            renderer.lighting.intensityExponent = 0.3
        }
    }

    /// 斜め上から見下ろすカメラ（猫と同じ見下ろし・足元＝絵の feet）。
    static func aim(_ renderer: RealityRenderer, frame frameSize: CGSize, feet frameFeet: CGPoint, pointsPerUnit: Float, tilt: Float) {
        let cosTilt = sqrt(1 - tilt * tilt)
        let camera = Entity()
        var ortho = OrthographicCameraComponent()
        ortho.near = 0.1
        ortho.far = 20
        ortho.scale = Float(frameSize.height) / 2 / pointsPerUnit // scale＝見える高さの半分
        ortho.scaleDirection = .vertical
        camera.components.set(ortho)
        let distance: Float = 6
        // 足元を絵の真ん中から feet へずらす＝カメラを画面の上の向き（世界で (0, cos, -tilt)）へ動かす。
        let up = Float(frameSize.height / 2 - frameFeet.y) / pointsPerUnit
        let center = SIMD3<Float>(0, cosTilt, -tilt) * up
        camera.look(at: center, from: center + [0, distance * tilt, distance * cosTilt], relativeTo: nil)
        renderer.entities.append(camera)
        renderer.activeCamera = camera
    }

    // MARK: - 姿勢

    /// 頭脳の姿勢から、骨と体の向き・位置を決める。1 tick に1回呼ぶ。
    func update(_ pose: CatPose, now: Double) {
        let dt = Float(min(0.25, max(0, now - (lastTime ?? now))))
        lastTime = now

        // 体の向き。キョロキョロの間は、頭脳が向きを裏返しても体は回さない（見回すのは動きの側）。
        var target = Float(floorYaw(screenHeading: pose.heading, tilt: tuning.floorTilt))
        if pose.action == .lookAround {
            if frozenYaw == nil { frozenYaw = yaw ?? target }
            target = frozenYaw!
        } else {
            frozenYaw = nil
        }
        // 前足でカーソルに触る間はすぐ向きを合わせる（遅れると前足がカーソルから外れる）。
        // それ以外は、回る速さに上限を付ける（その場でくるっと一瞬で回ると、台の上の置物に見える）。
        let touching = pose.action.isPaw || pose.action == .dribble || pose.action == .cling
        var y = yaw ?? target
        var turned = angleDiff(target, y) * (1 - exp(-dt * (touching ? 60 : 12)))
        if !touching, dt > 0 {
            turned = min(max(turned, -Self.maxTurn * dt), Self.maxTurn * dt)
            // 回り出し・回り終わりは、回る速さを少しずつ変える（止まった所から急に回り出すと、鼻先・しっぽの先がかくっと跳んだ）。
            let rate = min(max(turned / dt, yawRate - Self.maxTurnAccel * dt), yawRate + Self.maxTurnAccel * dt)
            turned = rate * dt
        }
        yawRate = dt > 0 ? turned / dt : 0
        y += turned
        yaw = y
        yawError = angleDiff(target, y)
        let turnRate = dt > 0 ? turned / dt : 0
        // 体が回りきるまでの残りは、胸と首を先に回して埋める（行きたい方へ頭から曲がっていく）。
        let lead = touching || pose.action.posture != .up || pose.action == .lookAround
            ? 0 : min(max(angleDiff(target, y) * 0.8, -0.5), 0.5)
        bend += (lead - bend) * (1 - exp(-dt * 14))

        // 動きの切り替え。構えが変わる時（立つ⇄座る・立つ⇄寝る）は、つなぎの動きを挟む。それ以外は直前の姿勢から混ぜる。
        var justStarted = false
        if pose.action != action {
            var started = false
            if let old = action, old.posture != pose.action.posture {
                started = startTransition(from: old, to: pose.action)
                justStarted = started
            }
            let gaitToGait = action.map(Self.gaits.contains) == true && Self.gaits.contains(pose.action) && transition == nil
            if !gaitToGait {
                gaitWeights = [:]
                gaitPhases = [:]
            } else if let last = lastJoints {
                gaitBlend = Float(calmBlend(from: last, to: pose))
            }
            if !gaitToGait, action != nil, let last = lastJoints, transition == nil || started {
                startBlend(from: last)
                // 混ぜの元は前の tick の姿勢＝この tick の分はもう進めておく（重み 0 から始めると、切り替えた tick は前の絵のまま体だけ進む）。
                blendStart = now - Double(dt)
                // 前足を出す時は素早く（ゆっくり混ぜると、カーソルを動かす瞬間に前足が届いていない）。
                // しがみつく・起き上がる時は、体ごと伏せる・起きる分だけ少し長く（前足は混ぜた後に合わせ直す）。
                let sprawl = pose.action == .cling || action == .cling
                // 跳びかかりは、走ってきた勢いのまますぐ沈む（ゆっくり混ぜると、沈む前に跳んでしまう）。
                blendLength = started ? 0.15 : (pose.action == .pounce ? 0.08
                    : (sprawl ? 0.16 : (touching ? 0.05 : calmBlend(from: last, to: pose))))
            }
            action = pose.action
            heldTime = 0
        }
        var joints: JointTransforms
        if var t = transition, let between = model.sample(named: t.clip, t.p) {
            // 始めた tick は進めない（この tick の dt は切り替える前の分＝回す回数が少ない間の長い dt で、始めから一気に進んでいた）。
            if !justStarted { t.p += (t.forward ? 1 : -1) * Double(dt) / t.length }
            if !justStarted, t.p <= 0 || t.p >= 1 {
                // つなぎ終わり。今の動きへ混ぜて渡す。
                transition = nil
                if let last = lastJoints { startBlend(from: last) }
                blendStart = now - Double(dt)
                blendLength = 0.25
                joints = model.sample(pose.action, clipPhase(pose))
            } else {
                transition = t
                joints = between
            }
            heldTime += Double(dt)
        } else {
            transition = nil
            joints = gaitMix(pose, dt: dt)
        }
        if let from = blendFrom {
            let t = now - blendStart
            let w = Float(smooth(t / blendLength))
            if w >= 1 {
                blendFrom = nil
            } else {
                // 元の姿勢も、それまでの動きの勢いで少しだけ進ませてから混ぜる（止め絵から混ぜると、切り替えた所で一瞬止まって見えた）。
                let coast = Float(Self.coast * (1 - exp(-t / Self.coast)))
                joints = CatModel.mix(CatModel.advance(from, blendVelocity, by: coast), joints, w)
            }
        }
        prevJoints = lastJoints
        jointsDt = dt
        lastJoints = joints

        // 頭をカーソル（見る先）へ。首と頭で分けて回す。見る先が足元に近いほど、うつむく。
        // ⚠️ 前足を合わせるのは頭を回した後（首を回すと肩ごと動く時のため）。
        var wantHead: Float = bend * 0.5
        var wantPitch: Float = 0
        // （くわえて運ぶ相手の後ろをついて行く間は、速足でも顔をカーソルへ＝keenLook）
        fastness += ((Self.fast.contains(pose.action) && !pose.keenLook ? 1 : 0) - fastness) * (1 - exp(-dt * 5))
        // （回す角度は抑えないが、回す速さはふだんの速足と同じにゆっくり＝見る先が動くたびに頭が振られない）
        swiftness += ((Self.fast.contains(pose.action) ? 1 : 0) - swiftness) * (1 - exp(-dt * 5))
        // チョンの間も、叩く所（足元）を少し見下ろす（動きの側でも頭を少し下げてあるので、立ち姿より控えめに）。
        nodding += ((Self.nods.contains(pose.action) ? 1 : (pose.action.isPaw ? 0.6 : 0)) - nodding) * (1 - exp(-dt * 5))
        if let look = pose.lookAt, Self.looks.contains(pose.action) {
            let head = floorStep(screenHeading: pose.heading, length: CGFloat(0.27 * pointsPerUnit), tilt: tuning.floorTilt)
            let dx = look.x - pose.position.x - head.dx
            let dy = look.y - pose.position.y - head.dy
            // 左右の向きは首の付け根から測る（首はそこから回る）。鼻先の近くから測ると、チョンの時のカーソル（前足の先＝頭のほぼ真横）が
            // 真横〜斜め後ろに見えて、首を横いっぱいへ振っていた。
            let neck = floorStep(screenHeading: pose.heading, length: CGFloat(max(0, model.position(joints, model.neckIndex).z) * pointsPerUnit),
                                 tilt: tuning.floorTilt)
            let nx = look.x - pose.position.x - neck.dx
            let ny = look.y - pose.position.y - neck.dy
            if hypot(dx, dy) > 6 {
                let a = Float(atan2(ny / tuning.floorTilt, nx))
                // 走っている間は、首を大きく振らない（前を見たまま、目で追う）。
                let limit: Float = 1.1 - 0.65 * fastness
                wantHead = min(limit, max(-limit, angleDiff(a, y + bend * 0.6)))
                let far = Float(hypot(dx, dy / tuning.floorTilt)) / pointsPerUnit
                wantPitch = min(0.5, max(0, atan2(0.45, far) - 0.35)) * nodding
            }
            // friend：寝ている兄のしっぽの上下を見ている＝しっぽが上がると頭も上がり、下りるとうつむく（頭を向ける速さの分だけ遅れて付いて行く）。
        }
        // friend：寝ている兄のしっぽの上下を見ている＝しっぽが上がると頭も上がり、下りるとうつむく（頭を向ける速さの分だけ遅れて付いて行く）。
        // （近いしっぽの先を見るうつむきも、見ている間は首と頭に分ける＝頭の骨だけだと肩に沈んで見えた）
        var wantWatch: Float = 0
        if let w = pose.watchLift {
            wantWatch = wantPitch - Self.watchBob * Float(w)
            wantPitch = 0
        }
        watchPitch += (wantWatch - watchPitch) * (1 - exp(-dt * 8))
        // ミュージックで再生中のゆらゆら＝位相は頭脳のまま（2匹の半拍のずれ・テンポ）・重みだけ寄せる。
        if let g = pose.groove { groovePhase = g }
        grooveWeight += ((pose.groove != nil ? 1 : 0) - grooveWeight) * (1 - exp(-dt * 2.5))
        if grooveWeight < 1e-3 && pose.groove == nil { grooveWeight = 0 }
        // 胸と首が拍どおり・頭は少し遅れて付いて行く（遅れは拍で）。
        let neckDip = grooveWeight > 0 ? grooveAt(groovePhase) : 0
        let headDip = grooveWeight > 0 ? grooveAt(groovePhase - Self.grooveHeadLag * .pi) : 0
        let chestNod = grooveWeight * Self.grooveChest * neckDip
        let neckNod = grooveWeight * Self.grooveNeck * neckDip
        let headNod = grooveWeight * Self.grooveHead * headDip
        grooveNod = chestNod + neckNod + headNod
        let grooveUp = grooveWeight * Self.grooveFace
        // 走っている間は、見る先へゆっくり向ける（すぐ向けると、見る先が動くたびに頭が振られて見えた）。
        headYaw += (wantHead - headYaw) * (1 - exp(-dt * (10 - 6 * swiftness)))
        headPitch += (wantPitch - headPitch) * (1 - exp(-dt * 8))
        /// 骨に入っている動きの上に重ねる、描く側の動き（胸・首・頭）。前足を合わせる計算の「伸ばしきった姿勢」にも同じものを掛ける。
        func aim(_ j: inout JointTransforms) {
            for i in model.chest { model.turn(&j, i, by: bend * 0.3) }
            model.turn(&j, model.neckIndex, by: headYaw * 0.4)
            model.turn(&j, model.headIndex, by: headYaw * 0.6)
            // 猫の右は -X・正面は +Z＝+X のまわりに回すと鼻先が下がる。頭の向いている方に合わせて軸も回す。
            let side = simd_quatf(angle: bend * 0.6 + headYaw, axis: [0, 1, 0]).act([1, 0, 0])
            if abs(watchPitch) > 1e-3 {
                model.rotate(&j, model.neckIndex, by: simd_quatf(angle: watchPitch * Self.watchNeck, axis: side))
            }
            let pitch = headPitch + watchPitch * (1 - Self.watchNeck) - grooveUp
            if abs(pitch) > 1e-3 {
                model.rotate(&j, model.headIndex, by: simd_quatf(angle: pitch, axis: side))
            }
            // ゆらゆら：胸をわずかに沈め、首と頭を縦に振る（顔を上げる分 grooveUp は上の pitch に入っている）。
            if grooveWeight > 0 {
                let chest = model.chest
                for i in chest {
                    model.rotate(&j, i, by: simd_quatf(angle: chestNod / Float(max(1, chest.count)), axis: side))
                }
                model.rotate(&j, model.neckIndex, by: simd_quatf(angle: neckNod, axis: side))
                model.rotate(&j, model.headIndex, by: simd_quatf(angle: headNod, axis: side))
            }
        }
        aim(&joints)

        let spin = simd_quatf(angle: y + .pi / 2, axis: [0, 1, 0])

        // チョン：体は動かさず、前足だけを曲げ伸ばしして、指の付け根を頭脳の前足の先（pawTip）に合わせる。
        // 伸ばしきり（pawExtension＝1）でぴったり、構え・持ち上げの間はその分だけ寄せる（持ち上げの弧はそのまま）。
        let leg = pose.action.isLeftPaw || (pose.action == .dribble && frac(pose.gaitPhase / (2 * .pi)) >= 0.5)
            ? model.leftLeg : model.rightLeg
        /// 画面上の差 → 床の上（高さ h）→ 猫の座標。
        func local(_ v: CGVector, height h: Float) -> SIMD3<Float> {
            spin.inverse.act(SIMD3(Float(v.dx) / pointsPerUnit, h, (h * cosTilt - Float(v.dy) / pointsPerUnit) / tilt))
        }
        plantFeet(&joints, pose: pose, spin: spin, dt: dt, freeFront: touching)
        if pose.action.isPaw && pose.pawExtension > 0 {
            var full = model.sample(pose.action, 1)
            aim(&full)
            let fullTip = model.position(full, leg.toe)
            let w = Float(pose.pawExtension)
            let toe = model.position(joints, leg.toe)
            func aimed(_ h: Float) -> SIMD3<Float> { toe + (local(pose.pawTip, height: h) - fullTip) * w }
            // 横払いは指の付け根が床から浮いている（子猫 約5pt）＝浅い見下ろしでは、手前を向いた猫ほど床の上でずっと先まで伸ばすことになり、
            // 伸びきってカーソルから外れた（マンチカンで最大 1.2）。伸びきる時だけ、同じ画面の点に見える視線の上で前足の先を床の方へ下げる
            // （下げるほど体に近い＝画面の上ではカーソルの上のまま）。
            // （friend で相手のしっぽの先を突く間は、その高さの点へ＝床の高さのまま合わせると、画面の上でしっぽから外れた）
            var h = pose.pawHeight.map { Float($0) / pointsPerUnit } ?? fullTip.y
            if model.stretch(joints, leg, to: aimed(h)) > Self.pawStretch {
                // 上から順に見て、届く最初の高さ（その上の高さとの間を詰める）。どこも届かなければ、いちばん届きやすい高さ。
                let low = min(h, model.position(model.sample(.stand, 0), leg.toe).y)
                let hs = (0...6).map { h + (low - h) * Float($0) / 6 }
                if let k = hs.firstIndex(where: { model.stretch(joints, leg, to: aimed($0)) <= Self.pawStretch }) {
                    var lo = hs[k], hi = hs[max(0, k - 1)]
                    for _ in 0..<8 {
                        let mid = (lo + hi) / 2
                        if model.stretch(joints, leg, to: aimed(mid)) > Self.pawStretch { lo = mid } else { hi = mid }
                    }
                    h = hi
                } else {
                    h = hs.min { model.stretch(joints, leg, to: aimed($0)) < model.stretch(joints, leg, to: aimed($1)) }!
                }
            }
            let goal = local(pose.pawTip, height: h)
            var target = aimed(h)
            // それでも伸びきるなら（弾いたカーソルを外側へ追う所など）、前足はそこで止める（カーソルは前足から離れて滑る＝rolling と同じ）。
            if model.stretch(joints, leg, to: target) > Self.pawStretchMax {
                var lo: Float = 0, hi: Float = 1
                for _ in 0..<10 {
                    let mid = (lo + hi) / 2
                    if model.stretch(joints, leg, to: toe + (target - toe) * mid) > Self.pawStretchMax { hi = mid } else { lo = mid }
                }
                target = toe + (target - toe) * lo
            }
            let ratio = model.reach(&joints, leg, to: target)
            if w >= 1 { maxReachRatio = max(maxReachRatio, ratio) }
            lastReach = (goal.z * pointsPerUnit, -goal.x * pointsPerUnit, ratio)
        } else if pose.action == .cling {
            // しがみつき：両前足を、カーソル（pawTip）を左右から挟む所へ。2本の間は動きのまま。
            let l = model.position(joints, model.leftLeg.toe), r = model.position(joints, model.rightLeg.toe)
            let mid = (l + r) / 2
            let delta = local(pose.pawTip, height: mid.y) - mid
            model.reach(&joints, model.leftLeg, to: l + delta)
            let ratio = model.reach(&joints, model.rightLeg, to: r + delta)
            lastReach = (0, 0, ratio)
        } else if pose.action == .dribble {
            // ドリブル：着いている前足（叩いた方）を、頭脳の叩いた所（pawTip）に留める。持ち上げる前に離す。
            let q = frac(pose.gaitPhase / (2 * .pi)).truncatingRemainder(dividingBy: 0.5)
            let w = Float(1 - smooth((q - 0.25) / 0.12))
            if w > 0 {
                let tip = model.position(joints, leg.toe)
                model.reach(&joints, leg, to: tip + (local(pose.pawTip, height: tip.y) - tip) * w)
            }
        }

        sway(&joints, pose: pose, now: now, dt: dt, turnRate: turnRate)

        // くわえて運ぶ：口先を頭脳の口先（pawTip）へ＝首の付け根を回して、口先を視線の上でカーソルに重ねる（体の向きの遅れ・しなり・
        // 頭の高さが混ざっている途中の分）。頭はカーソルへ向けない（looks に無い）。⚠️ sway の後（しなりが首を回す＝先に合わせると外れる）。
        var drawnMouth: CGVector?
        if pose.action.isCarry || pose.action == .carryPick, let m = model.mouth(joints) {
            mouthBefore = screen(spin.act(m))
            let goal = local(pose.pawTip, height: m.y)
            mouthAimAngle = model.aimMouth(&joints, to: goal, ray: local(pose.pawTip, height: m.y + 1) - goal)
            drawnMouth = model.mouth(joints).map { screen(spin.act($0)) }
        }
        drawnHead = [model.headIndex, model.earLeft, model.earRight].map { screen(spin.act(model.position(joints, $0))) }

        // 前の絵から目に見えるほど動いた時だけ、骨と向きを入れて新しい絵にする（細かい動きは溜まってから描く）。
        let marks = model.marks(joints).map { spin.act($0) }
        if marks.count == lastMarks.count, dt > 0 {
            let steps = zip(marks, lastMarks).map { $0 - $1 }
            let lengths = steps.map { simd_length($0) }
            let top = lengths.indices.max { lengths[$0] < lengths[$1] }
            tickStep = (top.map { lengths[$0] } ?? 0) * pointsPerUnit
            tickStepBone = top.map { model.markNames[$0] } ?? ""
            if steps.count == lastSteps.count, lastDt > 0 {
                let k = dt / lastDt
                let kicks = zip(steps, lastSteps).map { simd_length($0 - $1 * k) * pointsPerUnit }
                tickKick = kicks.max() ?? 0
                tickTrunkKick = model.trunkMarks.map { kicks[$0] }.max() ?? 0
            } else {
                tickKick = 0
                tickTrunkKick = 0
            }
            lastSteps = steps
        } else {
            tickKick = 0
            tickTrunkKick = 0
            lastSteps = []
        }
        lastMarks = marks
        lastDt = dt
        let moved = zip(marks, drawnMarks).map { simd_distance($0, $1) }.max() ?? .infinity
        let eyesChanged = model.setEyes(eyeLevel(pose, now: now))
        if marks.count != drawnMarks.count || moved * pointsPerUnit >= Self.unseen || eyesChanged {
            drawnMarks = marks
            picture += 1
            model.skin.jointTransforms = Array(joints)
            body.orientation = spin
            drawnToes = model.toes.map { screen(spin.act(model.position(joints, $0))) }
        }
        // （くわえている間は口先＝検算はここがカーソルの上にあるかを見る）
        drawnPawTip = drawnMouth ?? screen(spin.act(model.position(joints, leg.toe)))
        if model.tail.count >= 6 {
            let a = model.position(joints, model.tail[4]), b = model.position(joints, model.tail[5])
            drawnTailTip = screen(spin.act(b + (b - a) * 0.5))
        }
    }

    /// 寝ている間の目（0＝開いた・1＝半分・2＝閉じた）。
    private func eyeLevel(_ pose: CatPose, now: Double) -> Int {
        // （起こされてまだ寝そべっている間＝`CatPose.groggy` は目を開ける）
        guard pose.action.posture == .lying, !pose.groggy else {
            drowsySince = nil
            return 0
        }
        if let t = transition, t.forward, t.p < Self.eyeHalfAt { return 0 }
        let since = drowsySince ?? now
        drowsySince = since
        return now - since < Self.eyeCloseAfter ? 1 : 2
    }

    /// 体の座標（向き込み・モデルの単位）→ 足元からの画面上の差（pt）。
    private func screen(_ w: SIMD3<Float>) -> CGVector {
        CGVector(dx: CGFloat(w.x * pointsPerUnit), dy: CGFloat((w.y * cosTilt - w.z * tilt) * pointsPerUnit))
    }

    /// ふつうの切り替えの混ぜの長さ：姿勢の違いが大きいほど長く（短いまま大きく違う姿勢へ混ぜると、
    /// 切り替えた所でしっぽの先・鼻先がぐっと引っ張られて、かくっと見えた）。
    private func calmBlend(from last: JointTransforms, to pose: CatPose) -> Double {
        let a = model.marks(last), b = model.marks(model.sample(pose.action, clipPhase(pose)))
        let far = (zip(a, b).map { simd_distance($0, $1) }.max() ?? 0) * pointsPerUnit
        // smooth で混ぜると、動き出しの加速は 6 × 距離 ÷ 長さ²。
        return min(Self.calmBlendMax, max(0.25, sqrt(6 * Double(far) / Self.blendAccel)))
    }
    /// 混ぜで骨の目印が加速してよい目安（pt/秒²）と、混ぜの長さの上限（秒）。
    private static let blendAccel: Double = 2250
    private static let calmBlendMax: Double = 0.5

    /// 混ぜの元を、それまでの勢いで進ませる長さ（秒）＝勢いは τ で弱まり、合わせて τ 分だけ進む。
    private static let coast: Double = 0.07

    /// 動きの切り替えの混ぜを始める（元＝前の tick の姿勢と、その時の勢い）。
    private func startBlend(from last: JointTransforms) {
        blendFrom = last
        blendVelocity = prevJoints.map { CatModel.velocity(from: $0, to: last, dt: jointsDt) } ?? []
    }

    /// 体が回る速さの上限（ラジアン/秒）と、回る速さを変える速さの上限（ラジアン/秒²）。
    private static let maxTurn: Float = 10
    private static let maxTurnAccel: Float = 30
    /// 足の運び（gaitPhase で区間をこする、ループする動き）。
    private static let gaits = CatAction.gaits
    /// 足の運びどうしを移し終えるまでの秒数（切り替えるたびに、姿勢の違いから決める）。
    private var gaitBlend: Float = 0.25

    /// 足の運びの間、床に着いている足を床の同じ所に留める（4本とも、2本の骨の IK で）。足を上げたら振り出しの間に動きの足へ戻す。
    /// freeFront＝前足を頭脳の前足の先に合わせる動き（チョン・ドリブル・しがみつき）＝前足は留めない。
    private func plantFeet(_ joints: inout JointTransforms, pose: CatPose, spin: simd_quatf, dt: Float, freeFront: Bool) {
        let body = SIMD2(Float(pose.position.x) / pointsPerUnit, -Float(pose.position.y) / (tilt * pointsPerUnit))
        // 足の運びどうしを混ぜている間は、重い方の運びの表で決める。
        let gait = gaitWeights.max(by: { $0.value < $1.value })?.key ?? pose.action
        let row: [Float?]? = Self.gaits.contains(pose.action) && Self.gaits.contains(gait) && transition == nil
            ? stance(gait)[min(Self.stanceSteps - 1, Int((gaitPhases[gait]?.phase ?? frac(pose.gaitPhase / (2 * .pi))) * Double(Self.stanceSteps)))]
            : nil
        // その場で向き直る（体は進まないのに足の運びが進む）時は、動きの足の前後の振れを体の進みの分まで縮める＝足踏みにする。
        // ⚠️ 歩く動きのまま回すと、着いている足は動きの上では後ろへ流れる＝床に留めきれずに体と一緒に回って「浮遊感・滑る」
        // （カーソルを猫のまわりで回した時）。走り・ぴょんこは宙にいる間がある＝縮めない。
        var travel: Float = 1
        if row != nil, gait != .run, gait != .hop, let from = travelFrom, let stride = model.info.stride[gait.rawValue] ?? model.info.stride["walk"] {
            let turned = abs(pose.gaitPhase - from.phase) / (2 * .pi)
            let moved = Float(hypot(pose.position.x - from.position.x, (pose.position.y - from.position.y) / CGFloat(tilt))) / pointsPerUnit
            if turned > 1e-6 { travel = min(1, moved / (Float(turned) * stride)) }
        }
        travelFrom = row != nil ? (pose.position, pose.gaitPhase) : nil
        // （1 tick ごとのぶれをならす）
        footTravel += (travel - footTravel) * (1 - exp(-dt * 12))
        if row == nil { footTravel = 1 }
        let centers: [SIMD3<Float>]? = footTravel < 0.999 ? footCenter(gait) : nil
        for (f, leg) in model.legs.enumerated() {
            if freeFront && f < 2 {
                plants[f] = Plant()
                continue
            }
            var local = model.position(joints, leg.toe)
            let shrunk = centers != nil
            if let c = centers?[f] {
                local.x = c.x + (local.x - c.x) * footTravel
                local.z = c.z + (local.z - c.z) * footTravel
            }
            let w = spin.act(local)
            let anim = body + SIMD2(w.x, w.z)
            var p = plants[f]
            /// 伸びきる時は、伸びきらない所まで動きの足の側へ寄せる（足の運びを終えて構えへ戻る間・振り出しの間も）。
            func unstretched(_ off: SIMD2<Float>) -> SIMD2<Float> {
                func goal(_ o: SIMD2<Float>) -> SIMD3<Float> { local + spin.inverse.act(SIMD3(o.x, 0, o.y)) }
                guard simd_length(off) > 1e-4, model.stretch(joints, leg, to: goal(off)) > Self.plantStretch else { return off }
                var lo: Float = 0, hi: Float = 1
                for _ in 0..<8 {
                    let m = (lo + hi) / 2
                    if model.stretch(joints, leg, to: goal(off * m)) > Self.plantStretch { hi = m } else { lo = m }
                }
                return off * lo
            }
            // 足の運びを終えて立ったまま構えている間（crouch・stand）も、足は床に着いている＝留めたまま
            // （戻すと、構えたまま足が床をすべって元の所へ戻った・体が遅れて回る間は足ごと回った）。次に歩き出せば踏み替えで戻る。
            let standing = row == nil && transition == nil && (pose.action == .crouch || pose.action == .stand)
            if standing {
                if p.lock == nil { p.lock = p.drawn ?? anim + p.offset }
                var off = p.lock! - anim
                let d = simd_length(off)
                if d > Self.plantSlack { off *= Self.plantSlack / d }
                off = unstretched(off)
                p.lock = anim + off
                p.offset = off
                p.liftOffset = off
                p.swingFrom = nil
            } else if let row, row[f] == nil {
                // 着いている：留めた所から動かさない（ずれすぎた分だけ付いて行く）。
                // 止まっていた姿勢から歩き出した最初の tick は、前の tick に描いた所に留める（今の動きの所に留めると、
                // この tick に体が進んだ分だけ足も一緒に動く＝ぴょんこを構えから始めた時に、4本とも体と一緒に滑った）。
                if p.lock == nil { p.lock = p.idle ? (p.drawn ?? anim + p.offset) : anim + p.offset }
                var off = p.lock! - anim
                let d = simd_length(off)
                if d > Self.plantSlack { off *= Self.plantSlack / d }
                // 伸びきる時は、伸びきらない所まで動きの足の側へ寄せる（その分は足も動く）。
                off = unstretched(off)
                p.lock = anim + off
                p.offset = off
                p.liftOffset = off
                p.swingFrom = nil
            } else if let row, let s = row[f] {
                // 振り出し：上げた時のずれを、着くまでに 0 へ。
                p.lock = nil
                if p.swingFrom == nil {
                    p.liftOffset = p.offset
                    p.swingFrom = max(0, s - 1 / Float(Self.stanceSteps))
                    p.swing = p.swingFrom!
                }
                p.swing = max(p.swing, s)
                let from = p.swingFrom!
                p.offset = unstretched(p.liftOffset * Float(1 - smooth(Double((p.swing - from) / max(1 - from, 0.05)))))
            } else {
                p.lock = nil
                p.offset = unstretched(p.offset * exp(-dt * 10))
                p.liftOffset = p.offset
                p.swingFrom = nil
            }
            p.idle = row == nil
            p.drawn = anim + p.offset
            plants[f] = p
            if simd_length(p.offset) > 1e-4 || shrunk {
                let ratio = model.reach(&joints, leg, to: local + spin.inverse.act(SIMD3(p.offset.x, 0, p.offset.y)))
                maxPlantRatio = max(maxPlantRatio, ratio)
            }
        }
    }

    /// 足の運び a の、足ごとの指の付け根の1周期の真ん中（前後・左右だけ使う）。
    private func footCenter(_ a: CatAction) -> [SIMD3<Float>] {
        if let c = footCenters[a] { return c }
        let path = model.toePath(a, steps: Self.stanceSteps)
        let c = (0..<4).map { f in path.reduce(SIMD3<Float>.zero) { $0 + $1[f] } / Float(path.count) }
        footCenters[a] = c
        return c
    }

    /// 足の運び a の、足ごとの「着いている／振り出しの進み」の表（モデルの動きから読む）。
    /// 着いている＝指の付け根がその足のいちばん低い所の近くにあって、後ろへ動いている（体が進む分を足が受けている）。
    private func stance(_ a: CatAction) -> [[Float?]] {
        if let t = stances[a] { return t }
        let n = Self.stanceSteps
        let path = model.toePath(a, steps: n)
        var table = [[Float?]](repeating: [Float?](repeating: nil, count: 4), count: n)
        for f in 0..<4 {
            let low = path.map { $0[f].y }.min()!
            let down = (0..<n).map { k in
                path[k][f].y - low < 0.010 && path[(k + 1) % n][f].z - path[(k + n - 1) % n][f].z < 0
            }
            // 振り出し（着いていない続き）ごとに、0→1 の進みを振る。
            guard let start = (0..<n).first(where: { down[$0] && !down[($0 + 1) % n] }) else { continue }
            var k = (start + 1) % n
            while k != start {
                var run: [Int] = []
                while !down[k] && k != start { run.append(k); k = (k + 1) % n }
                for (i, j) in run.enumerated() { table[j][f] = Float(i + 1) / Float(run.count + 1) }
                while down[k] && k != start { k = (k + 1) % n }
            }
        }
        stances[a] = table
        return table
    }

    /// 今の動きの姿勢。足の運びどうしの切り替えの途中なら、前の運びも同じ足の運びで動かしたまま混ぜる。
    private func gaitMix(_ pose: CatPose, dt: Float) -> JointTransforms {
        let current = model.sample(pose.action, clipPhase(pose))
        defer { lastGaitPhase = pose.gaitPhase }
        guard Self.gaits.contains(pose.action) else { return current }
        let rate = lastGaitPhase.map { dt > 0 ? min(max((pose.gaitPhase - $0) / (2 * .pi) / Double(dt), -12), 12) : 0 } ?? 0
        for (a, g) in gaitPhases where a != pose.action { gaitPhases[a] = (frac(g.phase + g.rate * Double(dt)), g.rate) }
        gaitPhases[pose.action] = (frac(pose.gaitPhase / (2 * .pi)), rate)
        let step = dt / gaitBlend
        var weights = gaitWeights
        for (a, w) in weights where a != pose.action { weights[a] = w - step }
        weights[pose.action] = min(1, (weights[pose.action] ?? (weights.isEmpty ? 1 : 0)) + step)
        weights = weights.filter { $0.value > 0 }
        gaitWeights = weights
        gaitPhases = gaitPhases.filter { weights[$0.key] != nil }
        guard weights.count > 1 else { return current }
        // 重い順に足していく（重みは小さい側を smooth で、切り替わりの始めと終わりをなめらかに）。
        var out = current
        var sum = Float(smooth(Double(weights[pose.action]!)))
        for (a, w) in weights.sorted(by: { $0.value > $1.value }) where a != pose.action {
            let v = Float(smooth(Double(w)))
            out = CatModel.mix(out, model.sample(a, gaitPhases[a]?.phase ?? frac(pose.gaitPhase / (2 * .pi))), v / (sum + v))
            sum += v
        }
        return out
    }

    private static func lieClip(_ a: CatAction) -> (clip: String, forward: Bool, length: Double) {
        switch a {
        case .sleepFlat: ("lieFlat", true, 2.4)
        case .sleepProne: ("lieProne", true, 2.6)
        default: ("lieDown", true, 2.0)
        }
    }

    /// 構えが変わる時のつなぎを始める（座りかけで立つ時は、今の所から逆にたどる）。返り値＝新しく始めたか。
    private func startTransition(from old: CatAction, to new: CatAction) -> Bool {
        // ビクッと跳ねる時は、つなぎを挟まずにその場で跳ね起きる。
        guard new != .jump, old != .jump else {
            transition = nil
            return false
        }
        let plan: (clip: String, forward: Bool, length: Double)?
        switch (old.posture, new.posture) {
        case (.up, .sitting): plan = ("sitDown", true, 0.95)
        case (.sitting, .up): plan = ("sitDown", false, tuning.riseTime)
        // 寝姿ごとのつなぎ（立つ → 棒寝 lieFlat・うつ伏せ寝 lieProne・丸まる lieDown）。長さは clips.py の _CLIPS のフレーム数（30 fps）と同じ。
        // 丸まる時は足を踏み替えながら体ごと回る（clips.lie_feet）＝1.5 秒だと踏み替えが1コマ 18pt 跳んだ。
        // 棒寝・うつ伏せ寝は足を1本ずつ踏み出す・体が重さで落ちる・頭を2回に分けて下ろす（一斉に動かすと機械の動きに見える）。
        case (.up, .lying): plan = Self.lieClip(new)
        case (.lying, .up): plan = (Self.lieClip(old).clip, false, tuning.wakeTime)
        default: plan = nil
        }
        guard let plan, model.sample(named: plan.clip, 0) != nil else {
            transition = nil
            return false
        }
        if var t = transition, t.clip == plan.clip {
            t.forward = plan.forward
            t.length = plan.length
            transition = t
            return false
        }
        transition = Transition(clip: plan.clip, p: plan.forward ? 0 : 1, forward: plan.forward, length: plan.length)
        return true
    }

    /// 骨に入っている動きの上に重ねる「遅れて付いてくる」動き：しっぽの振られ・耳のぴくっ・しっぽの先のぱたっ。
    private func sway(_ joints: inout JointTransforms, pose: CatPose, now: Double, dt: Float, turnRate: Float) {
        // 進む速さ（床の上・モデルの単位/秒）の変わり方。瞬間移動（画面の端での押し戻し等）は数えない。
        var accel: Float = 0
        if let last = lastPosition, dt > 0 {
            let d = Float(hypot(pose.position.x - last.x, (pose.position.y - last.y) / tuning.floorTilt)) / pointsPerUnit
            let v = d / dt
            if v < 8 {
                let before = speed
                speed += (v - speed) * (1 - exp(-dt * 9))
                accel = (speed - before) / dt
            }
        }
        lastPosition = pose.position

        // しっぽ：立っている間だけ（座る・寝る時は床に置いている）。
        let up: Float = pose.action.posture == .up && transition == nil ? 1 : 0
        tailWeight += (up - tailWeight) * (1 - exp(-dt * 5))
        tailSwing.step(to: min(max(-turnRate * 0.11, -0.9), 0.9), stiffness: 70, damping: 7, dt: dt)
        // 走り出すと後ろへ引かれて下がり、止まると勢いで持ち上がる。
        tailLift.step(to: min(max(-accel * 0.035, -0.3), 0.35), stiffness: 90, damping: 9, dt: dt)
        // 長いしっぽ（マンチカン・cat-clips.json の tailMotion）：歩く間、先の「?」を歩調と関係なくゆっくり不規則に曲げ伸ばしし、
        // 速いほど低く後ろへ流す。左右のゆっくりした揺れは動きの側（clips.tail_flow）。
        if let m = model.info.tailMotion {
            let moving = min(1, speed / 0.6) * tailWeight
            let target = -m.drop * min(max((speed - m.dropFrom) / (m.dropTo - m.dropFrom), 0), 1) * tailWeight
            tailDrop += (target - tailDrop) * (1 - exp(-dt * 3))
            // 2つのゆっくりした波の和（周期が割り切れない＝同じ形を繰り返さない）
            let curl = m.curl * moving * Float(0.6 * sin(now * 1.9) + 0.4 * sin(now * 3.1 + 1.3))
            if abs(curl) > 1e-3 || abs(tailDrop) > 1e-3 {
                // ＋で上がる（後ろへ向いた骨を X のまわりに）。付け根ほど下げ、先ほど曲げる。
                let dropShare: [Float] = [0.3, 0.25, 0.2, 0.12, 0.08, 0.05], curlShare: [Float] = [0, 0, 0, 0.2, 0.35, 0.45]
                for (k, i) in model.tail.enumerated() where k < 6 {
                    model.rotate(&joints, i, by: simd_quatf(angle: tailDrop * dropShare[k] + curl * curlShare[k], axis: [1, 0, 0]))
                }
            }
        }
        let side = tailSwing.x * tailWeight, lift = tailLift.x * tailWeight
        if abs(side) > 1e-3 || abs(lift) > 1e-3 {
            // 先へ行くほど大きく振れる（付け根は体に付いて回る）。
            for (i, share) in zip(model.tail, [0.08, 0.14, 0.2, 0.24, 0.2, 0.14] as [Float]) {
                model.turn(&joints, i, by: side * share)
                model.rotate(&joints, i, by: simd_quatf(angle: lift * share, axis: [1, 0, 0]))
            }
        }

        // 寝ている間のしっぽの上下（friend で弟がそばで見ている間だけ・CatPose.tailLift）＝先の方の骨を、それぞれ横へ寝た向きのまま上へ起こす。
        let beatWant: Float = pose.action.posture == .lying && transition == nil ? Float(pose.tailLift) : 0
        tailBeat += (beatWant - tailBeat) * (1 - exp(-dt * 14))
        if tailBeat > 1e-3, model.tail.count >= 6 {
            for (k, i) in model.tail.enumerated() where k < 6 && Self.tailBeatShare[k] > 0 {
                let a = model.position(joints, i)
                let b = model.position(joints, model.tail[k < 5 ? k + 1 : k])
                let d = k < 5 ? b - a : a - model.position(joints, model.tail[k - 1])
                let axis = simd_cross(SIMD3<Float>(d.x, 0, d.z), [0, 1, 0])
                guard simd_length(axis) > 1e-5 else { continue }
                model.rotate(&joints, i, by: simd_quatf(angle: tailBeat * Self.tailBeatAngle * Self.tailBeatShare[k], axis: simd_normalize(axis)))
            }
        }

        // 耳のぴくっ・しっぽの先のぱたっ（じっとしている時だけ）。
        let calm: Set<CatAction> = [.stand, .sit, .crouch, .sleep, .sleepFlat, .sleepProne, .groom, .lookAround]
        if calm.contains(pose.action), transition == nil {
            if ear.next == nil { ear.next = now + .random(in: 1.5...6, using: &rng) }
            if tip.next == nil { tip.next = now + .random(in: 2...8, using: &rng) }
            if now >= ear.next! {
                // ときどき、続けて2回。
                let again = Double.random(in: 0..<1, using: &rng) < 0.3
                ear = Flick(next: now + (again ? 0.3 : .random(in: 2.5...9, using: &rng)), start: now, length: 0.2,
                            size: .random(in: 0.3...0.55, using: &rng), left: again ? ear.left : Bool.random(using: &rng))
            }
            if now >= tip.next!, pose.action != .crouch {
                let sleeping = pose.action.posture == .lying
                tip = Flick(next: now + .random(in: sleeping ? 6...20 : 3...10, using: &rng), start: now,
                            length: .random(in: 0.35...0.6, using: &rng),
                            size: .random(in: 0.25...0.5, using: &rng) * (sleeping ? 0.5 : 1), left: Bool.random(using: &rng))
            }
        } else {
            ear.next = nil
            tip.next = nil
        }
        let e = Float((now - ear.start) / ear.length)
        if e > 0, e < 1 {
            // 耳を外へ回しながら、少し後ろへ倒して戻す。
            let a = ear.size * sin(.pi * e)
            let i = ear.left ? model.earLeft : model.earRight
            model.turn(&joints, i, by: ear.left ? a : -a)
            model.rotate(&joints, i, by: simd_quatf(angle: -a * 0.4, axis: [1, 0, 0]))
        }
        // イカ耳：動きの側の耳の上に重ねる（威嚇の間は 1・周りで細かく動かされて不機嫌な時はその手前）。
        let wantEars = Float(max(pose.earsBack, pose.action == .hiss ? 1 : 0, pose.action == .stretch ? Self.stretchEars(clipPhase(pose)) : 0))
        earsBack += (wantEars - earsBack) * (1 - exp(-dt * (wantEars > earsBack ? 14 : 4)))
        if earsBack > 1e-3 {
            for (i, side) in [(model.earLeft, Float(1)), (model.earRight, Float(-1))] {
                // entity の座標：左 +X・上 +Y・正面 +Z。X まわりの − で後ろへ、Z まわりで外へ寝かせる。
                model.rotate(&joints, i, by: simd_quatf(angle: -earsBack * Self.earsFlat.back, axis: [1, 0, 0]))
                model.rotate(&joints, i, by: simd_quatf(angle: -side * earsBack * Self.earsFlat.droop, axis: [0, 0, 1]))
            }
        }
        let t = Float((now - tip.start) / tip.length)
        if t > 0, t < 1 {
            // 先だけが、片側へぱたっと振れて、少し行き過ぎて戻る。
            let a = tip.size * sin(.pi * t) * cos(.pi * t * 0.8) * (tip.left ? 1 : -1)
            model.turn(&joints, model.tail[4], by: a * 0.6)
            model.turn(&joints, model.tail[5], by: a)
        }
    }

    /// 検算用：右の前足（left＝false）を伸ばしきって（swipe＝横払いの姿勢で）、猫から見て前 forward・右 right（pt・床の上）へ合わせる時の伸び具合。
    /// height（モデルの単位）を渡すとその高さで（無ければ伸ばしきった姿勢の指の付け根の高さのまま）。
    func reachRatio(left: Bool, swipe: Bool = false, forward: Float, right: Float, height: Float? = nil) -> Float {
        let action: CatAction = swipe ? (left ? .swipeLeft : .swipe) : (left ? .pawLeft : .paw)
        let joints = model.sample(action, 1)
        let leg = left ? model.leftLeg : model.rightLeg
        let tip = model.position(joints, leg.toe)
        // 猫の座標：正面 +Z・左 +X。
        let goal = SIMD3<Float>(-right / pointsPerUnit, height ?? tip.y, forward / pointsPerUnit)
        return model.stretch(joints, leg, to: goal)
    }

    /// 頭脳の前足で追える前の端（床の上・pt）を、この猫の前足で測る＝右の前足を外側 rights（pt）のどこへ伸ばしても、伸び具合が limit を超えない前の距離。
    /// 浮かせた前足（横払い）は、同じ画面の点に見える視線の上で床の方へ下げられる（描く側・pawStretch）＝向きごとに、いちばん届きやすい高さで見る
    /// （高さ h なら、床の上で手前へ h の分ずれた所＝手前を向けば前へ、横を向けば横へ）。近すぎても肩の真下へ引き込む形で伸び具合が上がる＝from から先へ探す。
    /// 返り値＝side（奥向き・横向きでいちばん短い前の端）と down（真下を向いた時に縮む分＝どの手前向きでも side − down × 手前への向き の内側に収まる）。
    func pawFront(from start: Float, rights: ClosedRange<Float>, limit: Float) -> (side: Float, down: Float) {
        let low = model.position(model.sample(.stand, 0), model.rightLeg.toe).y
        let leg = model.rightLeg
        let poses = (model.has(.swipe) ? [CatAction.paw, .swipe] : [.paw]).map { a -> (JointTransforms, Float) in
            let j = model.sample(a, 1)
            return (j, model.position(j, leg.toe).y)
        }
        let rs = Array(stride(from: rights.lowerBound, through: rights.upperBound, by: 1))
        let k = cosTilt / tilt * pointsPerUnit
        func fits(_ f: Float, yaw: Float) -> Bool {
            poses.allSatisfy { joints, high in
                rs.allSatisfy { r in
                    (0...6).contains { i in
                        let h = high + (low - high) * Float(i) / 6
                        let goal = SIMD3<Float>(-(r + k * h * cos(yaw)) / pointsPerUnit, h, (f - k * h * sin(yaw)) / pointsPerUnit)
                        return model.stretch(joints, leg, to: goal) <= limit
                    }
                }
            }
        }
        func front(yaw: Float) -> Float {
            guard fits(start, yaw: yaw) else { return start }
            var lo = start, hi: Float = 80
            for _ in 0..<12 {
                let mid = (lo + hi) / 2
                if fits(mid, yaw: yaw) { lo = mid } else { hi = mid }
            }
            return lo
        }
        let yaws = (0..<16).map { Float($0) / 16 * 2 * .pi - .pi }
        let fronts = yaws.map { (yaw: $0, front: front(yaw: $0)) }
        let side = fronts.filter { sin($0.yaw) >= -1e-4 }.map(\.front).min() ?? start
        let down = fronts.filter { sin($0.yaw) < -1e-4 }.map { (side - $0.front) / -sin($0.yaw) }.max() ?? 0
        return (side, max(0, down))
    }

    /// 検算用：立ち姿の右の前足の指の付け根（床の上の前・pt）。
    var standingPawForward: Float { model.position(model.sample(.stand, 0), model.rightLeg.toe).z * pointsPerUnit }

    /// 検算用：前足の動きを伸ばしきった（pawExtension 1）時の、指の付け根の高さ（床から・pt）。
    func pawTipHeight(_ action: CatAction) -> Float {
        let joints = model.sample(action, 1)
        return model.position(joints, (action.isLeftPaw ? model.leftLeg : model.rightLeg).toe).y * pointsPerUnit
    }

    /// 頭を見る先へ向ける動き（寝る・毛づくろい・あくび・キョロキョロは動きの側に任せる）。
    private static let looks: Set<CatAction> = [.stand, .walk, .stalk, .trot, .run, .hop, .crouch, .windUp, .paw, .pawLeft, .swipe, .swipeLeft, .jump, .pounce,
                                                .sit, .dribble, .cling, .hiss, .meow]
    /// 走っている動き（頭を見る先へ向ける速さ・角度を抑える）。
    private static let fast: Set<CatAction> = [.run, .trot, .dribble]
    /// 見る先が近い時にうつむく動き（身を低くする動きは、骨の側で頭を下げてある）。
    private static let nods: Set<CatAction> = [.stand, .walk, .trot, .sit]

    private func clipPhase(_ pose: CatPose) -> Double {
        let d = model.duration(pose.action)
        switch pose.action {
        case .walk, .stalk, .trot, .run, .hop, .carry, .carryTrot, .dribble, .cling:
            return frac(pose.gaitPhase / (2 * .pi))
        case .paw, .pawLeft, .swipe, .swipeLeft, .carryPick:
            return Double(pose.pawExtension)
        case .jump:
            return pose.actionTime / tuning.startleTime
        case .pounce:
            return min(1, pose.actionTime / tuning.pounceTime)
        case .hiss:
            return min(1, pose.actionTime / tuning.hissTime)
        case .meow:
            return min(1, pose.actionTime / tuning.meowTime)
        case .stretch:
            return min(1, pose.actionTime / tuning.stretchTime)
        case .yawn:
            return (pose.actionTime - heldTime) / d
        default:
            return frac(pose.actionTime / d)
        }
    }

    // MARK: - 描く

    /// レイヤーに1枚描く。前の絵をまだ描いている途中なら飛ばす（溜めない）。
    /// 前に描いた絵から変わっていなければ描かない。
    func render(into layer: CAMetalLayer) {
        let id = ObjectIdentifier(layer)
        guard drawnPicture[id] != picture, !pending.contains(id), let drawable = layer.nextDrawable() else { return }
        do {
            let out = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: drawable.texture))
            pending.insert(id)
            drawnPicture[id] = picture
            try renderer.updateAndRender(deltaTime: 0, cameraOutput: out, onComplete: { [weak self] _ in
                drawable.present()
                DispatchQueue.main.async { MainActor.assumeIsolated { _ = self?.pending.remove(id) } }
            })
        } catch {
            pending.remove(id)
        }
    }

    /// 負荷の測定用：テクスチャに描く（待たない）。前の絵をまだ描いている途中なら飛ばす。返り値＝描いたか。
    @discardableResult
    func render(to texture: MTLTexture) -> Bool {
        let id = ObjectIdentifier(texture)
        guard drawnPicture[id] != picture, !pending.contains(id),
              let out = try? RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
        else { return false }
        pending.insert(id)
        drawnPicture[id] = picture
        do {
            try renderer.updateAndRender(deltaTime: 0, cameraOutput: out, onComplete: { [weak self] _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { _ = self?.pending.remove(id) } }
            })
            return true
        } catch {
            pending.remove(id)
            return false
        }
    }

    /// 猫を描くレイヤー。anchorPoint＝足元。
    /// ⚠️ レイヤーの影（shadow*）は付けない＝Metal の絵に影を付けると、画面の合成（WindowServer）が毎フレーム影を作り直す。
    /// 等倍の画面（backingScaleFactor 1）でも 2 倍の細かさで描いて縮めて見せる＝等倍で描くと毛の画像の1画素ずつが拾われて
    /// ざらつき、「たわし」「粘土」に見えた（Meshy の画面は Retina で描いている）。
    /// 描く画素の数では負荷がほとんど変わらない（RealityKit の1回ごとの手間が大半＝実測）。
    func makeLayer(scale: CGFloat) -> CAMetalLayer {
        let drawn = max(scale, 2)
        let l = CAMetalLayer()
        l.device = device
        l.pixelFormat = .bgra8Unorm_srgb
        l.isOpaque = false
        l.framebufferOnly = true
        l.contentsScale = scale
        l.bounds = CGRect(origin: .zero, size: frameSize)
        l.anchorPoint = CGPoint(x: frameFeet.x / frameSize.width, y: frameFeet.y / frameSize.height)
        l.drawableSize = CGSize(width: frameSize.width * drawn, height: frameSize.height * drawn)
        l.minificationFilter = .linear
        return l
    }

    /// 確かめ用：テクスチャに描いて、描き終わるまで待って絵にする。
    func snapshot(scale: CGFloat) -> CGImage? {
        Self.grab(renderer, device: device, width: Int(frameSize.width * scale), height: Int(frameSize.height * scale))
    }

    /// renderer の今の絵を、描き終わるまで待って CGImage にする（確かめ用）。
    static func grab(_ renderer: RealityRenderer, device: MTLDevice, width w: Int, height h: Int) -> CGImage? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: w, height: h, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc),
              let out = try? RealityRenderer.CameraOutput(.singleProjection(colorTexture: tex)) else { return nil }
        let done = DoneFlag()
        guard (try? renderer.updateAndRender(deltaTime: 0, cameraOutput: out, onComplete: { _ in done.set() })) != nil
        else { return nil }
        while !done.isSet { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        tex.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        guard let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        return ctx.makeImage()
    }

    /// 描く側の状態を捨てる（確かめ用の絵で、前の姿勢から混ざらないように）。
    func reset() {
        footTravel = 1
        travelFrom = nil
        yaw = nil
        yawRate = 0
        headYaw = 0
        action = nil
        blendFrom = nil
        lastJoints = nil
        prevJoints = nil
        blendVelocity = []
        gaitWeights = [:]
        gaitPhases = [:]
        lastGaitPhase = nil
        lastTime = nil
        frozenYaw = nil
        drawnMarks = []
        lastMarks = []
        lastSteps = []
        lastDt = 0
        plants = [Plant](repeating: Plant(), count: 4)
        bend = 0
        headPitch = 0
        watchPitch = 0
        grooveWeight = 0
        groovePhase = 0
        grooveNod = 0
        fastness = 0
        swiftness = 0
        nodding = 0
        transition = nil
        heldTime = 0
        tailSwing = Spring()
        tailLift = Spring()
        tailWeight = 1
        tailDrop = 0
        lastPosition = nil
        speed = 0
        ear = Flick()
        tip = Flick()
        rng = SeededRNG(seed: 0xCA7)
    }

    // MARK: - 部品

    /// 足元の影（体と一緒に回る、ぼけた楕円）。
    private static func floorShadow() -> Entity {
        let size = 64
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let c = CGFloat(size) / 2
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                           colors: [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)] as CFArray,
                           locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: c, y: c), startRadius: 0,
                               endCenter: CGPoint(x: c, y: c), endRadius: c, options: [])
        var material = UnlitMaterial(color: .black)
        if let image = ctx.makeImage(),
           let tex = try? TextureResource(image: image, options: .init(semantic: .color)) {
            material.color = .init(tint: .black, texture: .init(tex))
        }
        material.blending = .transparent(opacity: 0.32)
        let e = ModelEntity(mesh: .generatePlane(width: 0.42, depth: 0.95), materials: [material])
        e.position = [0, 0.002, 0]
        return e
    }

    /// 環境光の元（上が明るく下が暗いだけの空）。
    private static func skyImage() -> CGImage? {
        let w = 64, h = 32
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                           colors: [CGColor(gray: 0.25, alpha: 1), CGColor(gray: 0.85, alpha: 1)] as CFArray,
                           locations: [0, 1])!
        ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: h), options: [])
        return ctx.makeImage()
    }
}

private final class DoneFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

private func angleDiff(_ a: Float, _ b: Float) -> Float { atan2(sin(a - b), cos(a - b)) }
private func frac(_ x: Double) -> Double { x - floor(x) }
private func smooth(_ t: Double) -> Double {
    let x = min(max(t, 0), 1)
    return x * x * (3 - 2 * x)
}
