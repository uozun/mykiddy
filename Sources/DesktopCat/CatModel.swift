import CatCore
import Foundation
import RealityKit

// 猫の 3D モデル（assets/models/cat.usdz）と、動きの区間表（cat-clips.json）。
// USDZ の中の動きは「全部の動きを1本の時間軸に並べた」1本＝SampledAnimation<JointTransforms>（30フレーム/秒）。
// RealityKit の再生（AnimationController）は使わず、フレームの骨の値を自分で読んで混ぜ、jointTransforms に入れる
// （動きの切り替えを混ぜる・頭をカーソルへ向ける・前足をカーソルに合わせる、をこちらで決めるため）。
//
// 向き：RealityKit に読むと猫の正面は +Z・上 +Y・猫の右は -X・大きさは体長≈1.0（モデルの単位）。

struct CatClips: Decodable {
    struct Clip: Decodable {
        let name: String
        let start: Int
        let frames: Int
        let loop: Bool
    }
    struct PawTip: Decodable {
        let forward: Float
        let right: Float
    }
    struct DribbleTaps: Decodable {
        struct Tap: Decodable {
            let paw: String
            let t: Double
            let forward: Float
            let right: Float
        }
        let taps: [Tap]
    }
    /// どの猫か（`clips.BODIES` の名前＝kitten・munchkin）。
    let body: String?
    /// 子猫か（kiddy・friend モードの動き＝跳びかかり・ふみふみ・ぴょんこ・横払い・威嚇・くわえる。ドリブルはしない）。
    var isKitten: Bool { body == "kitten" || body == "munchkin" }
    let fps: Double
    let bodyLength: Float
    /// 画面の大きさ（pt/モデルの単位）＝猫ごと（`clips.BODIES` の scale）。無い古い json は前足の届く所＝頭脳の pawReach で決める。
    let pointsPerUnit: Float?
    /// 歩き・走りの1周期で進む距離（モデルの単位）。
    let stride: [String: Float]
    /// 足の運びの速さ（pt/秒・`clips.BODIES` の speed）＝頭脳の CatTuning の同じ名前を入れ替える。無ければ頭脳の既定（子猫）。
    let speed: [String: Float]?
    /// 走るか（`clips.BODIES` の runs・無ければ走る）。走らない猫（マンチカン）は遠くへも速足で急ぐ＝頭脳の `CatTuning.runs`。
    let runs: Bool?
    /// 描く側のしっぽの動き（`clips.BODIES` の tail_motion・長いしっぽの猫だけ）＝歩く間の先の曲げ伸ばし（curl・ラジアン）・
    /// 床の上の速さ dropFrom〜dropTo（モデルの単位/秒）で下げる量（drop・ラジアン）。
    struct TailMotion: Decodable {
        let curl: Float
        let drop: Float
        let dropFrom: Float
        let dropTo: Float
    }
    let tailMotion: TailMotion?
    /// 前足を伸ばしきった時の指の付け根（足元の中心から・モデルの単位）。
    let pawTip: PawTip
    /// 左の前足を伸ばしきった所（right は負＝左）。
    let pawTipLeft: PawTip?
    /// しがみつきで、両前足の指の付け根の真ん中（カーソルを挟む所）。
    let clingTip: PawTip?
    /// ドリブルで前足が着く（叩く）瞬間と所。
    let dribbleTaps: DribbleTaps?
    struct CarryTip: Decodable {
        let forward: Float
        let right: Float
        let up: Float
    }
    /// くわえて運ぶ（carry の最初のフレーム）の口先＝鼻先とあご先の真ん中（足元の中心から・モデルの単位）。子猫だけ。
    let carryTip: CarryTip?
    struct CarryPath: Decodable {
        let points: [CarryTip]
    }
    /// くわえる・置く（carryPick を 0〜1 で等分した所）の口先。子猫だけ。
    let carryPath: CarryPath?
    let clips: [Clip]
}

@MainActor
final class CatModel {
    /// 読み込んだまま（USD の上下の直しを含む）の入れ物。これを回し・動かす。
    let entity: Entity
    let skin: ModelEntity
    let info: CatClips
    private let frames: [JointTransforms]
    private let clips: [CatAction: CatClips.Clip]
    /// CatAction に無い動き（姿勢のつなぎ sitDown・lieDown）。名前で読む。
    private let extras: [String: CatClips.Clip]
    private let parents: [Int]
    /// skin の、entity から見た変換（骨の位置をモデルの座標に直す）。
    private let skinMatrix: simd_float4x4
    let headIndex: Int
    let neckIndex: Int
    /// 胸の側の背骨（向きを変える時に、体の前半を先に回す）。
    let chest: [Int]
    /// しっぽ（付け根から先へ）。
    let tail: [Int]
    let earLeft: Int
    let earRight: Int
    /// 目の色の画像（0＝開いた＝usdz のまま・1＝半分・2＝閉じた）。まぶたの骨も形も無い＝寝つく時に色の画像ごと差し替える
    /// （scripts/cat/eyelids.py が usdz と同じ所に「<名前>-eyes-half.png・-eyes-closed.png」を書く）。無い猫は空＝開いたまま。
    private let eyeTextures: [TextureResource]
    private(set) var eyeLevel = 0
    /// くわえて運ぶ口先：鼻の骨（Nose）と、その骨から見た口先の所（carry があって carryTip が書いてある時）。
    private let mouthBone: (index: Int, local: SIMD4<Float>)?
    /// 足の骨（前足＝上腕・前腕・手首から先・指／後ろ足＝もも・すね・かかとから先・指）。
    struct Leg {
        let upper: Int
        let lower: Int
        let wrist: Int
        let toe: Int
    }
    let rightLeg: Leg
    let leftLeg: Leg
    /// 4本の足（前右・前左・後ろ右・後ろ左）。
    let legs: [Leg]
    /// 4本の足の指の付け根（前右・前左・後ろ右・後ろ左）。検算用。
    let toes: [Int]
    /// 足（肩甲骨から先）以外の骨＝胴・頭・しっぽの、marks の中の番号。検算用（絵の跳びを、もともと速く動く足を除いて見る）。
    let trunkMarks: [Int]
    /// 目印（marks）の i 番目の骨の名前（最後の部分）。検算用。
    let markNames: [String]

    /// 動きが無いと読めない（読み込みで止める）ものの既定＝子猫たちの頭脳が出す動き。
    static let catActions: [CatAction] = [.stand, .walk, .trot, .run, .crouch, .windUp, .paw, .pawLeft, .jump, .lookAround, .sit, .groom, .yawn,
                                          .sleep, .dribble, .cling, .stalk]

    init(usdz: URL, clipsJSON: URL, needs: [CatAction] = CatModel.catActions) throws {
        info = try JSONDecoder().decode(CatClips.self, from: Data(contentsOf: clipsJSON))
        entity = try Entity.load(contentsOf: usdz)
        guard let skin = Self.findSkin(entity) else { throw LoadError("骨の入ったモデルが見つからない") }
        self.skin = skin
        guard let anim = skin.availableAnimations.lazy.compactMap({ $0.definition as? SampledAnimation<JointTransforms> }).first
        else { throw LoadError("動き（SampledAnimation）が見つからない") }
        guard anim.jointNames == skin.jointNames else { throw LoadError("動きと骨の並びが違う") }
        frames = anim.frames
        skinMatrix = skin.transformMatrix(relativeTo: entity)
        let names = skin.jointNames
        parents = names.map { n in
            let p = n.split(separator: "/").dropLast().joined(separator: "/")
            return names.firstIndex(of: p) ?? -1
        }
        guard parents.enumerated().allSatisfy({ $1 < $0 }) else { throw LoadError("骨の並びが親→子になっていない") }
        func index(_ last: String) throws -> Int {
            guard let i = names.firstIndex(where: { $0.split(separator: "/").last.map(String.init) == last })
            else { throw LoadError("骨 \(last) が無い") }
            return i
        }
        headIndex = try index("Head_0")
        neckIndex = try index("Spine_3")
        chest = try ["Spine_1", "Spine_2"].map(index)
        tail = try ["TailBase", "Tail_0", "Tail_1", "Tail_2", "Tail_3", "Tail_4"].map(index)
        earLeft = try index("Ear_L")
        earRight = try index("Ear_R_0")
        func leg(_ side: String) throws -> Leg {
            try Leg(upper: index("FrontLeg_\(side)_0"), lower: index("FrontLeg_\(side)_1"),
                    wrist: index("FrontLeg_\(side)_2"), toe: index("FrontLeg_\(side)_3"))
        }
        func hind(_ side: String) throws -> Leg {
            try Leg(upper: index("HindLeg_\(side)_0"), lower: index("HindLeg_\(side)_1"),
                    wrist: index("HindLeg_\(side)_2"), toe: index("HindLeg_\(side)_3"))
        }
        rightLeg = try leg("R")
        leftLeg = try leg("L")
        legs = try [rightLeg, leftLeg, hind("R"), hind("L")]
        toes = legs.map(\.toe)
        markNames = names.flatMap { n in [String(n.split(separator: "/").last ?? ""), String(n.split(separator: "/").last ?? "") + "'"] }
        trunkMarks = names.indices.filter { i in
            !names[i].split(separator: "/").contains { $0.hasPrefix("Shoulder") || $0.hasPrefix("FrontLeg") || $0.hasPrefix("HindLeg") }
        }.flatMap { [2 * $0, 2 * $0 + 1] }
        var table: [CatAction: CatClips.Clip] = [:]
        var others: [String: CatClips.Clip] = [:]
        for c in info.clips {
            guard c.start + c.frames < frames.count else { throw LoadError("区間 \(c.name) が動きの長さを超える") }
            if let a = CatAction(rawValue: c.name) { table[a] = c } else { others[c.name] = c }
        }
        for a in needs where table[a] == nil {
            throw LoadError("動き \(a.rawValue) が cat-clips.json に無い")
        }
        clips = table
        extras = others
        // 口先は骨の付け根ではない＝carry の最初のフレームで、鼻の骨から見た所を出しておく（build の carryTip と同じ所になる）。
        let nose = names.firstIndex(where: { $0.split(separator: "/").last == "Nose" })
        let clipsInfo = info
        var mouthAt: (tip: CatClips.CarryTip, clip: CatClips.Clip)?
        if let tip = clipsInfo.carryTip, let c = table[.carry] { mouthAt = (tip, c) }
        if let (tip, c) = mouthAt, let nose {
            let f = frames[c.start]
            var m = f[nose].matrix
            var p = parents[nose]
            while p >= 0 { m = f[p].matrix * m; p = parents[p] }
            // Blender（猫は -Y を向き・右は -X）→ entity（正面 +Z・上 +Y・右は -X）
            mouthBone = (nose, (skinMatrix * m).inverse * SIMD4(-tip.right, tip.up, tip.forward, 1))
        } else {
            mouthBone = nil
        }
        // 寝ている間の目。⚠️ 差し替えるのは色の画像だけ（RealityKit はつやの画像を読まない＝Blender で見えた目のつやはアプリには無い）。
        var eyes: [TextureResource] = []
        if let m = skin.model?.materials.first as? PhysicallyBasedMaterial, let open = m.baseColor.texture?.resource {
            let stem = usdz.deletingPathExtension().lastPathComponent
            let urls = ["half", "closed"].map { usdz.deletingLastPathComponent().appendingPathComponent("\(stem)-eyes-\($0).png") }
            if urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }),
               let loaded = try? urls.map({ try TextureResource.load(contentsOf: $0, withName: nil, options: .init(semantic: .color)) }) {
                eyes = [open] + loaded
            }
        }
        eyeTextures = eyes
        // 再生はしない（自動で流れないように止める）。
        skin.stopAllAnimations()
        entity.stopAllAnimations()
    }

    /// 目を替える（0＝開いた・1＝半分・2＝閉じた）。替えた時だけ true（描き直しが要る）。
    func setEyes(_ level: Int) -> Bool {
        guard level != eyeLevel, eyeTextures.indices.contains(level), var model = skin.model,
              var m = model.materials.first as? PhysicallyBasedMaterial else { return false }
        m.baseColor.texture = .init(eyeTextures[level])
        model.materials[0] = m
        skin.model = model
        eyeLevel = level
        if debug { FileHandle.standardError.write("[eyes] \(["開いた", "半分", "閉じた"][level])\n".data(using: .utf8)!) }
        return true
    }

    struct LoadError: Error, CustomStringConvertible {
        let description: String
        init(_ s: String) { description = s }
    }

    private static func findSkin(_ e: Entity) -> ModelEntity? {
        if let m = e as? ModelEntity, !m.jointNames.isEmpty { return m }
        for c in e.children { if let f = findSkin(c) { return f } }
        return nil
    }

    func duration(_ a: CatAction) -> Double { Double(clips[a]!.frames) / info.fps }

    /// 動き a がモデルにあるか（跳びかかり pounce は子猫だけ）。
    func has(_ a: CatAction) -> Bool { clips[a] != nil }

    /// 動き a の、区間の中の割合 u（0...1）の姿勢。フレームの間は混ぜる。
    func sample(_ a: CatAction, _ u: Double) -> JointTransforms { sample(clips[a]!, u) }

    /// 名前で読む動き（姿勢のつなぎ）。無ければ nil＝古いモデルでは、つなぎを挟まずに混ぜるだけになる。
    func sample(named name: String, _ u: Double) -> JointTransforms? { extras[name].map { sample($0, u) } }

    private func sample(_ c: CatClips.Clip, _ u: Double) -> JointTransforms {
        let f = Double(c.start) + min(max(u, 0), 1) * Double(c.frames)
        let i = min(Int(f), c.start + c.frames - 1)
        return Self.mix(frames[i], frames[i + 1], Float(f - Double(i)))
    }

    static func mix(_ a: JointTransforms, _ b: JointTransforms, _ t: Float) -> JointTransforms {
        if t <= 0 { return a }
        if t >= 1 { return b }
        var out = a
        for i in out.indices {
            out[i] = Transform(scale: simd_mix(a[i].scale, b[i].scale, SIMD3(repeating: t)),
                               rotation: simd_slerp(a[i].rotation, b[i].rotation, t),
                               translation: simd_mix(a[i].translation, b[i].translation, SIMD3(repeating: t)))
        }
        return out
    }

    /// 骨ごとの動きの速さ（親に対しての回転の速さ・ラジアン/秒の軸ベクトル、位置の速さ/秒）。
    struct Velocity {
        var spin: SIMD3<Float>
        var move: SIMD3<Float>
    }

    /// a から b へ dt 秒で動いた時の、骨ごとの速さ。
    static func velocity(from a: JointTransforms, to b: JointTransforms, dt: Float) -> [Velocity] {
        guard dt > 0 else { return [] }
        return a.indices.map { i in
            var dq = b[i].rotation * a[i].rotation.inverse
            if dq.real < 0 { dq = simd_quatf(vector: -dq.vector) }
            let angle = dq.angle
            let spin = angle > 1e-5 ? dq.axis * (angle / dt) : .zero
            return Velocity(spin: spin, move: (b[i].translation - a[i].translation) / dt)
        }
    }

    /// 姿勢 j を、骨ごとの速さで s 秒分だけ先へ進める（回る量は maxTurn まで）。
    static func advance(_ j: JointTransforms, _ v: [Velocity], by s: Float, maxTurn: Float = 0.35) -> JointTransforms {
        guard v.count == j.count, s > 0 else { return j }
        var out = j
        for i in out.indices {
            let w = v[i].spin * s
            let a = simd_length(w)
            if a > 1e-5 {
                let q = simd_quatf(angle: min(a, maxTurn), axis: w / a)
                out[i].rotation = simd_normalize(q * j[i].rotation)
            }
            out[i].translation = j[i].translation + v[i].move * s
        }
        return out
    }

    /// 骨 i の、entity から見た変換。
    func modelMatrix(_ joints: JointTransforms, _ i: Int) -> simd_float4x4 {
        var m = joints[i].matrix
        var p = parents[i]
        while p >= 0 {
            m = joints[p].matrix * m
            p = parents[p]
        }
        return skinMatrix * m
    }

    /// 骨 i を、モデルの縦軸（+Y）のまわりに angle だけ回す（親が傾いていても縦軸で回る）。
    func turn(_ joints: inout JointTransforms, _ i: Int, by angle: Float) {
        guard abs(angle) > 1e-4 else { return }
        rotate(&joints, i, by: simd_quatf(angle: angle, axis: [0, 1, 0]))
    }

    /// 骨 i を、entity の座標で q だけ回す（骨の付け根のまわりに）。
    func rotate(_ joints: inout JointTransforms, _ i: Int, by q: simd_quatf) {
        guard parents[i] >= 0 else { return }
        let parent = Self.rotation(modelMatrix(joints, parents[i]))
        joints[i].rotation = simd_normalize(parent.inverse * q * parent * joints[i].rotation)
    }

    /// 絵が変わったかを見る目印：骨ごとに付け根と、骨の向きに少し離した点（骨の回転も拾う）。entity の座標。
    func marks(_ joints: JointTransforms) -> [SIMD3<Float>] {
        var world = [simd_float4x4](repeating: matrix_identity_float4x4, count: joints.count)
        var out: [SIMD3<Float>] = []
        out.reserveCapacity(joints.count * 2)
        for i in joints.indices {
            // jointNames は親が先に来る並び（USD の骨組みの決まり）。
            world[i] = parents[i] >= 0 ? world[parents[i]] * joints[i].matrix : joints[i].matrix
            let m = skinMatrix * world[i]
            let o = m * SIMD4<Float>(0, 0, 0, 1), a = m * SIMD4<Float>(0, 0.05, 0, 1)
            out.append(SIMD3(o.x, o.y, o.z))
            out.append(SIMD3(a.x, a.y, a.z))
        }
        return out
    }

    func position(_ joints: JointTransforms, _ i: Int) -> SIMD3<Float> {
        let c = modelMatrix(joints, i).columns.3
        return SIMD3(c.x, c.y, c.z)
    }

    /// くわえて運ぶ口先（entity の座標）。無いモデルは nil。
    func mouth(_ joints: JointTransforms) -> SIMD3<Float>? {
        guard let b = mouthBone else { return nil }
        let v = modelMatrix(joints, b.index) * b.local
        return SIMD3(v.x, v.y, v.z)
    }

    /// 口先を goal（entity の座標）へ：首の付け根（Spine_3）を回して、口先を goal の向きへ（頭から先の形はそのまま）。
    /// ray（見下ろす視線の向き）を渡すと、口先を goal を通る視線の上へ＝画面の上で口先が goal に重なる（高さが前の動きから混ざっている途中でも）。
    /// 視線の上で合わせる時は、首の回し方を「減衰つき最小二乗」で決める＝少し回すだけで画面の上の口先が動く向きにだけ回す。
    /// ⚠️ 前は「首から口先の長さの球」と視線の交点へ回していた＝真横に歩くと首→口先が視線と直角になり、歩きで口先が前後に 0.8pt ずれる分を
    /// 戻すのに、首を手前・奥へ 0.2 rad 振り、コマごとに交点が入れ替わって頭が1コマ 9pt 跳んだ。回しきれずに残った分（真横の前後）は、首の付け根を shiftLimit までずらして埋める。
    /// 返り値＝首を回した角度（rad）。
    @discardableResult
    func aimMouth(_ joints: inout JointTransforms, to goal: SIMD3<Float>, ray: SIMD3<Float>? = nil) -> Float {
        guard let m0 = mouth(joints) else { return 0 }
        guard let ray, simd_length(ray) > 1e-6 else {
            let pivot = position(joints, neckIndex)
            let a = m0 - pivot, b = goal - pivot
            guard simd_length(a) > 1e-4, simd_length(b) > 1e-4 else { return 0 }
            let q = simd_quatf(from: simd_normalize(a), to: simd_normalize(b))
            rotate(&joints, neckIndex, by: q)
            return q.angle
        }
        let v = simd_normalize(ray)
        // （視線に直角な分＝画面の上のずれ）
        func seen(_ x: SIMD3<Float>) -> SIMD3<Float> { x - v * simd_dot(x, v) }
        var turned = simd_quatf(angle: 0, axis: [0, 1, 0])
        for _ in 0..<4 {
            guard let m = mouth(joints) else { break }
            let a = m - position(joints, neckIndex)
            let e = seen(goal - m)
            guard simd_length(e) > 1e-6 else { break }
            // 首を ω（軸×角度）回すと口先は ω×a 動く＝画面の上では seen(ω×a)。
            let j = simd_float3x3(seen(simd_cross([1, 0, 0], a)), seen(simd_cross([0, 1, 0], a)), seen(simd_cross([0, 0, 1], a)))
            let damp = Self.aimDamping * simd_length_squared(a)
            let n = j.transpose * j + simd_float3x3(diagonal: SIMD3(repeating: damp))
            let w = n.inverse * (j.transpose * e)
            let angle = simd_length(w)
            guard angle > 1e-6 else { break }
            let q = simd_quatf(angle: angle, axis: w / angle)
            rotate(&joints, neckIndex, by: q)
            turned = q * turned
        }
        // 残り（首を回しても画面の上で動かない向きの分）は、首の付け根をずらして埋める。
        if let m = mouth(joints) {
            var e = seen(goal - m)
            let limit = Self.shiftLimit
            if simd_length(e) > limit { e *= limit / simd_length(e) }
            shift(&joints, neckIndex, by: e)
        }
        return turned.angle
    }

    /// 口先合わせの減衰（首から口先の長さの2乗に掛ける＝首が少し回るだけでは口先が画面の上で動かない向きへは、ほとんど回さない）。
    private static let aimDamping: Float = 0.3
    /// 口先合わせで首の付け根をずらしてよい距離（モデルの単位＝子猫で約 1.4pt）。
    private static let shiftLimit: Float = 0.012

    /// 骨 i の付け根を delta（entity の座標）だけずらす（子の骨も一緒に動く）。
    func shift(_ joints: inout JointTransforms, _ i: Int, by delta: SIMD3<Float>) {
        guard parents[i] >= 0, simd_length(delta) > 0 else { return }
        let local = modelMatrix(joints, parents[i]).inverse * SIMD4(delta, 0)
        joints[i].translation += SIMD3(local.x, local.y, local.z)
    }

    /// reach で goal へ合わせる時の伸び具合（骨は動かさない）。
    func stretch(_ joints: JointTransforms, _ leg: Leg, to goal: SIMD3<Float>) -> Float {
        let a0 = position(joints, leg.upper), b0 = position(joints, leg.lower)
        let w0 = position(joints, leg.wrist), t0 = position(joints, leg.toe)
        return simd_length(w0 + (goal - t0) - a0) / (simd_length(b0 - a0) + simd_length(w0 - b0))
    }

    /// 前足の指の付け根（toe の付け根）を goal（entity の座標）へ。上腕・前腕の2本を曲げ伸ばしして手首を運び、
    /// 手首から先は元の向きのまま（足の裏が床に平らなまま）。返り値＝付け根から手首までの距離 ÷ 2本の長さ（1 に近いと伸びきり）。
    @discardableResult
    func reach(_ joints: inout JointTransforms, _ leg: Leg, to goal: SIMD3<Float>) -> Float {
        let a0 = position(joints, leg.upper), b0 = position(joints, leg.lower)
        let w0 = position(joints, leg.wrist), t0 = position(joints, leg.toe)
        let hand = Self.rotation(modelMatrix(joints, leg.wrist))
        let want = w0 + (goal - t0)
        let a = simd_length(b0 - a0), b = simd_length(w0 - b0)
        let need = simd_length(want - a0)
        let d = min(max(need, abs(a - b) * 1.05 + 1e-4), (a + b) * 0.995)
        // ひじの曲がり（付け根・ひじ・手首の角）を、手首までの距離 d になるように。
        let u = simd_normalize(a0 - b0), v = simd_normalize(w0 - b0)
        let now = acos(min(max(simd_dot(u, v), -1), 1))
        let target = acos(min(max((a * a + b * b - d * d) / (2 * a * b), -1), 1))
        let n = simd_cross(u, v)
        if simd_length(n) > 1e-5 {
            rotate(&joints, leg.lower, by: simd_quatf(angle: target - now, axis: simd_normalize(n)))
        }
        // 上腕ごと振って、手首を狙いの向きへ。
        let w1 = position(joints, leg.wrist)
        rotate(&joints, leg.upper, by: simd_quatf(from: simd_normalize(w1 - a0), to: simd_normalize(want - a0)))
        // 手首から先は元の向きに戻す。
        let parent = Self.rotation(modelMatrix(joints, parents[leg.wrist]))
        joints[leg.wrist].rotation = simd_normalize(parent.inverse * hand)
        return need / (a + b)
    }

    /// 足の運び a の1周期を steps に分けた所ごとの、4本の足（legs の順）の指の付け根（entity の座標）。
    func toePath(_ a: CatAction, steps: Int) -> [[SIMD3<Float>]] {
        (0..<steps).map { k in
            let j = sample(a, Double(k) / Double(steps))
            return toes.map { position(j, $0) }
        }
    }

    /// 変換の回転だけ（大きさを外して）。
    static func rotation(_ m: simd_float4x4) -> simd_quatf {
        func col(_ c: SIMD4<Float>) -> SIMD3<Float> { simd_normalize(SIMD3(c.x, c.y, c.z)) }
        return simd_quatf(simd_float3x3(col(m.columns.0), col(m.columns.1), col(m.columns.2)))
    }
}
