import CoreGraphics
import Foundation

// 座標はすべて AppKit のグローバル座標（ポイント・左下原点・y上向き）。
// 頭脳は「今のカーソル位置」を受け取って「猫の姿勢」と「カーソルの移動先（あれば）」を返すだけ。
// 実際にカーソルを動かすのはアプリ側。クリック等の入力はこの層には存在しない。

/// 猫の状態。前足でつつくのと端へ押すのは一続きの動作なので `pushAway` 1つにまとめている。
public enum CatMode: String, Sendable, CaseIterable {
    case wander      // 散歩・座る・毛づくろい・あくび
    case notice      // カーソルに気づいて身を低くする
    case startle     // ビクッ（急に大きく動いた時）
    case lookAround  // 見失ってキョロキョロ
    case chase       // 追いかける
    case windUp      // ドリブルの前の溜め（身を低くして後ろ足で足踏み・お尻フリフリ）。この間に動かされたら、溜めをやめて追い直す
    case dash        // 狙った場所へ突っ込む（カーソルが逃げても気づかない）。そこにカーソルがあればドリブルを始める
    case dribble     // 走ってきた勢いのまま、止まったカーソルを両前足で交互に叩いて転がしていく（端が近ければ端まで）
    case pounce      // 走ってきた勢いのまま跳びかかり、両前足で押さえて着地する（子猫）。跳んでいる間は止まらない
    case miss        // 空振り。何もない所を叩いて行き過ぎ →「あれ？」→ キョロキョロ →（照れ隠しの毛づくろい）
    case hiss        // 威嚇（子猫）。横向きになって背中を山にし、横へ跳ねる（体が向いていない方へ動く唯一の状態）。ビクッの代わりにたまに
    case carry       // 止まったカーソルを口でくわえて、ふつうに歩いて別の所へ持って行って置く（子猫）。チョンの代わりにたまに。動かされたらその tick で放す
    case pushAway    // 止まったカーソルをチョンチョンして端へ
    case cling       // 触っている時にゆっくり動かされて、カーソルにしがみついたまま引きずられる
    case bored       // 飽きた（そっぽを向く）
    case sleep       // 隅で丸くなって寝る
}

/// 描画側が描き分ける動作。
public enum CatAction: String, Sendable {
    case stand, walk, run, crouch, windUp, paw, pawLeft, jump, lookAround
    case sit, groom, yawn, sleep
    /// 速足（歩きと走りの間の速さ。斜めの足が一緒に着く）。
    case trot
    /// 忍び足（身を低くしたまま歩く・歩幅は walk と同じ）。獲物のすぐそばで、チョンの合間に寄る・向き直る時。
    case stalk
    /// 走りながら両前足で交互に叩く（右が gaitPhase の 0・左が π で着く＝叩く）。
    case dribble
    /// 腹ばいで両前足をカーソルに掛けて、引きずられる（両前足の先＝pawTip。引きずられた距離で gaitPhase が進む＝後ろ足がばたつく）。
    case cling
    /// 跳びかかる（沈んで跳び、両前足を伸ばして、しがみつきの始まりの腹ばいで着地する）。actionTime ÷ pounceTime でこする。
    case pounce
    /// ふみふみ（立ったまま前足を交互に踏む・子猫・自由行動の時だけ）。
    case knead
    /// 棒寝（うつ伏せで、前足は前へ・後ろ足は後ろへ伸ばして寝る・子猫）。寝る時にたまに sleep の代わり。
    case sleepFlat
    /// うつ伏せ寝（腹ばいで、両前足を顔の前で重ねて顔を伏せ、後ろ足は体の下にたたむ・子猫）。寝る時にたまに sleep の代わり。
    case sleepProne
    /// ぴょんこ（前足・後ろ足をそろえて跳ねながら進む・子猫）。足の運びの1つ＝gaitPhase でこする（1区間＝3回跳んで、最後の跳びの前の着地でよろける）。
    case hop
    /// 肉球のチョン（横払い paw swipe・子猫のチョンの主役）。前足を外へ振りかぶってから、肉球を内へ向けて横から払う（右・左）。
    /// paw と同じく pawExtension でこする（0＝構え＝paw の 0 と同じ姿勢・1＝カーソルに外側から触れた所）。
    case swipe, swipeLeft
    /// 威嚇（子猫）。横向きで背中を山にして足を突っ張り、しっぽを下げて膨らませ、その場で口を開けてシャーッ（跳ねない）。actionTime ÷ hissTime でこする。
    /// 体を横へずらすのは頭脳（3D の HISS_HOPS の宙にいる間だけ＝CatTuning.hissHops・今は空＝ずらさない）。耳は描く側で倒す（earsBack）。
    case hiss
    /// 「にゃー」と鳴く（friend＝しっぽをチョンチョンされた兄がビクッ→振り向いて鳴く）。立ったまま頭を少し上げて、口を少しだけ開ける。
    /// 振り向くのは体の向き（頭脳）と見る先（描く側）＝3D の動きは頭を左右へ回さない。actionTime ÷ 3D の meow の長さでこする（ループしない）。
    case meow
    /// 伸び（自由時間に寝て、しばらくして自分で起きた時）。
    /// 立ったまま前伸び（前足を前へ・胸を床へ・お尻は高く・あくび）→後ろ伸び（片方の後ろ足を後ろへ）。actionTime ÷ `CatTuning.stretchTime` でこする（ループしない）。
    case stretch
    /// くわえて運ぶ（子猫）。頭を上げて口先（position + pawTip）でカーソルをくわえたまま、ふつうの歩きで歩く。足の運びの1つ
    /// ＝gaitPhase でこする（1区間で carryStride 進む＝歩きと同じ歩幅）。
    case carry
    /// くわえて速足（小走り）で運ぶ（運ぶ回の carryTrotChance）。
    /// carry と同じ口先（3D の首で速足の弾み・左右の振れを打ち消して carryTip にそろえてある）。1区間で carryTrotStride 進む（速足と同じ歩幅）。
    case carryTrot
    /// くわえる（子猫）。体ごと沈んで口先を床へ下ろし、起きる（落とす時は使わない＝歩きながら落とす）。pawExtension でこする（0＝頭を上げてくわえた形・1＝頭を床へ下ろした形）。
    case carryPick

    /// 足の運び（gaitPhase で区間をこする・進む分だけ足が回る）。
    public static let gaits: Set<CatAction> = [.walk, .stalk, .trot, .run, .hop, .carry, .carryTrot]
    /// くわえて運んでいる足の運び（歩き・速足）＝口先が pawTip。
    public var isCarry: Bool { self == .carry || self == .carryTrot }

    /// 前足でつつく動き（右・左。つま先でつつく paw と、横から払う swipe）。
    public var isPaw: Bool { self == .paw || self == .pawLeft || self == .swipe || self == .swipeLeft }
    /// 左の前足でつつく動きか。
    public var isLeftPaw: Bool { self == .pawLeft || self == .swipeLeft }

    /// 体の構え。構えが変わる時（座る→立つ など）は、3D 側がつなぎの動きを挟む。
    public enum Posture: Sendable { case up, sitting, lying, sprawl }
    public var posture: Posture {
        switch self {
        case .sit, .groom, .yawn: .sitting
        case .sleep, .sleepFlat, .sleepProne: .lying
        case .cling: .sprawl
        default: .up
        }
    }
}

public struct CatPose: Sendable {
    /// 足元の中心（グローバル座標）。
    public var position: CGPoint
    /// 向き（画面上の角度・ラジアン）。0＝右・π/2＝上＝奥へ（背中が見える）・-π/2＝下＝手前へ（顔が見える）。
    /// 頭脳は向きを瞬時に変える。3D 側は floorYaw で床の上の角度に直し、なめらかに回す。
    public var heading: CGFloat = 0 {
        didSet {
            let c = cos(heading)
            if abs(c) > 0.2 { facing = c > 0 ? 1 : -1 }
        }
    }
    /// 横から見た仮のシルエット用：+1＝右向き、-1＝左向き。真上・真下を向いた時は直前の左右のまま。
    public private(set) var facing: CGFloat = 1
    public var action: CatAction = .sit
    /// 今の action が始まってからの秒数。
    public var actionTime: Double = 0
    /// 歩き・走りの足の位相（ラジアン）。
    public var gaitPhase: Double = 0
    /// 前足の伸び具合 0...1。
    public var pawExtension: CGFloat = 0
    /// 前足の先の位置（足元からの画面上の差）。チョンの時はカーソルの位置に合う（右か左かは action）。
    /// ドリブルの時は、最後に叩いた（着いている）前足の所。くわえて運ぶ（carry）間は口先＝カーソルの所。
    public var pawTip = CGVector(dx: 40, dy: 0)
    /// 目で追う先（グローバル座標）。nil なら正面。
    public var lookAt: CGPoint?
    /// 耳を後ろへ倒す量（イカ耳・0...1）。威嚇の間は 1・周りで細かく動かされて不機嫌な時はその手前。描く側が耳だけに重ねる。
    public var earsBack: CGFloat = 0
    /// 動きながらでも、見る先（lookAt）へしっかり顔を向ける（描く側は速足・走りの間も頭を回す角度を抑えない）。
    /// friend：くわえて運ぶ相手の後ろをついて行く間。
    public var keenLook = false
    /// 起こされたが、まだ寝そべっている（`CatTuning.wakeDelay` の間）＝描く側は目を開ける。
    public var groggy = false
    /// 前足の先の高さ（床から・pt）。nil＝チョンの姿勢のまま（床の上のカーソル）。friend で相手のしっぽの先をチョンチョンする間だけ
    /// ＝描く側は pawTip をこの高さの点として前足を合わせる（しっぽは床から浮いている＝床の高さのまま合わせると、画面の上でずれた）。
    public var pawHeight: CGFloat?
    /// 寝ている間に、しっぽの先を持ち上げる量（0＝床に置いたまま・1＝いちばん上）。friend で弟がそばで起きて見ている間だけ
    /// まとめる役（`CatFriends.tailBeat`）が入れる＝頭脳は触らない・描く側がしっぽの先の骨を持ち上げる。
    public var tailLift: CGFloat = 0
    /// 見ているしっぽの先の持ち上げ量（0...1・nil＝見ていない）。friend で寝ている兄のしっぽを見ている弟だけ
    /// ＝描く側は頭をしっぽの上下に合わせて上げ下げする（見る先＝lookAt はそのしっぽの先の真下の床）。
    public var watchLift: CGFloat?
    /// ゆらゆらの位相（rad・nil＝揺れていない）。friend でミュージックのウィンドウの中に並んで座っている間だけ
    /// まとめる役（`CatFriends`）が入れる＝π で1拍・頭脳は触らない・描く側が拍ごとに首を縦に振る。
    public var groove: Double?

    public init(position: CGPoint) { self.position = position }
}

public struct CatOutput: Sendable {
    public var pose: CatPose
    public var mode: CatMode
    /// カーソルの移動先。nil なら動かさない。
    public var warp: CGPoint?
    /// true＝カーソルは前足から離れて転がっている（ドリブルで叩いた後・チョンで前足の届かない先まで弾いた後）。
    /// false で warp がある時は、前足の先がカーソルの上にある。
    public var rolling = false
    /// 次の tick までの推奨フレームレート（負荷を抑えるため）。
    public var frameRate: Double
}

/// 動きの数値。カーソルを動かしてよい量の上限もここで決める。
public struct CatTuning: Sendable {
    public var wanderSpeed: ClosedRange<CGFloat> = 50...85
    /// 散歩の行き先＝画面の内側から引いた所を真ん中へ (1−これ) 倍に寄せ、
    /// 今いる所の真ん中からのずれの反対へこれだけ足す（今いる所の反対側＝画面を横切る所を選びやすい・足して画面の内側に収まる）。
    public var wanderCross: CGFloat = 0.45
    /// 散歩の道（「まっすぐにしか進まない、をやめる」）＝行き先へまっすぐでなく、横へふくらませて曲がりながら歩く。
    /// ふくらみ＝歩き出す向きが行き先からこの角度（rad・向きは乱数）ずれる大きさ・上限 `wanderBendMax`（床の上の pt）・これより短い道はまっすぐ（`wanderBendFrom`）。
    /// ⚠️ ふくらみを道の長さの割合で決めると、長い S 字は出だしが 60° 近く横へ開いた＝出だしの角度で決める。
    public var wanderBend: ClosedRange<CGFloat> = 0.35...0.75
    public var wanderBendMax: CGFloat = 240
    public var wanderBendFrom: CGFloat = 160
    /// 1回だけふくらむ（弧）か、左右へ1回ずつ（S 字）か＝S 字になる割合。
    public var wanderWiggle: Double = 0.4
    /// 曲がる道は、今いる所から道の上でこれだけ先（床の上の pt）を狙って歩く。
    public var wanderLead: CGFloat = 70
    public var stalkSpeed: CGFloat = 70
    /// 弾いたカーソルを追って歩く速さ（歩きの運びのまま）。
    public var followSpeed: CGFloat = 105
    public var walkSpeed: CGFloat = 170
    public var runSpeed: CGFloat = 430
    public var runDistance: CGFloat = 200
    /// 歩き・走りの1周期（足が一巡り）で床の上を進む距離（ポイント）。3D の猫の歩幅（cat-clips.json の stride × 表示の倍率）に合わせる
    /// ＝アプリは起動時にモデルから入れ直す。既定値は今のモデル＝子猫（倍率 119pt/単位＝cat-clips.json の pointsPerUnit）の値。
    public var walkStride: CGFloat = 47.6
    public var trotStride: CGFloat = 71.4
    public var runStride: CGFloat = 101.2
    /// 足の運びを切り替える速さ（pt/秒）。これより速ければ速足・走り。遅くなる時は少し下まで同じ運びを続ける（行ったり来たりしない）。
    public var trotAbove: CGFloat = 115
    public var runAbove: CGFloat = 300
    /// 画面の上下（床の奥行き）へ進む時に、画面の上の速さを落とす度合い（0＝どの向きも画面の上で同じ速さ・1＝床の上で同じ速さ）。
    /// 床の奥行きは画面の上下に floorTilt 倍に縮んで見える＝画面の上で同じ速さだと、上下へ進む時は足が 1/floorTilt 倍（2.5 倍）速く回って
    /// 「早送り」「ガクガク」に見えた。
    /// 速さ（walkSpeed 等）は横へ進む時の画面の速さ。上下へは (1/floorTilt)^depthEase 分の1＝足の回りは (1/floorTilt)^(1−depthEase) 倍。
    public var depthEase: CGFloat = 0
    /// 走りだけ、上下（床の奥行き）へ進む時に足の回りを落とす度合い（画面の速さは変えない）＝1周期で進む床の距離を depth^runDepthStride 倍に見なす
    /// （depth＝床の距離÷画面の距離＝横 1〜上下 1/floorTilt）。0.38＝上下で歩幅 約1.4倍＝足の回り 1秒に約10.6→約7.5周期・横は約4.3周期のまま。
    /// 上下へ走る間は着いている足が床の上を約3割ずれる（画面では奥行きの分 floorTilt 倍に縮む）。
    /// ⚠️ 走りの歩幅を全部の向きで伸ばすと、横移動が遅く浮いて見える。画面の速さは落とさない（子猫は速い方がよい）。
    public var runDepthStride: CGFloat = 0.38
    /// 走り出し・止まる時の速さの変わり方（pt/秒²）。一瞬で最高の速さになる・ぴたっと止まるのは作り物に見える。
    public var acceleration: CGFloat = 1300
    public var braking: CGFloat = 1100
    /// 足踏みで溜めた後・狙って突っ込む時の飛び出し（溜めた分、ふだんより鋭い）。
    public var pounceAcceleration: CGFloat = 4000
    /// 止まる寸前まで落とす速さ（これより遅くはならない＝最後が間延びしない）。
    public var arriveSpeed: CGFloat = 45
    /// 向きを変える速さ（床の上・ラジアン/秒）。歩く時は小回りがきき、走っている時は大回りになる。
    public var turnRate: CGFloat = 7.5
    public var runTurnRate: CGFloat = 5
    /// 行きたい方とのずれ（ラジアン）がこれより大きい間は、進まずにその場で足を踏み替えて向き直る。
    public var pivotAngle: CGFloat = 1.2
    /// その場で向き直る時の足の運び（足の運びの1周期で回る角度・ラジアン）＝歩幅によらない。
    /// ⚠️ 前は「1ラジアンで足が歩く距離 12pt」だった＝子猫の歩幅（約143pt）では1周期で約12ラジアン回り、足をほとんど動かさずに
    /// 体が台の上で回った。
    /// 足の回る速さは pivotTurnRate ÷ pivotCycle（1.5 周期/秒＝歩く時の足の速さに近い）。⚠️ 1周期 1.6 rad（2.8 周期/秒）だと、猫のまわりで
    /// 素早く回された時に「とんでもなく速い足踏み」になった。回る速さを落として合わせると、追い越して振り返るのが遅れて
    /// CatSim A（止めてから3秒以内にチョン）が落ちた＝1周期で回る角度の方を大きくした（描く側が足を床に留めるので、滑りは増えなかった）。
    public var pivotCycle: CGFloat = 3.0
    /// その場で向き直る速さ（床の上・ラジアン/秒）＝歩きながら曲がる turnRate より遅い。
    public var pivotTurnRate: CGFloat = 4.5
    /// 座った・寝た姿勢から立ち上がるのにかかる間（秒）。この間は歩き出さない（3D 側が立ち上がる動きを見せる）。
    public var riseTime: Double = 0.5
    public var wakeTime: Double = 1.6
    /// 起こされてから起き上がり始めるまで（秒）＝目は開けるが、まだ寝そべっている（`CatPose.groggy`）。既定 0＝すぐ起きる（乱数も引かない）。
    /// friend の弟（マンチカン）は長い（`asYounger`）。
    public var wakeDelay: ClosedRange<Double> = 0...0
    /// friend：寝ている所をもう1匹にチョンチョンされて起きる時、目を開けて寝そべったままでいる間（秒・wakeDelay が 0 の猫だけ＝長い猫はそちら）。
    public var nudgeWake: ClosedRange<Double> = 0.7...1.3
    /// friend：起こされて、また寝る時に、立ち上がってから相手を見ている間（秒・その後に同じ所・同じ向きで寝直す）。
    public var snoozeStand: ClosedRange<Double> = 1.2...2.2
    /// 腹ばい（引きずられた後）から起き上がる間。
    public var sprawlRiseTime: Double = 0.3
    /// そばで落ち着いた猫が、また歩き出すカーソルとの距離（床の上）。この内側でカーソルが少し動いても、目と頭で追うだけ
    /// ＝カーソルにつられて体が床を滑らない（歩いていないのに引っ張られて見えた）。
    public var comfort: ClosedRange<CGFloat> = 23...71
    /// 落ち着いている時、カーソルが体の向きからこれ（ラジアン）より外れたら、足を踏み替えて向き直る（それまでは首だけで追う）。
    public var settleTurn: CGFloat = 0.85
    /// 前足の届く距離（床の上で。画面上では、奥・手前へは floorTilt 倍に縮んで見える）＝3D の前足を伸ばしきった所。
    /// アプリは起動時にモデルから入れ直す（＝前足を伸ばしきった所 pawTip.forward × 画面の大きさ pointsPerUnit・猫ごと）。
    /// 子猫は黒猫（52・体長 約133pt）より小さく見せる＝40（体長 約105pt）。前足まわり・チョンの距離はこれに合わせて測り直した。
    public var pawReach: CGFloat = 40
    /// チョンの前に、カーソルを体の前のこの距離（床の上）に置いて構える。弾いた後も少し前足で追えるように、
    /// 伸ばしきり（pawReach）より手前にする。
    public var tapReach: CGFloat = 28
    /// 立ち位置を変えずに前足で触れる範囲（床の上・猫から見て前へ tapZone・使う前足の側へ pawWide まで・反対側へ pawCross まで）。
    /// カーソルがこの中にあれば、その場で叩く（1回ごとに立ち位置を合わせ直すと、せかせか動いて見える）。3D の前足で測った範囲の内側。
    public var tapZone: ClosedRange<CGFloat> = 22...33
    public var pawWide: CGFloat = 14
    /// 前足が、体の真ん中を越えて反対側へ届く距離（床の上・3D の前足で測った＝これ以上は伸びきって届かない）。
    public var pawCross: CGFloat = 2
    /// 弾いたカーソルを前足で追える前の端（床の上）。これより先へは、カーソルだけが滑っていく。
    /// （3D の指の付け根は床から少し浮いている＝描く側では床の上で数 pt 先になる。その分、伸ばしきりより手前にする）
    public var pawFollow: CGFloat = 37
    /// 手前（画面の下）を向いた時に、前足で追える前の端・構える所・その場で叩く範囲が手前へ縮む分（真下を向いた時・床の上・pt）。
    /// 浮かせた前足（横払い）は、手前を向くと床の上でその高さの分だけ先へ伸ばすことになる（見下ろしが浅いほど大きい）。
    /// アプリは起動時にモデルで測って入れる（頭脳の既定は 0＝CatSim の動きを変えない）。
    public var pawFollowDown: CGFloat = 0
    /// 立つ時に、カーソルを使う前足の側へこれだけずらす（床の上）。
    public var tapLane: CGFloat = 8
    /// チョンで、同じ前足が続く割合（ふだんは左右交互）。
    public var samePawChance: Double = 0.2
    /// 押す時に、横向きから上（奥）へ向いてよい角度（ラジアン）。奥を向くと前足が頭の陰になり、カーソルが背中の上に浮いて見える
    /// （カーソルは猫より必ず上に描かれる）。上の端へは、この角度で横に並んで横から叩く。
    public var maxUpTilt: CGFloat = 0.35
    /// 見下ろした床の奥行きが、画面の上下に縮んで見える割合（＝見下ろし角の sin・3D のカメラもこれで決まる・preview.py の FLOOR_TILT とそろえる）。
    /// 0.4＝約24°（Meshy の画面くらい）。0.7（約44°）では上から見すぎて違和感があった。
    public var floorTilt: CGFloat = 0.4
    /// じっとしている時（気づいた・そばで見ている）に、奥（上）へ向いてよい角度（画面上・ラジアン）。
    /// 真上を向くと、見下ろした細い体が縦の棒に縮んで顔も隠れる（後ろ姿がかわいくない）
    /// ＝斜め後ろまでにして、顔はカーソルへ振り向かせる（横顔が見える）。
    public var restUpTilt: CGFloat = 0.75
    /// 押す時に、猫の向きが端の向きからずれてよい角度（ラジアン）。横から叩き寄せる形まで。
    public var pushSideAngle: CGFloat = 1.4

    public var noticeEnergy: CGFloat = 25
    public var wakeEnergy: CGFloat = 120
    public var startleSpeed: CGFloat = 3200
    /// ビクッ（跳ねる）の長さ（秒）。3D はこの間に jump の動きを1回やり切る。
    public var startleTime: Double = 0.35
    public var teleportDistance: CGFloat = 600
    public var stillDelay: Double = 0.2
    public var sleepAfter: Double = 180
    /// 寝てから自分で起きるまで（秒）＝この間でばらつかせる。起きたら伸びをして（`stretches`）自由時間へ。
    /// 上限 0＝自分では起きない。ばらつきは乱数を引かずに決める（`spread`＝CatSim の seed ごとの流れを変えない）。
    public var selfWake: ClosedRange<Double> = 1500...2100
    /// 寝る場所までの距離（pt）＝今いる所から少し歩いた所。
    public var bedWalk: ClosedRange<CGFloat> = 60...220
    /// 丸まって寝る向き＝真手前（−π/2）からこの角度（ラジアン）まで。外れていたら寝る前に向き直る（奥を向くと背中しか見えない）。
    public var curlBedSpread: CGFloat = 0.75
    /// 棒寝・うつ伏せ寝の向きの上限＝sin(向き) がこれを超える（奥を向く）なら寝る前に横へ向き直る（奥を向くとお尻と後ろ足しか見えない）。
    public var flatBedUp: CGFloat = 0.3
    /// 寝る前に向き直る先のばらつき＝丸まる寝姿は端から内側へ curlBedSpread のこの割合まで・棒寝とうつ伏せ寝は横から手前へこの角度（ラジアン）まで。
    public var bedTurnSpread: CGFloat = 0.7
    /// CatSim が「ユーザーが動かした」とみなす距離（頭脳は丸めの範囲で判定する）。
    public var warpTolerance: CGFloat = 1.5

    /// 1 tick にカーソルを動かしてよい量の上限（ポイント）。チョンもドリブルも、これを超えて動かさない。
    public var warpStep: CGFloat = 8
    /// チョン1回でカーソルが動く距離（床の上・ポイント）。ちょん（前足でつつく）／ぺしっ（弾いて滑らせる）／おさえてから、ずらす。
    public var dabLength: ClosedRange<CGFloat> = 7...13
    public var swatLength: ClosedRange<CGFloat> = 23...40
    public var pressLength: ClosedRange<CGFloat> = 3...6
    /// チョンの出し方の割合（残りが「ちょん」）。ぺしっ／おさえる／おそるおそる手を出して引っ込める。
    public var swatChance: Double = 0.24
    public var pressChance: Double = 0.1
    public var shyChance: Double = 0.1
    /// 「ちょん」を同じ前足で続けて出す割合（チョチョン）。
    public var doubleChance: Double = 0.4
    /// チョンとチョンの間（秒）。ときどき長く間を置いて、じっと見る。
    public var tapGap: ClosedRange<Double> = 0.25...0.6
    public var tapPause: ClosedRange<Double> = 0.8...1.7
    public var pauseChance: Double = 0.22
    public var edgeInset: CGFloat = 2

    /// しがみつき：前足で触っている時に、これより遅く動かされたら、両前足を掛けたまま引きずられる（pt/秒）。
    public var clingCatchSpeed: CGFloat = 280
    /// これより速く動かされたら、振りほどかれる（pt/秒）。
    public var clingLoseSpeed: CGFloat = 520
    /// しがみついている間に、引かれる方へ向き直る速さの上限（床の上の角度/秒）。上限が無いと、押さえた猫のすぐ横や近くを通るように
    /// 動かされた時に、向きが一気に跳んで高速回転した。
    public var clingTurnRate: CGFloat = 2.0
    /// 引かれる方が、向いている方からこれ（床の上の角度）より外れたら、前足が外れて離す（真横〜後ろへは掴んでいられない）。
    public var clingLetGo: CGFloat = 0.9
    /// 引きずられている間の、足元の中心から両前足の先までの距離（床の上）。アプリはモデル（clingTip）から入れ直す。
    public var clingReach: CGFloat = 42.9
    /// 引きずられる距離ごとに、後ろ足が1回ばたつく（床の上）。
    public var clingStride: CGFloat = 54
    /// 自分から手を離すまでの長さ（秒）。
    public var clingTime: ClosedRange<Double> = 5...11
    /// そばで落ち着いている時に、前足の届く所へゆっくり入ってきたカーソルへ飛びついて掴む割合と、
    /// 一度離してから次に飛びつくまでの間（秒）。
    public var grabChance: Double = 0.4
    public var grabRest: ClosedRange<Double> = 6...14

    /// 遠くから走ってきた時に、減速せずにそのままドリブルに入る割合。
    public var dribbleChance: Double = 0.5
    /// ドリブルするか。しない猫（子猫＝あんなに上手にできるわけがない）は、足踏みして飛び込むことはあるが、
    /// 着いたらふつうのチョンチョン。⚠️ 乱数の引き方は変えない（しない時も同じだけ引いてから取りやめる）。
    public var dribbles = true
    /// 走るか。走らない猫（マンチカン）は、遠くのカーソルへも速足で急ぐ（その速さ＝runSpeed）。
    /// 走ってきた勢いで出る動き（跳びかかり・追い越し・足踏みからのダッシュ）は `tuned(for:)` が切る。
    public var runs = true
    /// 遠くから走ってきた時、止まったカーソルに跳びかかって両前足で押さえるか（子猫）。
    /// 押さえたら少し確かめてから起き上がってチョンチョン。押さえている間に動かされたら、しがみつきと同じ。
    public var pounces = false
    /// 遠くから走ってきた回のうち、跳びかかる割合（毎回だと多すぎた）。跳ばない回は、離れた所から減速して
    /// 忍び足に切り替え、身を低くしたまま寄ってからチョンチョン（走る勢いのまま手前でぴたっと止まらない）。
    public var pounceChance: Double = 0.4
    /// 跳ばない回に、忍び足に切り替える距離（pt）。
    public var sneakDistance: CGFloat = 140
    /// 跳ぶ距離（体が床の上を進む分・pt）。前足はさらに clingReach だけ先に着く。
    public var pounceLeap: CGFloat = 100
    /// 跳びかかりの長さ（秒）＝3D の pounce の長さ（アプリが起動時にモデルから入れ直す）。
    public var pounceTime: Double = 0.667
    /// 跳ぶ向きとカーソルの向きの差がこれ（床の上の角度）より大きい間は跳ばない（横っ跳びに見える）。
    public var pounceAim: CGFloat = 0.6
    /// 押さえてから、起き上がってチョンチョンを始めるまで（秒）。
    public var pinTime: ClosedRange<Double> = 0.8...1.6
    /// ふみふみするか（子猫）。自由行動の時（カーソルと遊んでいない時）だけ＝散歩の途中で休む時と、寝る前。
    /// ⚠️ 乱数はこのフラグの内側で引く（しない猫の引き方を変えない＝CatSim の seed がずれない）。
    public var kneads = false
    /// 散歩の途中で休む時に、ふみふみする割合。
    public var kneadChance: Double = 0.3
    /// 寝る場所に着いた時に、寝る前にふみふみする割合と長さ（秒）。
    public var kneadBeforeSleepChance: Double = 0.6
    public var kneadBeforeSleep: ClosedRange<Double> = 2.5...5
    /// 寝る時に、丸まる代わりにときどき棒寝にするか（子猫）と、その割合。
    public var sleepsFlat = false
    public var flatSleepChance: Double = 0.25
    /// 寝る時に、ときどきうつ伏せ寝にするか（子猫）と、その割合（棒寝と同じ乱数で決める＝引く回数は変えない）。
    public var sleepsProne = false
    public var proneSleepChance: Double = 0.25
    /// 寄って行く途中に、歩き・走りの代わりにたまにぴょんこ（子猫）。寄り始める時に1回決める＝その割合。
    /// ⚠️ 乱数はこのフラグの内側で引く（しない猫の引き方を変えない）。
    public var hops = false
    public var hopChance: Double = 0.3
    /// ぴょんこの速さ（pt/秒）と、続ける区間の数（1区間＝3回跳ぶ）。区間の頭（4本とも床に着いた所）で跳び始め・跳び終える。
    public var hopSpeed: CGFloat = 105
    public var hopSections: ClosedRange<Int> = 1...2
    /// ぴょんこの1区間で床の上を進む距離。アプリは起動時にモデル（stride.hop × 倍率）から入れ直す。
    public var hopStride: CGFloat = 114.2
    /// チョンを肉球の横払い（swipe）でするか（子猫＝チョンの主役）。しない猫は、つま先でつつくだけ。
    /// ちょん・ぺしっを横払いにする（おさえる・おそるおそるは、つま先のまま）。⚠️ 乱数はこのフラグの内側で引く。
    public var swipes = false
    /// ちょん・ぺしっのうち、横払いでなく、つま先でつつく割合（最初の1回は必ず横払い）。
    public var toeTapChance: Double = 0.25
    /// 横払いで、カーソルを払う側（右前足なら猫の左）へ寄せて弾く角度（床の上・ラジアン）。端の方へ弾く向きに足す。
    public var swipeAngle: ClosedRange<CGFloat> = 0.35...0.6
    /// 横払いの構え（振りかぶり終わり）の pawExtension＝3D の swipe の SWIPE_HIT と同じ値。
    public var swipeHover: CGFloat = 0.35
    /// 威嚇（子猫）するか。カーソルが急に自分の方へ来た時（ビクッの代わりに hissChance）と、
    /// 周りでやたらかちゃかちゃ動かされた時（行ったり来たりの回数 fidget が fidgetHiss を超えた時）。fidgetEars を超えたらイカ耳だけ。
    /// ⚠️ 乱数はこのフラグの内側で引く。
    public var hisses = false
    public var hissChance: Double = 0.4
    /// 「自分の方へ来た」＝動く向きが猫の方からずれていない（猫への向きとの cos がこれ以上）・そのまま進むと猫から hissNear 以内（床の上）を通る。
    /// （急に動いたと分かるのは動き出しの tick＝カーソルはまだ遠い＝着いた所では見ない）
    public var hissApproach: CGFloat = 0.8
    public var hissNear: CGFloat = 260
    /// 行ったり来たり（動く向きが前に動いた時と逆＝内積が負）を数える範囲（猫からの床の上の距離）と、数えた回数が半分に減るまでの秒数・1回に数える最小の動き・
    /// 前に動いた時を覚えておく長さ（秒・これより間が空いたら続きとみなさない）。
    public var fidgetMemory: Double = 0.4
    public var fidgetRadius: CGFloat = 170
    public var fidgetHalfLife: Double = 0.8
    public var fidgetStep: CGFloat = 2
    public var fidgetEars: CGFloat = 3
    public var fidgetHiss: CGFloat = 7
    /// イカ耳だけの時の倒し方（威嚇の時は 1）と、かちゃかちゃが止んでから耳を戻し始めるまで（秒）。
    public var grumpyEars: CGFloat = 0.6
    public var earsHold: Double = 1.5
    /// 次に威嚇するまでの間（秒）。
    public var hissRest: Double = 6
    /// 威嚇の長さ（秒）＝3D の hiss の長さ（アプリが起動時にモデルから入れ直す）。
    public var hissTime: Double = 2.4
    /// 宙にいる間（蹴る・着く＝hissTime の割合）＝3D の clips.py の HISS_HOPS とそろえる。この間だけ体を横へずらす。
    /// 空＝跳ねない。
    public var hissHops: [(off: Double, land: Double)] = []
    /// 「にゃー」と鳴けるか（friend・3D に meow がある時＝アプリが起動時に入れる）・長さ（秒）＝3D の meow の長さ（アプリが起動時にモデルから入れ直す）。
    public var meows = false
    public var meowTime: Double = 1.2
    /// 伸びができるか（3D に stretch がある時＝アプリが起動時に入れる）・長さ（秒）＝3D の stretch の長さ（アプリが起動時にモデルから入れ直す）。
    public var stretches = false
    public var stretchTime: Double = 4.0
    /// 1回跳ぶごとに横へずれる距離（床の上・pt）。カーソルから離れる側へ。
    public var hissShift: CGFloat = 9
    /// くわえて運ぶか（子猫）。止まったカーソルに、チョンの代わりにたまに（最初の1回はチョン）。
    /// ⚠️ 運ぶ間は毎 tick カーソルを動かす＝ユーザーが動かしたら、その tick で放す（毎 tick 動かし続けて取り返せなかった前例）。
    /// ⚠️ 乱数はこのフラグの内側で引く。
    public var carries = false
    /// チョンを始める時に、代わりにくわえる割合と、次にくわえるまでの間（秒）。
    public var carryChance: Double = 0.12
    public var carryRest: Double = 10
    /// 行き先＝carryEdgeChance で端まで（行く向きの端＝画面の端から carryMargin 内側が、画面の上で carryEdgeReach までにある時）。
    /// それ以外（端が遠い時も）は、床の上で carryLength 先で歩きながらぽとりと落とす。向きは今向いている方から carryTurn まで曲がってよい（床の上の角度）。
    /// 端まで運ぶ回は carryEdgeTurn まで曲がって（振り返って）近い端を探す。
    /// ⚠️ 端を今向いている方の ±carryTurn・400pt 以内だけで探していた間は、実機（2560×1440）では端が見つからずに途中でぽとりばかりだった
    /// （CatSim の 1440×900 では半分くらいに見えていた）。
    public var carryEdgeChance: Double = 0.6
    public var carryEdgeReach: CGFloat = 750
    public var carryEdgeTurn: CGFloat = 1.75
    public var carryLength: ClosedRange<CGFloat> = 150...280
    public var carryMargin: CGFloat = 20
    /// 置く所は画面の上でもこれ以上離す（手前・奥へ運ぶと、床の上の距離は画面の上下に floorTilt 倍に縮んで見える＝見下ろしを浅くした時に
    /// 「ほとんど動いていない」運び方が出た）。
    public var carrySeen: CGFloat = 110
    public var carryTurn: CGFloat = 1.2
    /// 運ぶ道のりの上限＝1回にカーソルを運ぶ道のり（持ち上げ・下ろしも込み・画面上の pt）。越えそうなら、そこで置く。
    public var carryLimit: CGFloat = 920
    /// 運ぶ速さ（画面の上・pt/秒＝ふつうの歩き＝trotAbove より遅く）と、くわえたまま向きを変える速さの上限（rad/秒＝口先が振り回されない）。
    /// アプリは起動時にモデルの speed の carry から入れ直す（歩幅の短い猫は遅く）。
    public var carrySpeed: CGFloat = 90
    public var carryTurnRate: CGFloat = 3
    /// くわえて速足（小走り）で運ぶか（3D に carryTrot がある時）・運ぶ回のうち速足の割合・速さ（画面の上・pt/秒＝trotAbove より速く runAbove より遅く）・
    /// 1区間で床の上を進む距離（速足と同じ歩幅）。アプリは起動時にモデル（speed の carryTrot・stride.carryTrot × 倍率）から入れ直す。
    /// ⚠️ 乱数は運び出す時に1回だけ（carryTrots の内側）。friend では、見ている方が速足でついてくる（FriendShare.hurry）。
    public var carryTrots = true
    public var carryTrotChance: Double = 0.1
    public var carryTrotSpeed: CGFloat = 150
    public var carryTrotStride: CGFloat = 214.3
    /// 拾う＝体ごと沈めて口先を床へ・くわえる（下ろしたまま）・持ち上げる間（秒）。
    /// ゆっくり下ろしてゆっくり上げると「クレーンみたい」＝さっと沈んでぱくっとくわえ、さっと起きる。
    public var carryLower: Double = 0.3
    public var carryBite: Double = 0.15
    public var carryRaise: Double = 0.35
    /// 落とす＝止まらずに、歩きながら口から落ちる（止まって足踏みしてから置くと、足踏みだけしているように見える）。
    /// 口を放してから足が止まるまで（秒・端では着いて止まりながら・途中では数歩歩き続けて）・カーソルが歩いていた勢いを持って行く割合・
    /// 落ちる間（秒）・床で跳ねる高さ（pt）と間・落とした後に見ている間。口先が置く所から carryRelease 以内に来たら放す。
    public var carryCoastEdge: Double = 0.3
    public var carryCoastDrop: Double = 0.75
    public var carryDrift: CGFloat = 0.5
    public var carryRelease: CGFloat = 6
    public var carryFall: Double = 0.22
    public var carryBounce: CGFloat = 3
    public var carryBounceTime: Double = 0.14
    public var carryAfter: Double = 0.35
    /// くわえて歩く1区間で床の上を進む距離（歩きと同じ）。アプリは起動時にモデル（stride.carry × 倍率）から入れ直す。
    public var carryStride: CGFloat = 142.9
    /// 歩いている間の口先（足元の中心から床の上で前・右と、高さの分だけ画面の上へ＝pt）。アプリはモデルの carryTip から入れ直す。
    public var carryTip = CarryTip(forward: 46.7, right: -0.1, up: 45.5)
    /// 拾う（carryPick）を 0〜1 で等分した所の口先（0＝頭を上げてくわえた形・1＝体ごと沈めて口先を床へ）。アプリはモデルの carryPath から入れ直す。
    /// （既定は子猫の値・見下ろし floorTilt 0.4）
    public var carryPath: [CarryTip] = [
        .init(forward: 47.1, right: 0, up: 46.6), .init(forward: 47.2, right: 0, up: 44.8), .init(forward: 47.4, right: 0, up: 40.2),
        .init(forward: 47.2, right: 0, up: 34.1), .init(forward: 46.4, right: 0, up: 26.6), .init(forward: 44.8, right: 0, up: 19.4),
        .init(forward: 43.1, right: 0.1, up: 14.4), .init(forward: 41.3, right: 0.5, up: 11.2), .init(forward: 39.5, right: 0.8, up: 8.6),
        .init(forward: 37.9, right: 1.0, up: 6.9), .init(forward: 37.3, right: 1.0, up: 6.2),
    ]
    /// 走り込む向きが、これ（画面上の角度の sin）より奥（上）向きならドリブルしない。
    public var dribbleUpSin: CGFloat = 0.5
    /// ドリブルで転がす距離（ポイント）。端がこれより少し先まで（dribbleToEdge 倍）にあれば、端まで転がす。
    /// 短いと気づけない（実機で 90pt は見落とされた）／画面の真ん中から端までは長すぎる。
    public var dribbleLength: ClosedRange<CGFloat> = 200...340
    public var dribbleToEdge: CGFloat = 1.4
    /// 止まる手前この距離（ポイント）で減速する。
    public var dribbleBrake: CGFloat = 160
    /// ドリブルの速さ（pt/秒）。カーソルは叩かれた後に速く転がって次の前足の所で遅くなる＝いちばん速い所でこの約 1.7 倍
    /// （左右に振れる分も込み。1 tick のカーソル移動量の上限 warpStep を超えないように）。
    public var dribbleSpeed: CGFloat = 230
    /// ドリブルの1周期（右・左と1回ずつ叩く）で床の上を進む距離。アプリは起動時にモデル（stride.dribble × 倍率）から入れ直す。
    public var dribbleStride: CGFloat = 71.4
    /// ドリブルで叩く所（足元の中心から床の上で前・右。左の前足は右を裏返す）。アプリはモデルの dribbleTaps から入れ直す。
    public var dribbleTapForward: CGFloat = 35.7
    public var dribbleTapRight: CGFloat = 5.95
    /// ドリブルの前に足踏み（溜め）を入れる割合と長さ。溜めの間に動かされたら追い直し、走り出してから逃げられたら必ず空振る。
    public var windUpChance: Double = 0.4
    public var windUpTime: ClosedRange<Double> = 0.7...1.6
    /// 足踏みで溜めた後のダッシュの速さ（ふだんの走り runSpeed より速い）。
    /// 掴んでからカーソルを運ぶ速さは runSpeed のまま（1 tick のカーソル移動量の上限を守るため）。
    public var pounceSpeed: CGFloat = 650
    /// ドリブルで行くつもりで走り込んでいる途中にカーソルが逃げた時、気づかずに元の場所へ突っ込む割合。
    public var missChance: Double = 0.5
    /// 逃げられても気づかずに元の場所へ突っ込むのは、元の場所まで（床の上で）これ以内の時だけ＝着く直前に動かされた時。
    /// 遠い時は気づいて追い直す（画面の端から端まで、とっくに動かした後の元の場所へ走るのは変）。
    /// 足踏みの後のダッシュ（dash）も、遠いうちに動かされたら追い直す。
    public var missCommit: CGFloat = 160
    /// 突っ込んだ先で、カーソルがこの距離（ポイント）以内に止まっていれば、結局掴める。
    public var catchRadius: CGFloat = 14
    /// 空振りして行き過ぎる距離（ポイント）。
    public var missSkid: ClosedRange<CGFloat> = 70...150
    /// 止まったカーソルへ走り込む時に、勢い余って追い越す割合と、カーソルの先まで走り抜ける距離（床の上）。
    /// 追い越したら止まって振り返り、それから戻ってチョンチョン。
    public var overshootChance: Double = 0.25
    public var overshootLength: ClosedRange<CGFloat> = 70...115
    /// friend：2匹の足元をこれより（床の上で）近づけない＝重ならない。見ている方（譲る方）がカーソルから離れて立つ距離。
    public var friendGap: CGFloat = 90
    public var friendWatch: CGFloat = 100
    /// 座っている時のしっぽの先（足元の中心から床の上で前・右と、高さの分だけ画面の上へ＝pt）＝friend で弟がチョンチョンする所。
    /// アプリは起動時にモデルの sit の `Tail_3`→`Tail_4` から入れ直す（既定は子猫の値・しっぽは体の右後ろへ回して置いている）。
    public var tailTip = CarryTip(forward: -43.4, right: 21.1, up: 11.9)
    /// friend：ウィンドウの上の縁から覗く構え（手前向き）で、縁に掛ける前足の先（足元の中心から床の上で前・右と、高さの分だけ画面の上へ＝pt）。
    /// 頭脳は前足の先が縁の線に来る所に足元を置く（`CatFriends` の覗く段取り）。既定は子猫の仮の値＝アプリがモデルから測って入れる。
    public var peekTip = CarryTip(forward: 30, right: 0, up: 0)
    /// 寝姿ごとのしっぽの先（tailTip と同じ測り方）＝friend で弟が寝ている兄のしっぽの上下を見る所。
    /// アプリは起動時にモデルの寝姿から入れる・無い寝姿は tailTip（座った時）のまま。
    public var sleepTailTips: [CatAction: CarryTip] = [:]
    /// 性格（friend の時だけ猫ごとに変える＝`CatTuning.asElder`／`asYounger`・既定は今までどおり）。
    /// 気づいてから追い始めるまで・触れない止まったカーソルを見ていて飽きるまで・飽きて（毛づくろい等）から散歩に戻るまで（秒）。
    public var noticeTime: ClosedRange<Double> = 0.35...0.8
    public var watchPatience: ClosedRange<Double> = 1.5...3
    public var boredTime: ClosedRange<Double> = 3...7

    public init() {}
}

/// 口先の所（足元の中心から床の上で前・右と、高さの分だけ画面の上へ＝pt）。
public struct CarryTip: Sendable {
    public var forward: CGFloat
    public var right: CGFloat
    public var up: CGFloat
    public init(forward: CGFloat, right: CGFloat, up: CGFloat) {
        self.forward = forward
        self.right = right
        self.up = up
    }
}

extension CatTuning {
    /// くわえて運ぶ間の、足元から口先までの画面上の差（向き h の時）。頭脳はここにカーソルを置き、描く側は首で口先をここへ合わせる。
    /// pick＝nil なら歩いている間（carry）・0〜1 ならくわえる・置く間（carryPick を pick でこした所）。
    public func carryMouth(_ h: CGFloat, pick: CGFloat? = nil) -> CGVector {
        let t = pick.map(carryPathTip) ?? carryTip
        return floorOffset(screenHeading: h, forward: t.forward, right: t.right, tilt: floorTilt) + CGVector(dx: 0, dy: t.up)
    }

    /// 座っている時のしっぽの先（足元 p・向き h）＝真下の床の所と、床からの高さ（pt）。
    /// action に寝姿を渡すと、その寝姿のしっぽの先（`sleepTailTips`・無ければ座った時のまま）。
    public func tailPoint(at p: CGPoint, heading h: CGFloat, action: CatAction? = nil) -> (floor: CGPoint, height: CGFloat) {
        let tip = action.flatMap { sleepTailTips[$0] } ?? tailTip
        return (p + floorOffset(screenHeading: h, forward: tip.forward, right: tip.right, tilt: floorTilt),
                tip.up / sqrt(1 - floorTilt * floorTilt))
    }

    /// carryPath を u（0〜1）で間を取った口先。
    public func carryPathTip(_ u: CGFloat) -> CarryTip {
        guard let first = carryPath.first else { return carryTip }
        guard carryPath.count > 1 else { return first }
        let x = min(max(u, 0), 1) * CGFloat(carryPath.count - 1)
        let i = min(Int(x), carryPath.count - 2), f = x - CGFloat(i)
        let a = carryPath[i], b = carryPath[i + 1]
        return CarryTip(forward: a.forward + (b.forward - a.forward) * f, right: a.right + (b.right - a.right) * f, up: a.up + (b.up - a.up) * f)
    }
}

/// カーソルを押しやる先の端。上の端へは押さない（奥を向いた猫は前足が頭の陰になり、後ろ姿のチョンは見栄えがしない）。
enum Edge: CaseIterable {
    case left, right, bottom

    var vector: CGVector {
        switch self {
        case .left: CGVector(dx: -1, dy: 0)
        case .right: CGVector(dx: 1, dy: 0)
        case .bottom: CGVector(dx: 0, dy: -1)
        }
    }

    /// この端へ押す時の猫の向き（端の方を向く＝下の端なら顔が見える）。画面上の角度＝床の上の角度（どれも軸の向き）。
    var heading: CGFloat {
        switch self {
        case .left: .pi
        case .right: 0
        case .bottom: -.pi / 2
        }
    }
}

public struct CatBrain: Sendable {
    public let tuning: CatTuning
    /// false ならカーソルには触らない（メニューから切り替え）。
    public var pushEnabled = true
    /// friend＝まとめる役（`CatFriends`）が毎 tick 入れる。1匹の時は既定のまま（今までどおり）。
    public var share = FriendShare()
    /// friend：追う間に今向かっている所（立つ所・並んで眺める所・渡される所＝歩いていない tick は nil）。
    /// まとめる役が、相手の足元を通る道かを見る（すれ違う時に回り込む点 `share.dodge` を決める）。
    public private(set) var chaseGoal: CGPoint?
    /// friend：譲る時のチョンで渡す（`share.passTo`）の進み具合＝まとめる役が見て、`.done`・`.refused` で触る猫を替える。
    public enum Pass: Sendable { case idle, rolling, done, refused }
    public private(set) var pass: Pass = .idle
    public private(set) var mode: CatMode = .wander
    public private(set) var pose: CatPose

    private var rng: SplitMix64
    private var lastTime: Double?
    private var lastPointer: CGPoint?
    private var pendingWarp: CGPoint?
    /// ユーザーが最後にカーソルを動かした時刻（自分・相手が動かした分は数えない）。
    public private(set) var lastUserMove: Double
    private var motionEnergy: CGFloat = 0
    private var modeStart: Double = 0
    private var modeLength: Double = 0
    private var lastStartle: Double = -100
    /// 今の速さ（pt/秒）と、最後に進んだ時刻（1 tick あいたら、止まっていたことにする）。
    private var speed: CGFloat = 0
    private var movedAt: Double = -100
    /// 今の速さに合う足の運び（moveToward が決める。立ち上がり待ちの間は stand）。
    private var gait: CatAction = .walk
    /// 立ち上がり終わる時刻（それまで歩き出さない）。
    private var riseUntil: Double = -100
    /// 押さえ込み（腹ばい）からの起き上がり＝背を伸ばして立たず、低い構えのまま起きる。
    private var riseLow = false

    // 散歩
    private var wanderTarget: CGPoint?
    private var wanderSpeed: CGFloat = 70
    /// 曲がる散歩の道＝歩き出した所・横へのふくらみ（床の上の pt・正＝進む向きの左・0＝まっすぐ）・山の数（1＝弧・2＝S 字）。
    private var wanderFrom: CGPoint?
    private var wanderBend: CGFloat = 0
    private var wanderWaves: CGFloat = 1
    private var restUntil: Double = 0
    private var headingToBed = false
    /// friend：兄のそばで寝に行く間の寝る向き（`FriendShare.bedFace`・1匹で寝に行く時は nil）。
    private var bedFace: CGFloat?
    /// friend：くっついて寝る回＝丸まって寝る（`FriendShare.bedCurl`）。
    private var bedCurl = false
    /// 寝る場所でふみふみしている間の終わり（過ぎたら寝る）。
    private var kneadUntil: Double?
    /// 寝ている間の寝姿（sleep＝丸まる・sleepFlat＝棒寝・sleepProne＝うつ伏せ寝）。寝る場所に着いた時に決める。
    private var sleepAction: CatAction = .sleep
    /// 起こされて起き上がり始める時刻（寝ている間だけ・`CatTuning.wakeDelay`）。
    private var wakeAt: Double?
    /// 寝ている間に、自分で起きる時刻（寝始めた時に `CatTuning.selfWake` から決める）。
    private var ownWakeAt: Double?
    /// 今の起き上がりは自分で起きた（または friend で、もう1匹が自分で起きたので起きた）＝起きたら伸び（カーソルでは notice）。
    private var wakingSelf = false
    /// 最後に自分で起きた時刻＝眠くなるまで（sleepAfter）はここからも数える（カーソルを動かしていないので、そのままだとすぐ寝直す）。
    private var wokeAt: Double = -.infinity
    /// 伸びをする（起き上がって立ったら始める）・始めた時刻。
    private var stretchPending = false
    private var stretchStart: Double?
    /// friend：自分で起きた時刻（まとめる役が見て、寝ているもう1匹も起こす＝`FriendShare.rouse`）。
    public private(set) var wokeOnOwnAt: Double?
    /// 寝る場所に着いてから、寝姿の背中がこちらを向かない向きへ足を踏み替えて回る先（画面上の角度）。
    private var bedTurn: CGFloat?

    // 追跡・押しやり
    private var runBoostUntil: Double = 0
    /// 追いかけていて、遠いので走っている・近いので忍び足で寄っている（距離のしきい値の行きと帰りに幅を持たせる＝
    /// カーソルがちょうどしきい値の距離を動くと、走り⇄速足・速足⇄忍び足が毎 tick 入れ替わって、体の高さと足の運びがかくかくした）。
    private var chasingFar = false
    private var creeping = false
    /// そばに着いて落ち着いている（カーソルが comfort の外へ出るまで、体は動かさない）。向き直っている途中か。
    private var settled = false
    private var turning = false
    /// その場の向き直りを終えた後、足の運びを半周期の区切り（着いている足がそろう所）まで足踏みで進めてから構える。その区切り。
    /// ⚠️ 回りきった tick に構えへ替えると、描く側の体は少し遅れて回るので、構えたまま足ごと台の上で回った。
    private var pivotRest: Double?
    /// この tick の始めの足の運び（向き直りの後の足踏みは、この tick にもう進んだ分を差し引く＝足踏みが速くなりすぎない）。
    private var tickPhase = 0.0
    /// 落ち着いている時に、近づいてきたカーソルへ飛びつくか（届く所に入った時に1回決める）。
    private var grabPlanned: Bool?
    private var pushEdge: Edge?
    private var pushScreen: CGRect = .zero
    /// 押している間の猫の向き。今いる側から叩き、弾いたカーソルを追って少しずつ端の方を向いていく。
    private var pushHeading: CGFloat = 0
    /// 今やっているチョン。
    private var tap: Tap?
    private var nextTapAt: Double = 0
    /// チョンの後、次に叩く所へ動き出してよい時刻（弾いたカーソルを少し見送ってから）。
    private var followAt: Double = 0
    /// 次に叩く所へ、向き直り・歩いている途中か（始めたら、ちょうどいい所まで行く）。
    private var following = false
    /// 向き直るだけでは届かない時に、立つ所へ歩いている途中か（着いたら pushHeading へ向き直る）。
    private var stepping = false
    /// 次のチョンを左の前足でするか・いま見せている前足。
    private var tapLeft = false
    private var shownLeft = false
    /// いま見せている前足の動きが横払い（swipe）か。前足を下ろしきる前に次のチョンを始める時は、これに合わせる（動きが跳ばない）。
    private var shownSwipe = false
    /// この押しやりで最初のチョンか（最初は、すぐ・ふつうに「ちょん」）。直前が「おそるおそる」だったか。
    private var firstTap = true
    private var lastShy = false
    /// 前足を下ろす速さ（pawExtension/秒）。
    private var retractRate: CGFloat = 8
    // しがみつき
    private var clingUntil: Double = 0
    private var grabAfter: Double = 0
    private var clingSpeed: CGFloat = 0
    /// カーソルが止まった時に、猫が遠くにいれば「今回はドリブルで行く」かを1回だけ決める。
    /// nil＝この止まりではまだ決めていない（ユーザーが動かすと nil に戻る）。
    private var dribblePlanned: Bool?
    private var dribble: Dribble?
    /// 足踏み・突っ込みで狙っている場所（カーソルがあった所）。
    private var dashSpot: CGPoint = .zero
    /// 跳びかかる回か（止まったカーソルへ遠くから走ってきた時に決める）。
    private var pouncePlanned: Bool?
    private var pounceFrom: CGPoint = .zero
    private var pounceTo: CGPoint = .zero
    /// 押さえるつもりの所（跳んだ時のカーソル）。
    private var pounceSpot: CGPoint = .zero
    /// 勢い余って押さえ損ね、先まで跳ぶ回。
    private var pounceOver = false
    /// 跳ぶ所まで走って行って止まり、足踏みしてから跳ぶ回（跳びかかる猫の足踏み）。
    /// ⚠️ 遠くで足踏みしてから走って跳ぶと「低い構え→立って走る→沈んで跳ぶ」でバウンドして見えた。
    private var windUpFirst = false
    /// 止まった所（足踏み）から跳ぶ＝走ってきた勢いが無い（体は蹴ってから進む）。
    private var pounceStill = false
    /// 跳ばない回＝離れた所から忍び足で寄る（止まったカーソルへ遠くから走ってきた時に決める）。
    private var sneakIn = false
    /// この寄り方でぴょんこするか（寄り始める時に1回決める・nil＝まだ）と、跳ぶ間の gaitPhase（区間の頭から頭まで）。
    private var hopPlanned: Bool?
    private var hopFrom: Double = 0
    private var hopEnd: Double?
    /// 跳びかかって押さえた後、起き上がるまで。
    private var pinUntil: Double = 0
    // 威嚇・イカ耳（子猫）
    /// 周りでの行ったり来たりの回数（時間で減る）と、前の tick の動き。
    private var fidget: CGFloat = 0
    private var lastUserStep: CGVector?
    private var lastUserStepAt: Double = -100
    /// この tick、カーソルが急に自分の方へ来たか（sudden のうち、近づいた分が多く、近くに着いた）。
    private var approached = false
    private var earsUntil: Double = -100
    private var lastHiss: Double = -100
    /// 威嚇で向く向き（横向き）・跳ね始めた時刻（nil＝まだ向き直っている）・跳ね始めた所・横へずれる向き（画面上の差・1pt 分）。
    private var hissHeading: CGFloat = 0
    private var hissStart: Double?
    /// friend：しっぽをチョンチョンされたビクッの後に振り向いて「にゃー」（向き直る先・鳴き始めた時刻）。startle のまま。
    private var meowing: (heading: CGFloat, start: Double?)?
    private var hissOrigin: CGPoint = .zero
    private var hissSide = CGVector(dx: 0, dy: 0)
    /// 勢い余って追い越す回か（この止まりで1回だけ決める・nil＝まだ決めていない）・走り抜けて止まる所・振り返って止まっている間。
    // くわえて運ぶ（子猫）
    private var carry: Carry?
    private var lastCarry: Double = -100
    private var overshootPlanned: Bool?
    private var overshootSpot: CGPoint?
    private var overshootPause: Double = 0
    private var dashSpeed: CGFloat = 0
    private var miss = Miss()
    /// friend：横取りに行く足踏み（うずうず）の最中（`FriendShare.steal`）。
    private var stealing = false
    /// friend：しっぽをチョンチョンされて、ビクッ→（威嚇）している間の相手の足元（その間は相手を見る・終わったら散歩へ戻る＝カーソルを追わない）。
    private var teasedBy: CGPoint?
    /// friend：相手のしっぽをチョンチョンする間（狙う所に着いて向き直った時刻・今の1回を始めた時刻・使う前足）。
    private var poke: (aimedAt: Double, strokeAt: Double?, left: Bool)?
    /// friend：相手のしっぽに前足が届いた回数（まとめる役が見て、何回か届いたら相手がビクッとする）。
    public private(set) var pokes = 0
    /// friend：寝ている所をチョンチョンされた相手の足元（起き上がるまで＝起きたら散歩へ戻る・カーソルは追わない）。
    private var nudgedBy: CGPoint?
    /// friend：起こされて、また寝る＝立ってこの相手を見ている間（この時刻まで・過ぎたら同じ所・同じ向きで寝直す）。
    private var snooze: (until: Double, from: CGPoint)?

    /// くわえて運ぶ一続き。aim＝その場で向き直って、下ろした口先がカーソルに来る所へ歩く／pick＝頭を下ろしてくわえ、持ち上げる／
    /// walk＝くわえたまま置く所へふつうに歩く（曲がってよい・毎 tick カーソルを口先へ）／drop＝頭を下ろして放し、頭を上げる。
    private struct Carry: Sendable {
        enum Phase: Sendable { case aim, pick, walk, drop }
        var phase: Phase = .aim
        /// aim の打ち切り・walk の打ち切り（合わせきれない・着けない時はそこで置く）。
        var until: Double = 0
        /// pick・drop を始めた時刻。
        var start: Double = 0
        /// 置く時に口を放した所（カーソルはここから口先の下の床へ落ちる）。
        var fallFrom: CGPoint?
        /// 口を放す所（口先がここに来たら放す）と、それが端か（端まで運ぶ回）。
        var dest: CGPoint = .zero
        var toEdge = false
        /// 口先（カーソル）の速さ（画面・pt/秒）と、口を放した時の体の速さ（ここから歩き続けて止まる）。
        var vel = CGVector(dx: 0, dy: 0)
        var coastSpeed: CGFloat = 0
        /// 口先が放す所にいちばん近づいた距離（通り過ぎたら放す）。
        var closest: CGFloat = .infinity
        /// カーソルを運んだ道のり（上限に使う）と、前に動かした所。
        var path: CGFloat = 0
        var last: CGPoint?
        /// 口先の形が切り替わった時（くわえる⇄歩く）の口先のずれ＝少しずつ 0 へ（描く側も前の形から混ぜる）。
        var shift = CGVector(dx: 0, dy: 0)
        var shiftAt: Double = 0
        /// 速足（小走り）で運ぶ回（運び出す時に決める）。
        var trot = false
    }

    private struct Miss: Sendable {
        enum Phase: Sendable { case skid, blank, look, groom }
        var phase: Phase = .skid
        var until: Double = 0
        var direction = CGVector(dx: 1, dy: 0)
        var left: CGFloat = 0
        var bounds: CGRect = .zero
        /// 空振りした場所（「あれ？」で見る先）。
        var spot: CGPoint = .zero
        /// 毛づくろいの前に向き直る向き（カーソルから顔をそむける）と、毛づくろいを始めた時刻（groom の間 until は長さ）。
        var away: CGFloat?
        var groomFrom: Double?
    }

    /// ドリブルの道すじ。猫はまっすぐ進み、half 進むごとに右・左・右…の前足が体の前に着いてカーソルを叩く。
    /// 叩いた所（tapPoint）から次の前足が着く所へ、カーソルは速く転がり出て、着く手前で遅くなる。
    /// 位置はすべて始めの位置からの式で出す（毎フレーム足していくと、OS の整数への切り捨てが積み重なる）。
    private struct Dribble: Sendable {
        /// s＝0 の時の猫の足元と、進む向き（画面上）。
        var origin: CGPoint
        var direction: CGVector
        /// 叩いてから次に叩くまでに進む距離（画面上）。
        var half: CGFloat
        /// 足元から、右・左の前足が叩く所（画面上の差）。
        var tapRight: CGVector
        var tapLeft: CGVector
        /// カーソルが動いてよい範囲（始めた時のモニターの内側）。
        var bounds: CGRect
        /// 猫が進んで止まる距離（止まった時、カーソルは前足の届く所にある）。端まで転がす回は、カーソルが端に着いたら止まる。
        var goal: CGFloat
        /// 端まで転がす回か。
        var toEdge: Bool
        /// 猫が進んだ距離。
        var s: CGFloat = 0

        /// 叩いた後、カーソルが前足の下に留まる間（叩いてから次に叩くまでの割合）。
        static let hold = 0.2

        func tapIndex(_ s: CGFloat) -> Int { Int((s / half).rounded(.down)) }

        /// k 回目に叩く所（偶数＝右・奇数＝左）。
        func tapPoint(_ k: Int) -> CGPoint {
            origin + direction * (CGFloat(k) * half) + (k % 2 == 0 ? tapRight : tapLeft)
        }

        /// 叩いた所どうしの間を転がるカーソル（進む向きの量は、始めの所から half × (k + u を少しなめらかにしたもの)）。
        private func rolled(_ s: CGFloat) -> CGPoint {
            let k = tapIndex(s)
            let u = Double(s / half - CGFloat(k))
            // 前足が着いてしばらく（hold）は前足の下にあり、そこから速く転がり出て、次の前足が着く所で遅くなる
            // （等速となめらかの半々＝いちばん速い所で猫の 1.25 ÷ (1 − hold) 倍）。
            let v = max(0, u - Self.hold) / (1 - Self.hold)
            return tapPoint(k).lerp(to: tapPoint(k + 1), CGFloat((v + smoothstep(v)) / 2))
        }

        /// 猫が s 進んだ時のカーソル（画面の内側まで＝端まで転がす回は、端で止まる）。
        func cursor(_ s: CGFloat) -> CGPoint { bounds.clamp(rolled(s)) }

        /// p から direction へ進んで、範囲の端に着くまでの距離。
        func distanceToEdge(from p: CGPoint) -> CGFloat {
            var t = CGFloat.greatestFiniteMagnitude
            if direction.dx > 1e-6 { t = min(t, (bounds.maxX - p.x) / direction.dx) }
            if direction.dx < -1e-6 { t = min(t, (bounds.minX - p.x) / direction.dx) }
            if direction.dy > 1e-6 { t = min(t, (bounds.maxY - p.y) / direction.dy) }
            if direction.dy < -1e-6 { t = min(t, (bounds.minY - p.y) / direction.dy) }
            return max(0, t)
        }
    }

    /// 弾かれたカーソルの道すじ。
    private struct Stroke: Sendable {
        var from: CGPoint
        var to: CGPoint
        /// 進む向きに対して横へふくらむ量（pt・符号つき）。まっすぐ滑らせないため。
        var bend: CGFloat
        var start: Double
        var duration: Double

        func point(at e: CGFloat) -> CGPoint {
            let base = from.lerp(to: to, e)
            let len = from.distance(to: to)
            guard len > 0 else { return base }
            let side = CGVector(dx: -(to.y - from.y) / len, dy: (to.x - from.x) / len)
            return base + side * (bend * 4 * e * (1 - e))
        }
    }

    /// 1回のチョン。前足を持ち上げて構え → 振り下ろして触れ（hit）→ カーソルを動かし → 続けるなら構えへ戻る。
    private struct Tap: Sendable {
        enum Kind: Sendable {
            case dab    // ちょん：軽くつつく（前足がカーソルを押していく）
            case swat   // ぺしっ：前足を引いて溜め、強く弾く（カーソルは前足を離れて滑っていく）
            case press  // おさえる：そっと前足を乗せて、じっと見てから少しずらす
            case shy    // おそるおそる：手を伸ばしかけて、触れずに引っ込める
        }
        var kind: Kind
        /// 持ち上げ始めた時刻と、その時の前足の伸び具合。
        var begin: Double
        var from: CGFloat
        /// 構える所（pawExtension）・構え終わる時刻・振り下ろし始める時刻・触れる時刻。
        var hover: CGFloat
        var raised: Double
        var strike: Double
        var hit: Double
        /// 触れてから動かし始めるまでの間（おさえる）。
        var hold: Double = 0
        /// カーソルの道すじ（触れた時に決める）。
        var path: Stroke?
        /// 同じ前足で、続けてあと何回つつくか（チョチョン）。
        var again = 0
        /// 肉球で横から払うか（false＝つま先でつつく）。
        var swipe = false
        /// friend：譲る時に、もう1匹の方へ弾いて渡す所（このチョンだけ）。
        var passTo: CGPoint?
    }

    /// 止まったカーソルに触ってよいか（メニューでオフ・friend でもう1匹が触っている間は触らない）。
    private var mayTouch: Bool { pushEnabled && share.mayTouch }

    /// もう1匹がカーソルを動かした（friend）＝次の tick にそこにあっても「ユーザーが動かした」と取らない。
    public mutating func sawWarp(_ p: CGPoint) { pendingWarp = p }

    public init(start: CGPoint, now: Double, seed: UInt64, tuning: CatTuning = CatTuning()) {
        self.tuning = tuning
        rng = SplitMix64(seed: seed)
        pose = CatPose(position: start)
        lastUserMove = now
        restUntil = now + 1.5
    }

    // MARK: - 1 tick

    public mutating func step(now: Double, pointer: CGPoint, screens: [CGRect]) -> CatOutput {
        let dt = min(max(now - (lastTime ?? now), 0), 0.1)
        lastTime = now
        pose.actionTime += dt
        tickPhase = pose.gaitPhase
        if share.passTo == nil { pass = .idle }

        // ユーザーが動かした量。直前に自分で動かした分（pendingWarp）は数えない。
        var userDelta: CGFloat = 0
        if let prev = lastPointer {
            if let expected = pendingWarp {
                // OS は warp 先を整数に丸める。丸めで着きうる範囲（前後の整数のあいだ）の外に出ていたら、ユーザーが動かした。
                let nearest = CGPoint(x: min(max(pointer.x, expected.x.rounded(.down)), expected.x.rounded(.up)),
                                      y: min(max(pointer.y, expected.y.rounded(.down)), expected.y.rounded(.up)))
                let off = pointer.distance(to: nearest)
                userDelta = off > 0.5 ? pointer.distance(to: expected) : 0
            } else {
                let d = pointer.distance(to: prev)
                userDelta = d > 0.5 ? d : 0
            }
        }
        pendingWarp = nil
        let prevPointer = lastPointer
        lastPointer = pointer
        let userMoved = userDelta > 0
        let stillBefore = now - lastUserMove
        if userMoved { lastUserMove = now }
        motionEnergy = motionEnergy * CGFloat(exp(-dt / 0.5)) + userDelta
        let pointerSpeed = dt > 0 ? userDelta / CGFloat(dt) : 0
        clingSpeed += (pointerSpeed - clingSpeed) * CGFloat(1 - exp(-dt / 0.12))
        let stillFor = now - lastUserMove
        let sudden = userMoved && stillBefore > 0.5 && pointerSpeed > tuning.startleSpeed && now - lastStartle > 4
        let lost = userDelta > tuning.teleportDistance
        let elapsed = now - modeStart
        approached = false
        if tuning.hisses {
            watchFidget(now: now, dt: dt, pointer: pointer, prev: prevPointer, userMoved: userMoved, sudden: sudden)
        }

        // 安全要件：ユーザーが動かしたら押すのを即やめて追跡へ。
        if userMoved {
            pushEdge = nil
            // ドリブルで行くつもりで走り込んでいる途中に逃げられても、ときどき気づかずに元の場所へ突っ込む（カーソルには触らない）。
            if mayTouch, mode == .chase, dribblePlanned == true || pouncePlanned == true, pose.action == .run, let spot = prevPointer,
               floorDistance(pose.position, spot) <= tuning.missCommit,
               Double.random(in: 0..<1, using: &rng) < tuning.missChance {
                startDash(at: spot, speed: tuning.runSpeed, now)
            }
            dribblePlanned = nil
            pouncePlanned = nil
            windUpFirst = false
            sneakIn = false
            overshootPlanned = nil
            overshootSpot = nil
            overshootPause = 0
            if mode == .windUp {
                // まだ走り出していない＝見ているので、溜めをやめて追い直す。
                enter(.chase, now)
            }
            if mode == .dash, floorDistance(pose.position, dashSpot) > tuning.missCommit {
                // 突っ込む先がまだ遠い＝気づいて追い直す（走っている勢いのまま）。
                runBoostUntil = now + 1.5
                enter(.chase, now)
            }
            if mode == .carry {
                // くわえて運んでいる途中に動かされたら、その tick で放す（その場に残って目で追う）。
                carry = nil
                enter(.chase, now)
                settled = true
            }
            if mode == .pushAway || mode == .dribble {
                // 前足で触っている時にゆっくり動かされたら、両前足を掛けたまま引きずられる（カーソルは動かさない）。
                // 速く動かされたら、その場に残って目で追う（カーソルが離れてから歩き出す）。
                let touching = mode == .pushAway
                tap = nil
                dribble = nil
                enter(.chase, now)
                settled = touching
                if touching, pointerSpeed < tuning.clingCatchSpeed,
                   floorDistance(pose.position, pointer) <= tuning.pawFollow + 8 {
                    startCling(now, pointer: pointer)
                }
            }
        }

        var warp: CGPoint?
        var rolling = false
        pose.lookAt = nil
        pose.pawHeight = nil
        if share.pokeAt == nil || mode != .wander { poke = nil }

        // friend：ミュージックで再生中＝カーソルを気にしない。気づいた・追う・飽きた・キョロキョロ・突っ込む・チョンの合間なら、その場で散歩へ戻る
        // （触っている一続き＝今のチョン1回・運ぶ・しがみつき等は、まとめる役がそれが終わるのを待ってから music を渡す）。
        if share.music, [.notice, .chase, .bored, .lookAround, .dash, .pushAway].contains(mode) {
            tap = nil
            backToWander(now)
        }

        switch mode {
        case .wander:
            // friend：ミュージックのウィンドウの中に並んで座る（決めるのはまとめる役＝座る所）。
            if share.music, let spot = share.tuneAt {
                tuneStep(at: spot, now: now, dt: dt)
                break
            }
            // friend：しっぽをチョンチョンされた＝ビクッ（その後は、まとめる役の pokedHiss で威嚇するか・散歩へ戻る）。
            if let from = share.poked {
                teasedBy = from
                lastStartle = now
                enter(.startle, now, length: tuning.startleTime)
                setAction(.jump)
                pose.lookAt = from
                break
            }
            // friend：じゃれあいの途中でカーソルが動いた時の「たまーに」＝2匹そろって目線だけで見て、うずうずしてから走り出す。
            if let p = share.stareAt {
                stareStep(at: p, now: now, dt: dt)
                break
            }
            // （friend：もう1匹が触っている間は、カーソルが動いていなくても気づく＝2匹ともカーソルに興味がある）
            // （calm＝目線だけで見る回の追いかけっこ＝動いても追わない・まとめる役が stirred を見て stareAt に替える）
            // （music＝ミュージックで再生中＝カーソルを気にしない）
            if (motionEnergy > tuning.noticeEnergy && !share.calm && !share.music) || share.come {
                react(now, sudden: sudden, pointer: pointer)
                break
            }
            // 自分で起きた＝立ち上がってから伸び（カーソルが動けば上で気づく＝伸びはやめる）。
            if stretchPending || stretchStart != nil {
                stretchStep(now: now)
                break
            }
            // friend：起こされて、また寝る＝立ったまま起こした相手を見てから、同じ所・同じ向き・同じ寝姿で寝直す。
            if let z = snooze {
                wanderTarget = nil
                pose.lookAt = z.from
                if now >= z.until {
                    snooze = nil
                    enterSleep(now)
                } else if pose.action != .stand {
                    setAction(.stand)
                }
                break
            }
            // friend：休んでいる兄のしっぽをチョンチョンする（決めるのはまとめる役＝立つ所・しっぽの先）。
            if let tip = share.pokeAt {
                pokeStep(at: tip, from: share.strollTo ?? pose.position, now: now, dt: dt)
                break
            }
            // friend：追いかけっこ（決めるのはまとめる役＝向かう所・速さ・その場で待つか）。
            if let to = share.playTo {
                playStep(to: to, now: now, dt: dt)
                break
            }
            if let k = kneadUntil {
                if now >= k {
                    kneadUntil = nil
                    enterSleep(now)
                } else {
                    setAction(.knead)
                }
                break
            }
            if let h = bedTurn {
                if turnInPlace(to: h, dt: dt) {
                    bedTurn = nil
                    lieDownSoon(now)
                } else {
                    setAction(.walk)
                }
                break
            }
            // friend：先に寝た兄のそばで寝る（決めるのはまとめる役＝寝る所と向き）。
            if !headingToBed, let b = share.bedAt {
                headingToBed = true
                bedFace = share.bedFace
                bedCurl = share.bedCurl
                wanderTarget = b
                wanderBend = 0
                wanderSpeed = tuning.wanderSpeed.lowerBound
            }
            if !headingToBed && now > drowsyAt {
                headingToBed = true
                bedFace = nil
                bedCurl = false
                wanderTarget = bedSpot(screens)
                wanderBend = 0
                wanderSpeed = tuning.wanderSpeed.lowerBound
            }
            // friend：弟は兄の後をついて歩く・兄が休んだらそばで休む（行き先は兄が決める＝まとめる役が渡す・寝に行くのは今のまま）。
            if !headingToBed, let to = share.strollTo {
                strollStep(to: to, now: now, dt: dt)
                break
            }
            // friend：行き先がもう1匹（動いている）に近くなったら、相手から離す（着いた所で重ならない）。
            if share.other != nil, !(headingToBed && bedFace != nil), let t = wanderTarget, let r = screenContaining(t, screens) {
                wanderTarget = r.insetBy(dx: min(30, r.width / 3), dy: min(20, r.height / 3)).clamp(apart(t))
            }
            if let target = wanderTarget {
                // （曲がる道＝道の少し先を止まらずに狙う・行き先が見えたら止まりに行く）
                let aim = wanderAim(target, screens)
                if aim == target ? moveToward(target, speed: wanderSpeed, dt: dt)
                    : (moveToward(aim, speed: wanderSpeed, dt: dt, brake: false) && false) {
                    wanderTarget = nil
                    if headingToBed {
                        // 寝姿をここで決めて（棒寝は子猫だけ・乱数はフラグの内側）、背中がこちらを向くなら先に向き直る。
                        sleepAction = .sleep
                        if !bedCurl, tuning.sleepsFlat || tuning.sleepsProne {
                            let r = Double.random(in: 0..<1, using: &rng)
                            let flat = tuning.sleepsFlat ? tuning.flatSleepChance : 0
                            if r < flat { sleepAction = .sleepFlat } else if tuning.sleepsProne, r < flat + tuning.proneSleepChance { sleepAction = .sleepProne }
                        }
                        bedTurn = bedFace.map { bedFacing(sleepAction, $0) } ?? bedHeading(sleepAction, from: pose.heading)
                        if bedTurn == nil { lieDownSoon(now) } else { setAction(.walk) }
                        break
                    }
                    restUntil = now + Double.random(in: 2...8, using: &rng)
                    if tuning.kneads, Double.random(in: 0..<1, using: &rng) < tuning.kneadChance {
                        setAction(.knead)
                    } else {
                        setAction([.sit, .sit, .stand, .groom, .yawn].randomElement(using: &rng)!)
                    }
                } else {
                    setAction(gait)
                }
            } else if now >= restUntil {
                wanderTarget = randomSpot(screens)
                wanderSpeed = CGFloat.random(in: tuning.wanderSpeed, using: &rng)
            }

        case .sleep:
            setAction(sleepAction)
            // （friend：もう1匹がカーソルに触り始めたら、寝ていても起きて見に来る＝2匹ともカーソルに興味がある）
            // （music＝ミュージックで再生中は、カーソルを動かされても寝たまま）
            if wakeAt == nil, (motionEnergy > tuning.wakeEnergy && !share.music) || share.come {
                wakingSelf = false
                // 起きるのに時間がかかる猫は、目を開けてからしばらく寝そべったまま（wakeDelay）。
                wakeAt = now + (tuning.wakeDelay.upperBound > 0 ? Double.random(in: tuning.wakeDelay, using: &rng) : 0)
            }
            // friend：もう1匹にチョンチョンされた＝目を開けて、少し寝そべったままでから起きる（起きた後のことは、まとめる役が決める）。
            if wakeAt == nil, let from = share.poked {
                nudgedBy = from
                wakeAt = now + Double.random(in: tuning.wakeDelay.upperBound > 0 ? tuning.wakeDelay : tuning.nudgeWake, using: &rng)
            }
            // 30分くらい寝たら自分で起きる（friend：もう1匹が自分で起きた＝rouse＝少しして一緒に起きる）。
            if wakeAt == nil, tuning.selfWake.upperBound > 0, (ownWakeAt.map { now >= $0 } ?? false) || share.rouse {
                wakingSelf = true
                wokeOnOwnAt = now
                wakeAt = now + (tuning.wakeDelay.upperBound > 0 ? spread(tuning.wakeDelay, now) : 0)
            }
            pose.groggy = wakeAt != nil
            if let w = wakeAt, now >= w {
                headingToBed = false
                if wakingSelf {
                    // 自分で起きた＝立ち上がって伸びをしてから自由時間へ（カーソルは見ない）。
                    backToWander(now)
                    wokeAt = now
                    stretchPending = tuning.stretches
                } else if let from = nudgedBy {
                    // 起こされた＝立ち上がって散歩へ（カーソルは追わない＝追いかけっこは、まとめる役が始める）。
                    // pokedSnooze＝立ったまま相手を少し見てから、同じ所・同じ向きで寝直す。
                    backToWander(now)
                    if share.pokedSnooze { snooze = (now + tuning.wakeTime + Double.random(in: tuning.snoozeStand, using: &rng), from) }
                } else {
                    enter(.notice, now, length: Double.random(in: 0.8...1.4, using: &rng))
                }
            }

        case .notice:
            // 目と頭で追い、向きが大きく外れた時だけ足を踏み替えて向き直る（そばで落ち着いている時と同じ）。
            // ⚠️ 毎 tick 体をカーソルへ向けると、足を動かさずに体が台の上で回る＝カーソルの目の前で「滑るようにターンして、また元に戻る」
            // （元に戻るのは、その後チョンの向きへ向き直るから）。
            if pose.position.distance(to: pointer) > 4 {
                let h = restHeading(heading(from: pose.position, to: pointer))
                let tilt = tuning.floorTilt
                let off = abs(angleDifference(floorYaw(screenHeading: h, tilt: tilt), floorYaw(screenHeading: pose.heading, tilt: tilt)))
                if turning || off > tuning.settleTurn {
                    turning = !turnInPlace(to: h, dt: dt)
                }
            }
            setAction(turning || stepOut(dt) ? .stalk : .crouch)
            pose.lookAt = pointer
            if sudden {
                startle(now, pointer: pointer)
            } else if fidgeted(now) {
                startHiss(now, pointer: pointer)
            } else if elapsed >= modeLength {
                enter(.chase, now)
            }

        case .startle:
            if let from = teasedBy, meowing != nil {
                meowStep(now: now, dt: dt, at: from)
                break
            }
            setAction(.jump)
            pose.lookAt = teasedBy ?? pointer
            if elapsed >= modeLength {
                if let from = teasedBy {
                    // friend：しっぽをチョンチョンされたビクッの後＝振り向いて威嚇（相手へ）・振り向いて「にゃー」・または散歩へ戻る（カーソルは追わない）。
                    if share.pokedHiss, tuning.hisses {
                        startHiss(now, pointer: from)
                        teasedBy = from
                    } else if share.pokedMeow, tuning.meows {
                        meowing = (meowHeading(to: from), nil)
                        meowStep(now: now, dt: dt, at: from)
                    } else {
                        backToWander(now)
                    }
                    break
                }
                runBoostUntil = now + 1.5
                enter(.chase, now)
            }

        case .lookAround:
            // 見回すのは頭と首（動きの側）だけ＝体は回さない（振り向くたびに 180 度くるっと回って見えた）。
            setAction(.lookAround)
            if elapsed >= modeLength {
                runBoostUntil = now + 1.5
                enter(.chase, now)
            }

        case .chase:
            if lost {
                enter(.lookAround, now, length: Double.random(in: 0.6...1.2, using: &rng))
                break
            }
            if sudden {
                startle(now, pointer: pointer)
                break
            }
            if fidgeted(now) {
                startHiss(now, pointer: pointer)
                break
            }
            chase(now: now, dt: dt, pointer: pointer, stillFor: stillFor, screens: screens,
                  moving: userMoved ? pointerSpeed : 0)

        case .cling:
            clingStep(now: now, dt: dt, pointer: pointer, stillFor: stillFor, lost: lost)

        case .windUp:
            setAction(.windUp)
            if stealing {
                // friend の横取り：相手が触っている間、うずうずしながらカーソルを目で追う。相手が触り終えたらやめて見る側へ。
                dashSpot = pointer
                if !share.steal && !share.itch {
                    enter(.chase, now)
                    break
                }
            }
            pose.lookAt = dashSpot
            if elapsed >= modeLength, stealing {
                // 溜め終わった＝走って行って、ふつうのチョンチョンへ（跳びかからない・追い越さない）。
                // 触ってよくなるのは次の tick から（まとめる役が相手を外して、この猫に替える）。
                runBoostUntil = now + 1.0
                overshootPlanned = false
                pouncePlanned = false
                dribblePlanned = false
                sneakIn = false
                enter(.chase, now)
                break
            }
            if elapsed >= modeLength {
                if tuning.pounces, floorDistance(pose.position, dashSpot) <= tuning.clingReach + tuning.pounceLeap {
                    // 足踏みの構えから、そのまま跳ぶ（走らない）。
                    startPounce(at: dashSpot, over: false, screens: screens, now)
                    pounceStill = true
                } else {
                    startDash(at: dashSpot, speed: tuning.pounceSpeed, now)
                }
            }

        case .dash:
            dash(now: now, dt: dt, pointer: pointer, stillFor: stillFor, screens: screens)

        case .pounce:
            pounceStep(now: now, pointer: pointer, stillFor: stillFor, screens: screens)

        case .miss:
            missStep(now: now, dt: dt, pointer: pointer)

        case .hiss:
            hissStep(now: now, dt: dt, pointer: teasedBy ?? pointer)

        case .dribble:
            (warp, rolling) = dribbleStep(now: now, dt: dt, pointer: pointer)

        case .pushAway:
            (warp, rolling) = pushAway(now: now, dt: dt, pointer: pointer)

        case .carry:
            (warp, rolling) = carryStep(now: now, dt: dt, pointer: pointer)

        case .bored:
            if share.come {
                // friend：飽きていても、もう1匹が触り始めたら気づいて見に来る。
                enter(.notice, now, length: Double.random(in: tuning.noticeTime, using: &rng))
                break
            }
            if elapsed >= modeLength {
                motionEnergy = 0
                wanderTarget = nil
                restUntil = now + Double.random(in: 0.5...2, using: &rng)
                enter(.wander, now)
            }
        }

        // （くわえる・置く間の pawExtension は頭の下ろし具合＝描く側がこれで carryPick をこする）
        if !pose.action.isPaw, pose.action != .carryPick {
            pose.pawExtension = max(0, pose.pawExtension - CGFloat(dt) * 8)
        }
        pose.earsBack = mode == .hiss ? 1 : (now < earsUntil && mode != .sleep ? tuning.grumpyEars : 0)
        pose.keenLook = mode == .chase && share.trail != nil
        keepOnScreen(screens)
        pendingWarp = warp
        return CatOutput(pose: pose, mode: mode, warp: warp, rolling: warp != nil && rolling, frameRate: frameRate)
    }

    // MARK: - 状態ごとの処理

    /// friend：追いかけっこの1 tick（`share.playTo` へ `playPace` で・止まらずに＝追う方は相手へ、逃げる方は相手から離れた所へ）。
    /// 待つ間（`playWait`）はその場で相手の方へ足を踏み替えて向き直り、構える（`playReady`＝お尻フリフリ）。
    private mutating func playStep(to: CGPoint, now: Double, dt: Double) {
        wanderTarget = nil
        restUntil = now + 0.5
        pose.lookAt = share.playLook
        if pose.action.posture != .up { setAction(.stand) }
        if share.playWait {
            if now < riseUntil { return }
            faceInPlace(share.playLook ?? to, dt: dt, rest: share.playReady ? .windUp : .crouch)
            return
        }
        turning = false
        _ = moveToward(to, speed: share.playPace, dt: dt, brake: false)
        setAction(gait)
    }

    /// friend：兄について歩く1 tick（`share.strollTo` へ `strollPace` で・止まらずに）。`strollRest` があれば、そこへ歩いて行ってそれで休む。
    /// 待つ間（`strollWait`）は、座って休んでいたらそのまま・立っていたらその場で兄の方へ足を踏み替えて向き直って立つ。
    private mutating func strollStep(to: CGPoint, now: Double, dt: Double) {
        wanderTarget = nil
        restUntil = now + 1
        pose.lookAt = share.strollLook
        if let rest = share.strollRest {
            if pose.position.distance(to: to) > 1 {
                turning = false
                if pose.action.posture != .up { setAction(.stand) }
                if !moveToward(to, speed: share.strollPace, dt: dt) {
                    setAction(gait)
                    return
                }
            }
            if pose.action != rest { setAction(stepOut(dt) ? .walk : rest) }
            return
        }
        if share.strollBack {
            // 向きを変えずに後ずさる（歩きの逆回し＝足が床を滑らない）・着いたら見る先へ向き直って立つ。
            if pose.action.posture != .up { setAction(.stand) }
            if now < riseUntil { return }
            if pose.position.distance(to: to) > 1 {
                turning = false
                if !moveToward(to, speed: share.strollPace, dt: dt, faceMovement: false) {
                    setAction(gait)
                    return
                }
            }
            faceInPlace(share.strollLook ?? to, dt: dt, rest: .stand)
            return
        }
        if share.strollWait {
            if pose.action.posture != .up || now < riseUntil { return }
            faceInPlace(share.strollLook ?? to, dt: dt, rest: .stand, square: share.strollSquare)
            return
        }
        turning = false
        if pose.action.posture != .up { setAction(.stand) }
        _ = moveToward(to, speed: share.strollPace, dt: dt, brake: false)
        setAction(gait)
    }

    /// friend：動いたカーソルを目線だけで見る（その場で向き直って構える）。`share.itch` でカーソルへ向いて足踏み（うずうず）→走り出す。
    private mutating func stareStep(at p: CGPoint, now: Double, dt: Double) {
        wanderTarget = nil
        restUntil = now + 0.5
        pose.lookAt = p
        if pose.action.posture != .up {
            setAction(.stand)
            return
        }
        if now < riseUntil { return }
        if share.itch {
            // 溜め終わったら走って寄る＝横取りの足踏みと同じ道（stealing）。
            if turnInPlace(to: heading(from: pose.position, to: p), dt: dt) {
                turning = false
                stealing = true
                dashSpot = p
                enter(.windUp, now, length: Double.random(in: tuning.windUpTime, using: &rng))
                setAction(.windUp)
            } else {
                setAction(.stalk)
            }
            return
        }
        faceInPlace(p, dt: dt, rest: .crouch)
    }

    /// friend：しっぽをチョンチョンされた反応の後、散歩へ戻る（少しその場にいてから＝カーソルは追わない）。
    /// friend：ミュージックで再生中に、まとめる役が決めたウィンドウの中の所へ歩いて行き、手前へきちんと向き直って座る。
    /// カーソルは見ない（正面）・座っている間は寝に行かない（sleepAfter の段より先）。
    private mutating func tuneStep(at spot: CGPoint, now: Double, dt: Double) {
        teasedBy = nil
        stretchPending = false
        stretchStart = nil
        snooze = nil
        wanderTarget = nil
        restUntil = now + 1
        pose.lookAt = nil
        if pose.position.distance(to: spot) > 1, !moveToward(spot, speed: tuning.walkSpeed, dt: dt) {
            setAction(gait)
            return
        }
        if turning || pose.heading != share.tuneFace {
            if pose.action.posture != .up { setAction(.walk) }
            turning = !turnInPlace(to: share.tuneFace, dt: dt)
        }
        setAction(turning || stepOut(dt) ? .walk : .sit)
    }

    /// 自分で起きた後の伸び（その場・体は動かさない）＝立ち上がるのを待ってから stretch を1回・終えたら少し立ってから自由時間へ。
    private mutating func stretchStep(now: Double) {
        wanderTarget = nil
        restUntil = now + 1
        guard let start = stretchStart else {
            if pose.action.posture != .up {
                setAction(.stand)
                return
            }
            if now < riseUntil { return }
            stretchPending = false
            stretchStart = now
            setAction(.stretch)
            return
        }
        if now - start >= tuning.stretchTime {
            stretchStart = nil
            setAction(.stand)
        }
    }

    /// 乱数を引かずに範囲の中の値を決める（seed から・CatSim の seed ごとの乱数の流れを変えない）。
    private func spread(_ r: ClosedRange<Double>, _ seed: Double) -> Double {
        let f = sin(seed * 12.9898 + Double(pose.position.x) * 0.0731) * 43758.5453
        return r.lowerBound + (r.upperBound - r.lowerBound) * (f - f.rounded(.down))
    }

    private mutating func backToWander(_ now: Double) {
        teasedBy = nil
        motionEnergy = 0
        wanderTarget = nil
        restUntil = now + 1
        enter(.wander, now)
        setAction(.stand)
    }

    /// friend：相手のしっぽの先（tip＝真下の床・高さは `share.pokeHeight`）をチョンチョンする1 tick。
    /// spot（まとめる役が決めた立つ所）へ歩いて、しっぽの先が使う前足の前（tapReach 先・横へ tapLane）に来る向きへ足を踏み替えて向き直り、
    /// 身を低くして少し狙ってから、つま先で何度もちょん（カーソルは動かさない）。届くたびに `pokes` を数える。
    private mutating func pokeStep(at tip: CGPoint, from spot: CGPoint, now: Double, dt: Double) {
        wanderTarget = nil
        restUntil = now + 1
        pose.lookAt = tip
        if pose.position.distance(to: spot) > 1 {
            poke = nil
            turning = false
            if pose.action.posture != .up { setAction(.stand) }
            if !moveToward(spot, speed: share.strollPace, dt: dt) {
                setAction(gait)
                return
            }
        }
        if pose.action.posture != .up || now < riseUntil {
            setAction(.stand)
            return
        }
        // 向き：しっぽの先が使う前足の前に来る向き（左右の前足のうち、奥を向かない方＝前足が見える）。
        let t = tuning.floorTilt
        let dx = tip.x - pose.position.x, dy = (tip.y - pose.position.y) / t
        let d = max(hypot(dx, dy), tuning.tapLane + 1)
        let turnBy = atan2(tuning.tapLane, sqrt(d * d - tuning.tapLane * tuning.tapLane))
        let right = atan2(sin(atan2(dy, dx) + turnBy) * t, cos(atan2(dy, dx) + turnBy))
        let left = atan2(sin(atan2(dy, dx) - turnBy) * t, cos(atan2(dy, dx) - turnBy))
        let useLeft = poke?.left ?? (sin(left) < sin(right))
        if poke == nil || turning {
            if turnInPlace(to: useLeft ? left : right, dt: dt) {
                turning = false
                if poke == nil { poke = (now, nil, useLeft) }
            } else {
                turning = true
                setAction(.stalk)
                return
            }
        }
        if stepOut(dt) {
            setAction(.stalk)
            return
        }
        guard var p = poke else { return }
        // 身を低くして狙う → ちょん（持ち上げ 0.1 秒・突く 0.05 秒・乗せたまま 0.1 秒・下ろす 0.18 秒）→ 間をあけて、また。
        let raise = 0.1, strike = 0.05, hold = 0.1, lower = 0.18
        if p.strokeAt == nil, now - p.aimedAt >= Self.pokeAim { p.strokeAt = now }
        guard let s = p.strokeAt else {
            setAction(.crouch)
            poke = p
            return
        }
        let u = now - s
        let before = pose.pawExtension
        if u < raise {
            pose.pawExtension = 0.5 * CGFloat(smoothstep(u / raise))
        } else if u < raise + strike {
            let v = CGFloat((u - raise) / strike)
            pose.pawExtension = 0.5 + 0.5 * v * v
        } else if u < raise + strike + hold {
            pose.pawExtension = 1
        } else if u < raise + strike + hold + lower {
            pose.pawExtension = 1 - CGFloat(smoothstep((u - raise - strike - hold) / lower))
        } else {
            pose.pawExtension = 0
            // （次の1回まで＝届いた回数で少しずつ間を変える＝同じ間隔で叩かない）
            if u >= raise + strike + hold + lower + (pokes % 2 == 0 ? 0.22 : 0.38) { p.strokeAt = now }
        }
        if before < 1, pose.pawExtension >= 1 { pokes += 1 }
        setAction(p.left ? .pawLeft : .paw)
        let c = sqrt(1 - t * t)
        pose.pawTip = CGVector(dx: tip.x - pose.position.x, dy: tip.y - pose.position.y + share.pokeHeight * c)
        pose.pawHeight = share.pokeHeight
        poke = p
    }

    /// friend：しっぽの先の所に着いて向き直ってから、最初にちょんとするまで（身を低くして狙う・秒）。
    private static let pokeAim = 0.45

    /// その場で見る先へ（大きく外れた時だけ）足を踏み替えて向き直り、rest で構える。
    /// square＝ずれが小さくても合わせる（friend の `strollSquare`）。
    private mutating func faceInPlace(_ p: CGPoint, dt: Double, rest: CatAction, square: Bool = false) {
        let h = restHeading(heading(from: pose.position, to: p))
        let tilt = tuning.floorTilt
        let off = abs(angleDifference(floorYaw(screenHeading: h, tilt: tilt), floorYaw(screenHeading: pose.heading, tilt: tilt)))
        if turning || off > (square ? 0.15 : tuning.settleTurn) { turning = !turnInPlace(to: h, dt: dt) }
        setAction(turning || stepOut(dt) ? .stalk : rest)
    }

    private mutating func react(_ now: Double, sudden: Bool, pointer: CGPoint) {
        headingToBed = false
        if sudden {
            startle(now, pointer: pointer)
        } else {
            enter(.notice, now, length: Double.random(in: tuning.noticeTime, using: &rng))
        }
    }

    /// ビクッ。カーソルが急に自分の方へ来た時は、たまに代わりに威嚇（子猫）。
    private mutating func startle(_ now: Double, pointer: CGPoint) {
        if tuning.hisses, approached, now - lastHiss > tuning.hissRest,
           Double.random(in: 0..<1, using: &rng) < tuning.hissChance {
            startHiss(now, pointer: pointer)
            return
        }
        lastStartle = now
        enter(.startle, now, length: tuning.startleTime)
    }

    // MARK: - 威嚇・イカ耳（子猫）

    /// 周りでの行ったり来たりを数え、イカ耳の間を延ばす。急に自分の方へ来たかも見る。
    private mutating func watchFidget(now: Double, dt: Double, pointer: CGPoint, prev: CGPoint?, userMoved: Bool, sudden: Bool) {
        fidget *= CGFloat(pow(0.5, dt / tuning.fidgetHalfLife))
        if userMoved, let prev {
            let step = CGVector(dx: pointer.x - prev.x, dy: pointer.y - prev.y)
            if hypot(step.dx, step.dy) >= tuning.fidgetStep {
                if let last = lastUserStep, now - lastUserStepAt < tuning.fidgetMemory, last.dx * step.dx + last.dy * step.dy < 0,
                   floorDistance(pose.position, pointer) < tuning.fidgetRadius {
                    fidget += 1
                }
                lastUserStep = step
                lastUserStepAt = now
            }
            if sudden {
                // 床の上で：動く向きと猫への向きの cos・そのまま進んだ時に猫のいちばん近くを通る距離。
                let tilt = tuning.floorTilt
                let v = CGVector(dx: step.dx, dy: step.dy / tilt), c = CGVector(dx: pose.position.x - prev.x, dy: (pose.position.y - prev.y) / tilt)
                let lv = hypot(v.dx, v.dy), lc = hypot(c.dx, c.dy)
                if lv > 0, lc > 0 {
                    let along = (v.dx * c.dx + v.dy * c.dy) / lv
                    let pass = abs(v.dx * c.dy - v.dy * c.dx) / lv
                    approached = along / lc >= tuning.hissApproach && pass < tuning.hissNear
                }
            }
        }
        if fidget >= tuning.fidgetEars { earsUntil = now + tuning.earsHold }
    }

    /// 周りでやたらかちゃかちゃ動かされて、威嚇する時か。
    private func fidgeted(_ now: Double) -> Bool {
        tuning.hisses && fidget >= tuning.fidgetHiss && now - lastHiss > tuning.hissRest
    }

    /// 威嚇を始める。まず横向きへ（カーソルが真横に来る向き・その場で足を踏み替えて）向き直る。
    private mutating func startHiss(_ now: Double, pointer: CGPoint) {
        lastHiss = now
        lastStartle = now
        fidget = 0
        let tilt = tuning.floorTilt
        let yaw = floorYaw(screenHeading: pose.heading, tilt: tilt)
        let toward = floorYaw(screenHeading: heading(from: pose.position, to: pointer), tilt: tilt)
        // 横向きの2つのうち、回る量が少ない方。ただし奥（上）を向きすぎる方は避ける（背中しか見えない）。
        var candidates = [toward + .pi / 2, toward - .pi / 2]
        candidates.sort { abs(angleDifference($0, yaw)) < abs(angleDifference($1, yaw)) }
        let screen = candidates.map { atan2(sin($0) * tilt, cos($0)) }
        hissHeading = sin(screen[0]) > sin(tuning.maxUpTilt) ? screen[1] : screen[0]
        // カーソルから離れる側へ跳ねる（床の上の向き→画面上の差）。
        hissSide = CGVector(dx: -cos(toward), dy: -sin(toward) * tilt)
        hissStart = nil
        enter(.hiss, now)
    }

    /// にゃーで向く先＝相手（弟の足元）の方・奥へは maxUpTilt まで（背中しか見えない）。
    private func meowHeading(to p: CGPoint) -> CGFloat {
        let h = heading(from: pose.position, to: p)
        let up = tuning.maxUpTilt
        guard sin(h) > sin(up) else { return h }
        return cos(h) >= 0 ? up : .pi - up
    }

    /// friend：ビクッの後、相手の方へ足を踏み替えて向き直ってから「にゃー」（その場・体は動かさない）→散歩へ戻る（カーソルは追わない）。
    private mutating func meowStep(now: Double, dt: Double, at from: CGPoint) {
        pose.lookAt = from
        guard var m = meowing else { return }
        guard let start = m.start else {
            if pose.action.posture != .up {
                setAction(.stand)
                return
            }
            if now < riseUntil { return }
            if turnInPlace(to: m.heading, dt: dt) || now - modeStart > tuning.startleTime + 1.5 {
                pose.heading = m.heading
                m.start = now
                setAction(.meow)
            } else {
                setAction(.walk)
            }
            meowing = m
            return
        }
        if now - start >= tuning.meowTime { backToWander(now) }
    }

    private mutating func hissStep(now: Double, dt: Double, pointer: CGPoint) {
        pose.lookAt = pointer
        guard let start = hissStart else {
            // 座った・寝た所からは、立ち上がってから向き直る（一気に向きを変えない＝足を踏み替えて回る）。
            if pose.action.posture != .up {
                setAction(.stand)
                return
            }
            if now < riseUntil { return }
            if turnInPlace(to: hissHeading, dt: dt) || now - modeStart > 1.5 {
                pose.heading = hissHeading
                hissStart = now
                hissOrigin = pose.position
                setAction(.hiss)
            } else {
                setAction(.walk)
            }
            return
        }
        let t = (now - start) / tuning.hissTime
        if t >= 1 {
            if teasedBy != nil {
                backToWander(now)
                return
            }
            runBoostUntil = now + 1.0
            enter(.chase, now)
            return
        }
        // 宙にいる間だけ、横へ一定の速さでずれる（床に着いている間は動かない＝足が滑らない）。
        let hops = tuning.hissHops.reduce(0.0) { $0 + min(max((t - $1.off) / ($1.land - $1.off), 0), 1) }
        let shift = tuning.hissShift * CGFloat(hops)
        pose.position = CGPoint(x: hissOrigin.x + hissSide.dx * shift, y: hissOrigin.y + hissSide.dy * shift)
    }

    private mutating func chase(now: Double, dt: Double, pointer: CGPoint, stillFor: Double, screens: [CGRect],
                                moving: CGFloat) {
        let still = stillFor >= tuning.stillDelay
        pose.lookAt = pointer
        chaseGoal = nil

        // friend：小さいウィンドウの上の縁から2匹で覗く（まとめる役が決めた所へ、ウィンドウの横を回って歩いて行き、
        // 決めた向き（手前）へきちんと向き直って伏せる＝前足の先が縁の線に乗る。体は回さず、カーソルは目で追う＝触らない）。
        if let spot = share.peekAt {
            settled = false
            if let via = share.peekVia ?? share.dodge, pose.position.distance(to: spot) > 1 {
                chaseGoal = via
                _ = moveToward(via, speed: tuning.walkSpeed, dt: dt, brake: false)
                setAction(gait)
                return
            }
            if pose.position.distance(to: spot) > 1 {
                chaseGoal = spot
                if !moveToward(spot, speed: tuning.walkSpeed, dt: dt) {
                    setAction(gait == .walk && floorDistance(pose.position, spot) < 60 ? .stalk : gait)
                    return
                }
            }
            if turning || pose.heading != share.peekFace {
                if pose.action.posture != .up { setAction(.stalk) }
                turning = !turnInPlace(to: share.peekFace, dt: dt)
            }
            let tip = tuning.peekTip
            pose.pawTip = floorOffset(screenHeading: pose.heading, forward: tip.forward, right: tip.right, tilt: tuning.floorTilt)
                + CGVector(dx: 0, dy: tip.up)
            setAction(turning || stepOut(dt) ? .stalk : .crouch)
            return
        }

        // friend：動いているカーソルを、2匹並んで座って眺める（まとめる役が決めた所へ歩いて、座って目で追う）。
        if let spot = share.gazeAt {
            settled = false
            if pose.position.distance(to: spot) > 1 { chaseGoal = spot }
            // （すれ違う相手は回り込む＝share.dodge・止まらずに）
            if pose.position.distance(to: spot) > 1, let via = share.dodge {
                _ = moveToward(via, speed: tuning.walkSpeed, dt: dt, brake: false)
                setAction(gait)
                return
            }
            if pose.position.distance(to: spot) > 1, !moveToward(spot, speed: tuning.walkSpeed, dt: dt) {
                setAction(gait == .walk && floorDistance(pose.position, spot) < 60 ? .stalk : gait)
                return
            }
            // 向きが大きく外れた時だけ、立って足を踏み替えて向き直り、また座る。
            let h = restHeading(heading(from: pose.position, to: pointer))
            let tilt = tuning.floorTilt
            let off = abs(angleDifference(floorYaw(screenHeading: h, tilt: tilt), floorYaw(screenHeading: pose.heading, tilt: tilt)))
            if turning || off > tuning.settleTurn {
                if pose.action.posture != .up { setAction(.stalk) }
                turning = !turnInPlace(to: h, dt: dt)
            }
            setAction(turning || stepOut(dt) ? .stalk : .sit)
            return
        }

        // friend：もう1匹がくわえて運んでいる間は、横に並ばずに後ろ（少し斜め後ろ）をついて行く・顔はカーソルへ。
        // 小走りで運ぶ相手には頑張ってついて行く＝走らない猫（弟）はいちばん速い速足（runSpeed）で。
        // 速さ・待つかは CatFriends が決める（運ぶ猫の速さに合わせて歩き続ける＝毎 tick 着いて止まらない）。
        if let spot = share.trail {
            settled = false
            pose.lookAt = share.trailLook ?? pointer
            // 待つ（運ぶ猫が止まった・追いつきすぎた・曲がって戻ってきた）＝振り返って戻らずに、その場でカーソルの方を向く。
            if share.trailWait {
                let tilt = tuning.floorTilt
                let h = restHeading(heading(from: pose.position, to: share.trailLook ?? pointer))
                let off = abs(angleDifference(floorYaw(screenHeading: h, tilt: tilt), floorYaw(screenHeading: pose.heading, tilt: tilt)))
                if turning || off > tuning.settleTurn { turning = !turnInPlace(to: h, dt: dt) }
                setAction(turning || stepOut(dt) ? .stalk : .crouch)
                return
            }
            turning = false
            let speed = min(share.trailPace, share.hurry && !tuning.runs ? tuning.runSpeed : tuning.walkSpeed)
            let before = (pose.position, pose.heading, pose.gaitPhase)
            _ = moveToward(spot, speed: speed, dt: dt, brake: false)
            // （その場で向き直る間は足を踏み替える＝忍び足・追いついて止まった時だけ構える）
            let still = pose.position.distance(to: before.0) < 0.2
            setAction(!still ? gait : (pose.heading != before.1 || pose.gaitPhase != before.2 ? .stalk : .crouch))
            return
        }

        // friend：相手がチョンと渡してくれる時は、相手の前寄り（まとめる役が決めた所）へ歩いて、カーソルの方を向いて構えて待つ
        // （近づいてくるカーソルから、どかない）。
        if let spot = share.receiveAt {
            settled = false
            if pose.position.distance(to: spot) > 1.5 { chaseGoal = spot }
            if pose.position.distance(to: spot) > 1.5, let via = share.dodge {
                turning = false
                _ = moveToward(via, speed: tuning.walkSpeed, dt: dt, brake: false)
                setAction(gait)
                return
            }
            if pose.position.distance(to: spot) > 1.5, !moveToward(spot, speed: tuning.walkSpeed, dt: dt) {
                turning = false
                setAction(gait == .walk && floorDistance(pose.position, spot) < 60 ? .stalk : gait)
                return
            }
            let h = restHeading(heading(from: pose.position, to: pointer))
            let tilt = tuning.floorTilt
            let off = abs(angleDifference(floorYaw(screenHeading: h, tilt: tilt), floorYaw(screenHeading: pose.heading, tilt: tilt)))
            if turning || off > tuning.settleTurn { turning = !turnInPlace(to: h, dt: dt) }
            setAction(turning || stepOut(dt) ? .stalk : .crouch)
            return
        }

        if !mayTouch {
            // 触れないなら、止まったカーソルにはすぐ飽きる（friend でもう1匹が触っている間は、飽きずにそばで見る）。
            if !share.otherTouching, stillFor > Double.random(in: tuning.watchPatience, using: &rng) {
                // friend：相手がカーソルへ寄ってきている時は、その場で座って飽きずに、立ったまま散歩に出て離れる
                // （⚠️ カーソルのそばで飽きてあくびした弟を、カーソルへ来た兄が突っ切った＝座ってから立つのでは間に合わない）。
                if share.other.map({ floorDistance(pose.position, $0) < tuning.friendGap * 0.8 }) ?? false {
                    tap = nil
                    pushEdge = nil
                    motionEnergy = 0
                    wanderTarget = nil
                    restUntil = now
                    enter(.wander, now)
                    return
                }
                becomeBored(now, pointer: pointer)
                return
            }
        } else if still && pushEdge == nil {
            choosePushEdge(pointer: pointer, screens: screens)
        }

        // friend：譲る方は、相手が止まったカーソルへ向かっている間は叩く所へ割り込まない＝見る所に立つ
        // （2匹とも叩く所へ寄って、着いた所で重なった＝相手が触り始めたら見る側・相手がやめたら触ってよい）。
        let racing = share.yields && share.otherGoal.map { floorDistance($0, pointer) < tuning.friendWatch } ?? false
        let mine = mayTouch && !racing

        // そばに着いて落ち着いたら、カーソルが少し動いても体は動かさず、目と頭で追う。
        // ⚠️ 立つ所はカーソルと一緒に動く＝毎 tick そこへ合わせ直すと、歩いていないのに体だけが床を滑る。カーソルが離れたら、ちゃんと歩いて寄る。
        if settled {
            let wantsTap = mine && still && pushEdge != nil
            // friend で譲る方は、カーソルから少し離れた所で見る・相手が寄ってきたら歩いてどく。
            let comfort = share.yields ? (tuning.friendWatch - 40)...(tuning.friendWatch + 30) : tuning.comfort
            let crowded = share.yields && share.other.map { floorDistance(pose.position, $0) < tuning.friendGap * 0.8 } ?? false
            if !wantsTap && !crowded && comfort.contains(floorDistance(pose.position, pointer)) {
                // friend：相手のチョンを見ているうちにうずうず＝カーソルへ向き直って、身を低くしてお尻フリフリ（溜め終わったら走って横取り）。
                if share.steal {
                    if turnInPlace(to: heading(from: pose.position, to: pointer), dt: dt) {
                        turning = false
                        stealing = true
                        dashSpot = pointer
                        enter(.windUp, now, length: Double.random(in: tuning.windUpTime, using: &rng))
                        setAction(.windUp)
                    } else {
                        setAction(.stalk)
                    }
                    return
                }
                // ゆっくり前足の届く所へ来たカーソルには、ときどき飛びついて掴む（そのまま引きずられる）。
                let g = floorFrame(CGVector(dx: pointer.x - pose.position.x, dy: pointer.y - pose.position.y), heading: pose.heading)
                let inGrab = g.forward > 26 && g.forward < tuning.clingReach + 4 && abs(g.right) < 20
                if !inGrab {
                    grabPlanned = nil
                } else if mayTouch, moving > 0, moving < tuning.clingCatchSpeed, now >= grabAfter {
                    if grabPlanned == nil { grabPlanned = Double.random(in: 0..<1, using: &rng) < tuning.grabChance }
                    if grabPlanned == true {
                        startCling(now, pointer: pointer)
                        return
                    }
                }
                // 向きが大きく外れた時だけ、足を踏み替えて向き直る（それまでは首だけで追う）。
                let h = restHeading(heading(from: pose.position, to: pointer))
                let tilt = tuning.floorTilt
                let off = abs(angleDifference(floorYaw(screenHeading: h, tilt: tilt), floorYaw(screenHeading: pose.heading, tilt: tilt)))
                if turning || off > tuning.settleTurn {
                    turning = !turnInPlace(to: h, dt: dt)
                }
                setAction(turning || stepOut(dt) ? .stalk : .crouch)
                return
            }
            settled = false
            turning = false
            pivotRest = nil
            grabPlanned = nil
        }

        let stand: CGPoint
        if mine, still, pushEdge != nil {
            // 使う前足の前（tapLane）にカーソルが来る所に立つ＝着いたらすぐ叩ける（子猫の前足は体の真ん中をほとんど越えない）。
            // 前足は今いる側の方（寄るまでに決める＝着く間際に左右が入れ替わって立つ所が跳ねないように）。
            if floorDistance(pose.position, pointer) > tuning.tapReach + 12 {
                tapLeft = floorFrame(CGVector(dx: pointer.x - pose.position.x, dy: pointer.y - pose.position.y), heading: pushHeading).right < 0
            }
            stand = pointer - reach(pushHeading, tuning.tapReach - frontLoss(pushHeading))
                - floorOffset(screenHeading: pushHeading, forward: 0, right: tapLeft ? -tuning.tapLane : tuning.tapLane, tilt: tuning.floorTilt)
        } else {
            // 猫のいる側から、カーソルの少し手前に立つ（friend で譲る方は、少し離れて・相手と重ならない所に）。
            if share.yields {
                stand = spaced(pointer - reach(heading(from: pose.position, to: pointer), tuning.friendWatch), around: pointer, screens: screens)
            } else {
                stand = pointer - reach(heading(from: pose.position, to: pointer), tuning.pawReach * 1.1)
            }
        }

        let distance = pose.position.distance(to: stand)
        chaseGoal = stand
        // friend：追う途中ですれ違う相手は、すり抜けずに回り込む（回り込む点はまとめる役が決める＝止まらずにそこへ歩く）。
        // 回り込む間は跳びかかり・ドリブル・追い越し・ぴょんこを決めない（回り終えてから、ふだんどおり決める）。
        if let via = share.dodge, distance > 8 {
            chasingFar = distance > tuning.runDistance * (chasingFar ? 0.8 : 1)
            let running = now < runBoostUntil || chasingFar
            _ = moveToward(via, speed: running ? tuning.runSpeed : tuning.walkSpeed, dt: dt, brake: false)
            setAction(gait)
            return
        }
        if still && dribblePlanned == nil {
            let far = pose.position.distance(to: pointer) > tuning.runDistance
            // 奥（画面の上）へ走り込む時はドリブルしない（後ろ姿で叩いても見えない・かわいくない）。
            let up = sin(heading(from: pose.position, to: pointer)) > tuning.dribbleUpSin
            dribblePlanned = far && !up && Double.random(in: 0..<1, using: &rng) < tuning.dribbleChance
            // ときどき、走り出す前に足踏みして溜める。
            if mine, dribblePlanned == true, Double.random(in: 0..<1, using: &rng) < tuning.windUpChance {
                if tuning.pounces {
                    // 跳びかかる猫は、跳ぶ所まで走って行って止まり、そこで足踏みしてから跳ぶ。
                    dribblePlanned = false
                    pouncePlanned = true
                    windUpFirst = true
                    sneakIn = false
                    return
                }
                dribblePlanned = nil
                dashSpot = pointer
                face(toward: pointer)
                enter(.windUp, now, length: Double.random(in: tuning.windUpTime, using: &rng))
                setAction(.windUp)
                return
            }
            if !tuning.dribbles {
                dribblePlanned = false
                pouncePlanned = tuning.pounces && far && Double.random(in: 0..<1, using: &rng) < tuning.pounceChance
                sneakIn = tuning.pounces && far && pouncePlanned != true
            }
        }
        // 止まったカーソルへ走っている時に1回だけ、勢い余って追い越す回かを決める（ドリブルで行くつもりの回も＝追い越したらドリブルはやめる）。
        if mine, still, overshootPlanned == nil, pose.action == .run {
            overshootPlanned = Double.random(in: 0..<1, using: &rng) < tuning.overshootChance
            if overshootPlanned == true {
                dribblePlanned = false
                let h = heading(from: pose.position, to: pointer)
                let past = pointer + floorStep(screenHeading: h, length: CGFloat.random(in: tuning.overshootLength, using: &rng),
                                               tilt: tuning.floorTilt)
                let screen = screenContaining(pointer, screens) ?? screens.first ?? .zero
                overshootSpot = screen.insetBy(dx: 30, dy: 20).clamp(past)
            }
        }
        // 跳びかかる回は、止まったカーソルへ減速せずに走り込み、前足が届く所で跳ぶ（追い越す回は、押さえ損ねて先まで跳ぶ）。
        if mine && still && pouncePlanned == true {
            let near = floorDistance(pose.position, pointer)
            let tilt = tuning.floorTilt
            let off = abs(angleDifference(floorYaw(screenHeading: heading(from: pose.position, to: pointer), tilt: tilt),
                                          floorYaw(screenHeading: pose.heading, tilt: tilt)))
            if windUpFirst {
                // 跳ぶ所（跳べる距離の少し内側）まで走って、減速して止まる → 足踏み（跳ぶのは windUp の後）。
                let h = heading(from: pose.position, to: pointer)
                let from = pointer - floorStep(screenHeading: h, length: tuning.clingReach + tuning.pounceLeap * 0.8, tilt: tilt)
                if near > tuning.clingReach + tuning.pounceLeap * 0.8 + 2 {
                    if !moveToward(from, speed: tuning.runSpeed, dt: dt) {
                        setAction(gait)
                        return
                    }
                }
                windUpFirst = false
                overshootSpot = nil
                if off <= tuning.pounceAim && near <= tuning.clingReach + tuning.pounceLeap {
                    dashSpot = pointer
                    enter(.windUp, now, length: Double.random(in: tuning.windUpTime, using: &rng))
                    setAction(.windUp)
                    return
                }
                // 向きが合わないまま近づいた＝この回は跳ばずに、ふつうに寄る。
                pouncePlanned = false
            } else if near <= tuning.clingReach + tuning.pounceLeap && off <= tuning.pounceAim {
                startPounce(at: pointer, over: overshootSpot != nil, screens: screens, now)
                return
            }
            if near > tuning.clingReach + 24 {
                _ = moveToward(pointer, speed: tuning.runSpeed, dt: dt, brake: false)
                setAction(gait)
                return
            }
            // 回り込みきれずに近づきすぎた＝この回は跳ばずに、ふつうに寄る。
            pouncePlanned = false
            overshootSpot = nil
        }
        // ドリブルで行く回は、止まったカーソルへ減速せずに走り込み、右の前足が着く所で叩き始める。
        if mine && still && dribblePlanned == true && pose.action == .run {
            let h = heading(from: pose.position, to: pointer)
            // 回り込みきれずに斜めから着きそうな時（すぐ手前でまだ体がカーソルを向いていない・近づきすぎた）は、
            // この回のドリブルはやめて、ふつうに止まる（叩く所を通り過ぎて、そのまわりを回ってしまう）。
            let near = pose.position.distance(to: pointer)
            let off = abs(angleDifference(pose.heading, h))
            // （すぐ手前では見ない＝叩く所は体の真ん中から前足の分だけ横にずれているので、向きの差が大きく出る）
            let room = near - tuning.dribbleTapForward
            if near < tuning.dribbleTapForward * tuning.floorTilt || sin(h) > tuning.dribbleUpSin
                || (off > 0.35 && room > 25 && room < tuning.runSpeed / tuning.runTurnRate * off) {
                dribblePlanned = false
            }
        }
        if mine && still && dribblePlanned == true && pose.action == .run {
            let h = heading(from: pose.position, to: pointer)
            if moveToward(pointer - dribbleTap(h, left: false), speed: tuning.runSpeed, dt: dt, brake: false) {
                startDribble(heading: h, pointer: pointer, screens: screens, now: now)
            } else {
                setAction(.run)
            }
            return
        }

        // 勢い余って追い越す回：カーソルの先まで走り抜けて止まり、振り返ってから戻る。
        if mine && still {
            if let spot = overshootSpot {
                if moveToward(spot, speed: tuning.runSpeed, dt: dt) {
                    overshootSpot = nil
                    overshootPause = now + Double.random(in: 0.3...0.6, using: &rng)
                    // 反対側に来た＝押す端と向きは、ここから選び直す。
                    pushEdge = nil
                    setAction(.crouch)
                } else {
                    setAction(gait)
                }
                return
            }
            if now < overshootPause {
                // 「あれ？」と止まって、振り返る（頭はカーソルを見る）。
                setAction(.crouch)
                return
            }
        }

        chasingFar = distance > tuning.runDistance * (chasingFar ? 0.8 : 1)
        // 跳ばない回は、離れた所から減速して忍び足で寄る（走る勢いのまま手前でぴたっと止まると、跳ばないのがおかしく見えた）。
        let sneaking = sneakIn && still
        creeping = distance < (sneaking ? tuning.sneakDistance : (creeping ? 80 : 60))
        if sneaking { chasingFar = chasingFar && distance > tuning.sneakDistance + 60 }
        let running = now < runBoostUntil || chasingFar
        // ぴょんこ（子猫）：寄り始める時に1回だけ、この寄り方で跳ねるかを決める。跳ぶのは区間の頭（4本とも床に着いた所）から頭まで
        // ＝止まっていた所からなら、足の位相を次の区間の頭へ進めてから跳び始める（宙で始まらない）・歩いている途中なら次の区間の頭から。
        if hopPlanned == nil {
            let room = floorDistance(pose.position, stand) - 60
            hopPlanned = tuning.hops && !sneaking && room > tuning.hopStride && Double.random(in: 0..<1, using: &rng) < tuning.hopChance
            if hopPlanned == true {
                let sections = min(Int.random(in: tuning.hopSections, using: &rng), max(1, Int(room / tuning.hopStride)))
                let start = (pose.gaitPhase / (2 * .pi)).rounded(.up) * 2 * .pi
                if !CatAction.gaits.contains(pose.action) { pose.gaitPhase = start }
                hopFrom = start
                hopEnd = start + Double(sections) * 2 * .pi
            }
        }
        // 跳び終えた・跳び始めそこねた（向き直り等で別の運びのまま区間の頭を過ぎた）ら、この寄り方ではもう跳ばない。
        if let end = hopEnd, pose.gaitPhase >= end || (pose.action != .hop && pose.gaitPhase > hopFrom + 0.5) { hopEnd = nil }
        let speed = running ? tuning.runSpeed : (creeping ? tuning.stalkSpeed : tuning.walkSpeed)
        // 進む方を向いて歩く（向きを変えずに横や後ろへ動くと、足は前へ歩く形なので滑って見える）。着く間際だけカーソルを向く。
        // 近づきすぎていて、立つ所がすぐ後ろにある時は、カーソルを見たまま後ずさる
        // （向き直って離れ、また向き直ってカーソルを向く、を挟むと、その場でくるくる回って見える）。
        let backOff = distance <= 45 && abs(angleDifference(heading(from: pose.position, to: stand),
                                                            heading(from: pose.position, to: pointer))) > 2.2
        if backOff || distance <= 8 { hopEnd = nil }
        let hopping = hopEnd != nil && pose.gaitPhase >= hopFrom - 1e-9
        let headingBefore = pose.heading
        let arrived = moveToward(stand, speed: hopping ? tuning.hopSpeed : (backOff ? min(speed, tuning.stalkSpeed) : speed), dt: dt,
                                 faceMovement: distance > 8 && !backOff, hop: hopping)
        // カーソルの方へ向く（一気に向けると、描く側では台の上でくるっと回る）。
        if backOff {
            turnToward(pointer, dt: dt)
        } else if distance <= 8 {
            turnToward(pointer, rest: true, dt: dt)
        }
        if arrived {
            // 曲がりながら着いた時は、半歩足踏みしてから構える（描く側の体は少し遅れて回る＝すぐ構えると、構えたまま台の上で回った）。
            let tilt = tuning.floorTilt
            let d = floorYaw(screenHeading: pose.heading, tilt: tilt) - floorYaw(screenHeading: headingBefore, tilt: tilt)
            if abs(atan2(sin(d), cos(d))) > 0.01, CatAction.gaits.contains(pose.action), pose.action != .hop {
                pivotRest = (pose.gaitPhase / .pi).rounded(.up) * .pi
            }
            setAction(stepOut(dt) ? (pose.action == .trot ? .trot : .stalk) : .crouch)
            settled = true
            hopPlanned = nil
            hopEnd = nil
        } else {
            // すぐそばでは、身を低くしたまま忍び足で寄る。
            setAction(gait == .walk && !running && creeping ? .stalk : gait)
        }

        if arrived && mine && still, pushEdge != nil {
            // 向きは pushAway が足を踏み替えて合わせる（一瞬で向きを変えると、台の上の置物に見える）。
            // 届く所にあれば、その場ですぐ叩く（届かなければ、すぐ向き直る・歩いて寄る）。
            settled = false
            following = false
            stepping = false
            tap = nil
            firstTap = true
            lastShy = false
            let g = floorFrame(CGVector(dx: pointer.x - pose.position.x, dy: pointer.y - pose.position.y), heading: pose.heading)
            tapLeft = g.right < -2 ? true : (g.right > 2 ? false : Bool.random(using: &rng))
            shownLeft = tapLeft
            shownSwipe = tuning.swipes
            followAt = now
            nextTapAt = now
            enter(.pushAway, now)
        }
    }

    // MARK: - しがみつき

    private mutating func startCling(_ now: Double, pointer: CGPoint) {
        tap = nil
        pushEdge = nil
        dribblePlanned = nil
        grabPlanned = nil
        settled = false
        clingUntil = now + Double.random(in: tuning.clingTime, using: &rng)
        pinUntil = 0
        // 離してから（早く離されても、掴んでいた分の後から）しばらくは、もう飛びつかない。
        grabAfter = clingUntil + Double.random(in: tuning.grabRest, using: &rng)
        setAction(.cling)
        enter(.cling, now)
        hold(pointer)
    }

    /// 両前足をカーソルに掛けた形にする：体をカーソルへ向け、前足の届く長さより離れた分だけ引き寄せる
    /// （紐で引かれる物と同じ＝向きは遅れて付いてくる）。引かれた距離で後ろ足がばたつく。
    /// dt＝向き直る時間（0＝掴んだ瞬間＝すぐ向く）。向き直る速さには上限（clingTurnRate）＝一気に向きが跳ぶと高速回転に見えた。
    private mutating func hold(_ pointer: CGPoint, dt: Double = 0) {
        let tilt = tuning.floorTilt
        let dx = pointer.x - pose.position.x, dy = (pointer.y - pose.position.y) / tilt
        let d = hypot(dx, dy)
        if d > 1 {
            var yaw = atan2(dy, dx)
            if dt > 0 {
                let now = floorYaw(screenHeading: pose.heading, tilt: tilt)
                let limit = tuning.clingTurnRate * CGFloat(dt)
                yaw = now + min(limit, max(-limit, angleDifference(yaw, now)))
            }
            pose.heading = atan2(sin(yaw) * tilt, cos(yaw))
            if d > tuning.clingReach {
                let pull = d - tuning.clingReach
                pose.position.x += dx / d * pull
                pose.position.y += dy / d * pull * tilt
                pose.gaitPhase += Double(pull / tuning.clingStride) * 2 * .pi
            }
        }
        pose.pawTip = CGVector(dx: pointer.x - pose.position.x, dy: pointer.y - pose.position.y)
    }

    /// 両前足をカーソルに掛けたまま、腹ばいで引きずられる。カーソルには触るだけで、動かさない。
    /// 速く動かされたら振りほどかれ、止まったら起き上がって、またチョンチョン。
    private mutating func clingStep(now: Double, dt: Double, pointer: CGPoint, stillFor: Double, lost: Bool) {
        let tilt = tuning.floorTilt
        let dx = pointer.x - pose.position.x, dy = (pointer.y - pose.position.y) / tilt
        let d = hypot(dx, dy)
        let held = now - modeStart
        // 振りほどかれた・体の下まで来て前足が届かない・掴んでいるのに飽きた・真横より後ろへ引かれた。
        let askew = abs(angleDifference(atan2(dy, dx), floorYaw(screenHeading: pose.heading, tilt: tilt)))
        if lost || clingSpeed > tuning.clingLoseSpeed || d < tuning.clingReach * 0.35 || now >= clingUntil
            || (d > tuning.clingReach * 0.6 && askew > tuning.clingLetGo) {
            if held < 0.25 {
                // 掴みかけただけ＝そのまま目で追う。
                enter(.chase, now)
                settled = true
            } else {
                // 置いていかれて、きょとんと見送る。
                setAction(.crouch)
                enter(.notice, now, length: Double.random(in: 0.5...1.0, using: &rng))
            }
            return
        }
        if stillFor > 0.25 && held > 0.3 && now >= pinUntil {
            // 止まった＝起き上がって、チョンチョンへ。
            enter(.chase, now)
            return
        }
        setAction(.cling)
        pose.lookAt = pointer
        hold(pointer, dt: dt)
    }

    // MARK: - チョンチョン

    /// 止まったカーソルを前足でつついて、端へ押していく。返り値＝カーソルの移動先と、前足を離れて滑っているか。
    private mutating func pushAway(now: Double, dt: Double, pointer: CGPoint) -> (CGPoint?, Bool) {
        guard mayTouch, let edge = pushEdge else {
            tap = nil
            enter(.chase, now)
            return (nil, false)
        }
        pose.lookAt = pointer
        // 弾いている間、体は動かさない＝前足の先だけがカーソルと一緒に動く（3D は前足を曲げ伸ばしして合わせる）。
        if let t = tap {
            return tapStep(t, edge: edge, now: now, pointer: pointer)
        }

        let remaining = remainingToEdge(pointer, edge)
        if remaining <= 1 {
            becomeBored(now, pointer: pointer)
            return (nil, false)
        }
        // 見せる前足。次の前足（tapLeft）へは、前の前足を下ろしきってから替える。
        if pose.pawExtension <= 0 { shownLeft = tapLeft }
        pose.pawTip = CGVector(dx: pointer.x - pose.position.x, dy: pointer.y - pose.position.y)

        // カーソルが前足で届く所にあれば、立ち位置はそのまま（届く方の前足で叩く）。
        // 届かなくなったら、弾いたカーソルを少し見送ってから、次に叩く所へ移る。
        var ready = false
        if !following {
            let here = floorFrame(pose.pawTip, heading: pose.heading)
            if canTap(here, left: tapLeft, heading: pose.heading) {
                ready = true
            } else if pose.pawExtension <= 0, canTap(here, left: !tapLeft, heading: pose.heading) {
                tapLeft.toggle()
                shownLeft = tapLeft
                ready = true
            } else if now >= followAt {
                following = true
                stepping = false
            }
        }
        if following {
            follow(dt: dt, pointer: pointer)
        } else if ready, now >= nextTapAt, share.passTo != nil, share.passNow, pass == .idle, pose.pawExtension <= 0 {
            // friend：譲る＝次の1回で、もう1匹の方へチョンと渡す（前足を下ろしきってから、払う側が相手の方になる前足で）。
            guard let plan = passPlan(to: share.passTo!, pointer: pointer) else {
                pass = .refused
                setAction(shownPaw)
                return (nil, false)
            }
            tapLeft = plan.left
            shownLeft = plan.left
            startTap(now, passTo: plan.to)
            setAction(shownPaw)
        } else if ready, now >= nextTapAt, share.passTo == nil, pose.pawExtension <= 0 || shownLeft == tapLeft {
            if let to = wantsCarry(now: now, pointer: pointer) {
                startCarry(now, dest: to.dest, toEdge: to.toEdge)
                return (nil, false)
            }
            startTap(now)
            setAction(shownPaw)
        } else {
            // 構えて、じっと見ている。
            setAction(shownPaw)
            pose.pawExtension = max(0, pose.pawExtension - CGFloat(dt) * retractRate)
        }
        return (nil, false)
    }

    // MARK: - くわえて運ぶ（子猫）

    private func mouth(_ h: CGFloat, pick: CGFloat? = nil) -> CGVector { tuning.carryMouth(h, pick: pick) }

    /// 頭を下ろした口先（carryPath の最後）がカーソルの真上に来る向き（今いる所から向き直るだけで）。
    private func carryHeading(to pointer: CGPoint) -> CGFloat {
        let t = tuning.floorTilt, tip = tuning.carryPathTip(1)
        let dx = pointer.x - pose.position.x, dy = (pointer.y - tip.up - pose.position.y) / t
        let d = max(hypot(dx, dy), abs(tip.right) + 1)
        let yaw = atan2(dy, dx) + atan2(tip.right, sqrt(d * d - tip.right * tip.right))
        return atan2(sin(yaw) * t, cos(yaw))
    }

    /// カーソルを運んでよい所（画面の端から carryMargin 内側）。
    private var carryBounds: CGRect { pushScreen.insetBy(dx: tuning.carryMargin, dy: tuning.carryMargin) }

    /// 口を放す所を決める（持ち上げた口先 p から、今の向き h から carryTurn まで曲がった方へ）。
    /// carryEdgeChance でその向きの端まで（画面の上で carryEdgeReach まで）・それ以外は carryLength 先（途中でぽとり）。
    /// 曲がる途中も含めて奥へ向きすぎない（口先が頭の陰になる）・画面の内側。決まらなければ nil（くわえない）。
    private mutating func carryDestination(from p: CGPoint, heading h: CGFloat) -> (dest: CGPoint, toEdge: Bool)? {
        let tilt = tuning.floorTilt
        let yaw = floorYaw(screenHeading: h, tilt: tilt)
        let b = carryBounds
        // （放したカーソルは口先の下の床へ落ちる＝落ちた所も内側＝口先は下の端から落ちる高さの分だけ上まで）
        let drop = tuning.carryTip.up
        let mouthBounds = CGRect(x: b.minX, y: b.minY + drop, width: b.width, height: max(0, b.height - drop))
        let wantEdge = Double.random(in: 0..<1, using: &rng) < tuning.carryEdgeChance
        // 端まで運ぶ回は、試した向きのうち端がいちばん近いもの（届かなければ途中でぽとり）。
        var nearest: (dest: CGPoint, seen: CGFloat)?
        var middle: CGPoint?
        // （前の 8 回＝途中でぽとりの向き・carryTurn まで。後ろの 12 回＝端まで運ぶ回だけ、carryEdgeTurn まで振り返って探す）
        for i in 0..<(wantEdge ? 20 : 8) {
            let wide = i >= 8
            let reach = wide ? tuning.carryEdgeTurn : tuning.carryTurn
            let off = CGFloat.random(in: -reach...reach, using: &rng)
            var length = CGFloat.random(in: tuning.carryLength, using: &rng)
            let level = (0...12).allSatisfy { k in
                let y = yaw + off * CGFloat(k) / 12
                return sin(atan2(sin(y) * tilt, cos(y))) <= sin(tuning.maxUpTilt)
            }
            let end = atan2(sin(yaw + off) * tilt, cos(yaw + off))
            // その向きの端まで（床の上の長さ）。
            let unit = floorStep(screenHeading: end, length: 1, tilt: tilt)
            var edge = CGFloat.infinity
            if unit.dx > 1e-6 { edge = min(edge, (mouthBounds.maxX - p.x) / unit.dx) }
            if unit.dx < -1e-6 { edge = min(edge, (mouthBounds.minX - p.x) / unit.dx) }
            if unit.dy > 1e-6 { edge = min(edge, (mouthBounds.maxY - p.y) / unit.dy) }
            if unit.dy < -1e-6 { edge = min(edge, (mouthBounds.minY - p.y) / unit.dy) }
            guard level else { continue }
            if wantEdge, edge.isFinite, edge > 1 {
                let dest = p + unit * (edge - 1)
                let seen = p.distance(to: dest)
                if seen <= tuning.carryEdgeReach, seen >= tuning.carrySeen, b.contains(dest), seen < nearest?.seen ?? .infinity {
                    nearest = (dest, seen)
                }
            }
            length = min(length, edge - 1)
            guard !wide else { continue }
            let dest = p + unit * length
            let landing = CGPoint(x: dest.x, y: dest.y - drop)
            if middle == nil, b.contains(dest), b.contains(landing), p.distance(to: dest) >= tuning.carrySeen { middle = dest }
        }
        if let e = nearest { return (e.dest, true) }
        return middle.map { ($0, false) }
    }

    /// チョンの代わりにくわえるか。返り値＝置く所（くわえない時は nil）。
    /// 奥を向いてくわえない（口先が頭の陰）・持ち上げた口先が画面の外・置く所が決まらなければくわえない。
    private mutating func wantsCarry(now: Double, pointer: CGPoint) -> (dest: CGPoint, toEdge: Bool)? {
        guard tuning.carries, !firstTap, pose.pawExtension <= 0, now - lastCarry > tuning.carryRest else { return nil }
        let h = carryHeading(to: pointer)
        let lifted = pointer + (mouth(h) - mouth(h, pick: 1))
        guard sin(h) <= sin(tuning.maxUpTilt), carryBounds.contains(pointer), carryBounds.contains(lifted) else { return nil }
        guard Double.random(in: 0..<1, using: &rng) < tuning.carryChance else { return nil }
        return carryDestination(from: lifted, heading: h)
    }

    private mutating func startCarry(_ now: Double, dest: CGPoint, toEdge: Bool) {
        tap = nil
        lastCarry = now
        var c = Carry()
        c.dest = dest
        c.toEdge = toEdge
        c.until = now + 2
        c.trot = tuning.carryTrots && Double.random(in: 0..<1, using: &rng) < tuning.carryTrotChance
        carry = c
        enter(.carry, now)
        setAction(.stalk)
    }

    /// 拾う形（0＝頭を上げた形・1＝体ごと沈めて口先を床へ）：lower 秒で沈み、hold 秒そのまま、raise 秒で起きる。
    private func pickShape(_ e: Double) -> CGFloat {
        let lower = tuning.carryLower, hold = tuning.carryBite, raise = tuning.carryRaise
        func ease(_ x: Double) -> CGFloat { let x = min(max(x, 0), 1); return CGFloat(x * x * (3 - 2 * x)) }
        if e < lower { return ease(e / lower) }
        if e < lower + hold { return 1 }
        return 1 - ease((e - lower - hold) / raise)
    }

    /// 運ぶ速さ（速足の回は小走りの速さ）。
    private func carrySpeed(_ c: Carry) -> CGFloat { c.trot ? tuning.carryTrotSpeed : tuning.carrySpeed }

    /// くわえて速足（小走り）で運んでいる最中か（friend：見ている方が速足でついてくる）。
    public var carryTrotting: Bool { carryWalking && carry?.trot == true }

    /// くわえたまま歩いて（小走りで）運んでいる最中か（friend：見ている方は横に並ばずに後ろをついて行く）。
    /// friend：カーソルが気づくほど動いた（`share.calm` で追わずにいる間に、まとめる役が見る）。
    public var stirred: Bool { motionEnergy > tuning.noticeEnergy }
    /// friend：じゃれあいを始めてよい（散歩・休んでいる間＝寝に行く・寝る前のふみふみ・寝る向きへ回る・寝ている間でない）。
    public var freeToPlay: Bool {
        mode == .wander && !headingToBed && kneadUntil == nil && bedTurn == nil && pose.action.posture != .lying && share.tuneAt == nil
            && !stretchPending && stretchStart == nil
    }
    /// 眠くなって寝に行く時刻＝カーソルが最後に動いてから・自分で起きてから、どちらか遅い方から sleepAfter。
    public var drowsyAt: Double { max(lastUserMove, wokeAt) + tuning.sleepAfter }
    /// 自分で起きた後の伸びの途中（立ち上がるのを待つ間も）。
    public var stretching: Bool { stretchPending || stretchStart != nil }
    public var carryWalking: Bool { mode == .carry && carry?.phase == .walk }
    /// friend：散歩で歩いている最中か（行き先がある＝休んでいない）。弟は兄が歩く間は後をついて歩き、休んだらそばで休む。
    public var strolling: Bool { mode == .wander && wanderTarget != nil }
    /// friend：散歩で向かっている所（着いたらそこで休む・寝に行く間は nil）。まとめる役が、兄が座る前にそのひと休みのことを決める。
    public var strollGoal: CGPoint? { mode == .wander && !headingToBed ? wanderTarget : nil }
    /// friend：寝に行く途中（寝る所へ歩く・寝る前のふみふみ・寝る向きへ回る）。
    public var bedBound: Bool { mode == .wander && (headingToBed || kneadUntil != nil || bedTurn != nil) }
    /// friend：寝ている（起こされて起き上がるのを待つ間は除く）。
    public var asleep: Bool { mode == .sleep && wakeAt == nil }

    /// 口先のずれ（形が切り替わった時の分・0.25 秒で 0 へ）。
    private func carryShift(_ c: Carry, _ now: Double) -> CGVector {
        c.shift * CGFloat(max(0, 1 - (now - c.shiftAt) / 0.25))
    }

    /// カーソルを口先へ（運んだ道のりを数える）。
    private func carryWarp(_ c: inout Carry) -> CGPoint {
        let p = pose.position + pose.pawTip
        if let last = c.last { c.path += last.distance(to: p) }
        c.last = p
        return p
    }

    /// くわえて運ぶ。返り値＝カーソルの移動先（くわえている間は口先の所・置く時は口先の下の床へ落ちる所）と、
    /// 口先から離れて落ちている間か（rolling＝検算はこの間を数えない）。
    private mutating func carryStep(now: Double, dt: Double, pointer: CGPoint) -> (CGPoint?, Bool) {
        guard mayTouch, var c = carry else {
            carry = nil
            enter(.chase, now)
            return (nil, false)
        }
        defer { if carry != nil { carry = c } }
        pose.lookAt = pointer
        switch c.phase {
        case .aim:
            // その場で足を踏み替えて、下ろした口先がカーソルに来る向きへ → 向いたまま前へ・後ろへ歩いて、下ろした口先をカーソルの上へ。
            pose.pawExtension = max(0, pose.pawExtension - CGFloat(dt) * retractRate)
            let h = carryHeading(to: pointer)
            if now >= c.until {
                // 合わせきれない（画面の端など）＝今回はくわえない。
                carry = nil
                enter(.pushAway, now)
                return (nil, false)
            }
            if !turnInPlace(to: h, dt: dt) {
                setAction(.stalk)
                return (nil, false)
            }
            if pose.pawExtension <= 0, moveToward(pointer - mouth(h, pick: 1), speed: tuning.stalkSpeed, dt: dt, faceMovement: false) {
                c.phase = .pick
                c.start = now
                setAction(.carryPick)
            } else {
                setAction(.stalk)
            }
            return (nil, false)
        case .pick:
            // 頭を下ろしてくわえ（カーソルはまだ動かさない）、持ち上げる（カーソルは口先と一緒に上へ）。
            setAction(.carryPick)
            let e = now - c.start
            let u = pickShape(e)
            pose.pawExtension = u
            pose.pawTip = mouth(pose.heading, pick: u)
            if e >= tuning.carryLower + tuning.carryBite + tuning.carryRaise {
                // 歩き出す（口先は歩きの形へ＝ずれは少しずつ）。
                c.phase = .walk
                // （着けない時の打ち切り＝運ぶ距離に合わせて）
                c.until = now + 3 + 2.5 * Double(c.dest.distance(to: pose.position + pose.pawTip) / carrySpeed(c))
                c.shift = mouth(pose.heading, pick: 0) - mouth(pose.heading)
                c.shiftAt = now
                pose.pawExtension = 0
                setAction(c.trot ? .carryTrot : .carry)
                pose.pawTip = mouth(pose.heading) + carryShift(c, now)
            }
            return (e >= tuning.carryLower + tuning.carryBite ? carryWarp(&c) : nil, false)
        case .walk:
            // くわえたまま、放す所へふつうに歩く（速足の回は小走り）（向きは少しずつ変える＝曲がって行く）。カーソルは毎 tick「今の位置＋口先」。
            let walking: CatAction = c.trot ? .carryTrot : .carry
            setAction(walking)
            pose.pawExtension = 0
            let phase = pose.gaitPhase, before = pose.position
            // 体は放す所の真下の床へ向かって歩く（口先はその手前の線の上を先に来る）。
            // ⚠️「放す所 − 今の向きの口先」を狙うと、向きが変わるたびに狙う所が横へずれ、向きがジグザグに揺れた
            // ＝口先と首が左右にカクッカクッと振れた。
            let floorUnder = CGPoint(x: c.dest.x, y: c.dest.y - tuning.carryTip.up)
            let arrived = moveToward(floorUnder, speed: carrySpeed(c), dt: dt, brake: false, turnRate: tuning.carryTurnRate)
            // （moveToward は速さで選んだ足の運び（歩き・速足）の歩幅で足を回す＝くわえて歩く・小走りの歩幅に直す）
            let used = gait == .trot ? tuning.trotStride : tuning.walkStride
            pose.gaitPhase = phase + (pose.gaitPhase - phase) * Double(used / (c.trot ? tuning.carryTrotStride : tuning.carryStride))
            setAction(walking)
            pose.pawTip = mouth(pose.heading) + carryShift(c, now)
            let prev = c.last
            let warp = carryWarp(&c)
            if let prev, dt > 0 {
                let v = CGVector(dx: (warp.x - prev.x) / CGFloat(dt), dy: (warp.y - prev.y) / CGFloat(dt))
                c.vel = v * min(1, carrySpeed(c) * 1.5 / max(v.length, 0.001))
            }
            // 放す：口先が放す所に来た・着いた・放す所のそばで足踏みして向き直り始めた（放す所は口先の所＝向きと一緒に回る）・
            // 道のりの上限（落ちる分・跳ねる分・勢いで流れる分と、次の1歩・切り捨ての分を残して）・着けない。止まらずに、歩いたまま放す。
            let left = warp.distance(to: c.dest)
            let stamping = pose.position == before && left < 60
            // （弧の途中で放す所の脇を通り過ぎた＝いちばん近づいた所から離れ始めたら、そこで放す）
            let passed = c.closest < 40 && left > c.closest + 1
            c.closest = min(c.closest, left)
            let down = tuning.carryTip.up + 2 * tuning.carryBounce + carrySpeed(c) * 1.5 * CGFloat(tuning.carryFall) * tuning.carryDrift
            if arrived || left <= tuning.carryRelease || stamping || passed || c.path + down + tuning.warpStep >= tuning.carryLimit || now >= c.until {
                c.phase = .drop
                c.start = now
                c.fallFrom = warp
                c.coastSpeed = stamping ? 0 : speed
            }
            return (warp, false)
        case .drop:
            // 口を放す＝カーソルは歩いていた勢いを少し持ったまま、口先の下の床へぽとりと落ちる（少し跳ねる）。
            // 猫は止まらずに歩き続けて、だんだん止まる（端では着いて止まりながら・途中では数歩）。それから、またチョンチョン。
            pose.pawExtension = 0
            let e = now - c.start
            let coast = c.toEdge ? tuning.carryCoastEdge : tuning.carryCoastDrop
            let v = c.coastSpeed * CGFloat(max(0, 1 - e / coast))
            if v > 3 {
                let ahead = pose.position + CGVector(dx: cos(pose.heading), dy: sin(pose.heading)) * 200
                _ = moveToward(ahead, speed: v, dt: dt, brake: false)
                setAction(gait)
            } else {
                setAction(shownPaw)
            }
            pose.pawTip = mouth(pose.heading)
            let from = c.fallFrom ?? c.last ?? pose.position + pose.pawTip
            c.fallFrom = from
            let fall = tuning.carryFall, bounce = tuning.carryBounceTime
            if e >= fall + bounce + tuning.carryAfter, v <= 3 {
                carry = nil
                following = false
                stepping = false
                nextTapAt = now + Double.random(in: tuning.tapGap, using: &rng)
                followAt = now + 0.3
                enter(.pushAway, now)
                return (nil, false)
            }
            // 落ちる所＝放した所から、勢いで少し流れて、口先の下の床（画面の内側）。
            let drift = c.vel * (CGFloat(fall) * tuning.carryDrift)
            let s = pushScreen.insetBy(dx: 1, dy: 1)
            let floor = CGPoint(x: min(max(from.x + drift.dx, s.minX), s.maxX),
                                y: max(from.y + drift.dy - tuning.carryTip.up, s.minY))
            // 落ちる（横へは同じ速さで流れ・下へはだんだん速く）→ 床で小さく跳ねる → 止まる。
            var target = floor
            if e < fall {
                let u = CGFloat(e / fall), h = tuning.carryTip.up
                target = CGPoint(x: from.x + (floor.x - from.x) * u, y: from.y + (floor.y + h - from.y) * u - h * u * u)
            } else if e < fall + bounce {
                target.y = floor.y + tuning.carryBounce * sin(.pi * CGFloat((e - fall) / bounce))
            }
            let last = c.last ?? from
            guard last.distance(to: target) > 0.01 else { return (nil, false) }
            // （1 tick に動かす量は warpStep まで・今のカーソルの所から測る＝整数に切り捨てられた分も込み）
            let d = pointer.distance(to: target)
            let k = d > tuning.warpStep ? tuning.warpStep / d : 1
            let p = CGPoint(x: pointer.x + (target.x - pointer.x) * k, y: pointer.y + (target.y - pointer.y) * k)
            c.path += last.distance(to: p)
            c.last = p
            return (p, true)
        }
    }

    /// いま見せている前足の動き（右・左 × つま先・横払い）。
    private var shownPaw: CatAction {
        shownSwipe ? (shownLeft ? .swipeLeft : .swipe) : (shownLeft ? .pawLeft : .paw)
    }

    /// カーソルが、立ち位置を変えずに前足（left）で触れる所にあるか（here＝猫から見て床の上の前・右）。
    /// （heading＝猫の向き。手前を向いているほど、前の距離は frontLoss だけ遠くにあるものとして見る）
    private func canTap(_ here: (forward: CGFloat, right: CGFloat), left: Bool, heading h: CGFloat) -> Bool {
        let r = left ? -here.right : here.right
        let f = here.forward + frontLoss(h)
        // （触れてすぐ動かす 1 tick 分、前足で追える範囲より内側で）
        return tuning.tapZone.contains(f) && r >= 2 - crossLimit(f + tuning.warpStep)
            && r <= tuning.pawWide
    }

    /// 向き h の時に、前足で追える前の端・構える所・その場で叩く範囲が手前へ縮む分（手前を向いているほど大きい・奥向き・横向きは 0）。
    private func frontLoss(_ h: CGFloat) -> CGFloat {
        tuning.pawFollowDown * max(0, -sin(floorYaw(screenHeading: h, tilt: tuning.floorTilt)))
    }

    /// 前足を床の上で前へ f 伸ばした時に、体の真ん中を越えて反対側へ届く距離（遠くへ伸ばすほど届かない）。
    /// 負＝真ん中まで届かない（子猫の前足は、前へ伸ばしきる所では体の真ん中の手前までしか寄せられない＝3D で測った）。
    private func crossLimit(_ f: CGFloat) -> CGFloat {
        tuning.pawCross * min(1, max(-1, (tuning.pawFollow - 4 - f) / 4))
    }

    /// 次に叩く所へ移る。⚠️ 向きを変えずに横へ動かない（足は前へ歩く形しか無い＝滑って・浮いて見える）。
    /// ① その場で足を踏み替えて向き直り、カーソルが使う前足の前（tapLane）に来るようにする
    /// ② 向いている方へ歩いて詰める（近すぎれば、カーソルを見たまま後ずさる）
    /// ③ 向き直るだけでは届かない時（奥を向きすぎる・端の向きから外れすぎる）は、立つ所まで歩いてから向き直る
    private mutating func follow(dt: Double, pointer: CGPoint) {
        pose.pawExtension = max(0, pose.pawExtension - CGFloat(dt) * retractRate)
        var lane = tapLeft ? -tuning.tapLane : tuning.tapLane
        if stepping {
            let contact = pointer - reach(pushHeading, tuning.tapReach - frontLoss(pushHeading))
                - floorOffset(screenHeading: pushHeading, forward: 0, right: lane, tilt: tuning.floorTilt)
            // 立つ所がすぐ後ろなら、向きを変えずに後ずさる（振り返って数歩歩き、また向き直ると、その場でくるっと回って見えた。
            // 見下ろしを浅くした（floorTilt 0.4）ら、ここへ入る回が増えて「止めてからチョン」が 0.9 秒延びた）
            let back = floorDistance(pose.position, contact) <= 45
                && abs(angleDifference(heading(from: pose.position, to: contact), pose.heading)) > 2.2
            if moveToward(contact, speed: tuning.stalkSpeed, dt: dt, faceMovement: !back) { stepping = false }
            setAction(.stalk)
            return
        }
        pushHeading = aimHeading(at: pointer, lane: lane)
        let tilt = tuning.floorTilt
        // 次の前足の前へカーソルを置く向きが取れない（奥を向きすぎる・端の向きから外れすぎる）なら、同じ前足でもう一度
        // （反対側の前足の前なら向き直るだけで合う時）。⚠️ 取れない向きのまま立つ所まで歩くと、数 pt 先へ弧で歩いて
        // お尻をカーソルへ向け、0.2 秒でまた向き直っていた。
        let toPointer = CGVector(dx: pointer.x - pose.position.x, dy: pointer.y - pose.position.y)
        if abs(floorFrame(toPointer, heading: pushHeading).right - lane) > 4 {
            let other = aimHeading(at: pointer, lane: -lane)
            if abs(floorFrame(toPointer, heading: other).right + lane) <= 4 {
                tapLeft.toggle()
                lane = -lane
                pushHeading = other
            }
        }
        let off = abs(angleDifference(floorYaw(screenHeading: pushHeading, tilt: tilt), floorYaw(screenHeading: pose.heading, tilt: tilt)))
        if !turnInPlace(to: pushHeading, dt: dt) {
            // 少し向きを直すだけなら、構えたまま。大きく回る時は足を踏み替える。
            if off > 0.25 || pose.action == .stalk { setAction(.stalk) }
            return
        }
        let g = floorFrame(CGVector(dx: pointer.x - pose.position.x, dy: pointer.y - pose.position.y), heading: pushHeading)
        if abs(g.right - lane) > 4 {
            if tuning.tapZone.contains(g.forward + frontLoss(pushHeading)),
               canTap(g, left: tapLeft, heading: pushHeading) || canTap(g, left: !tapLeft, heading: pushHeading) {
                following = false
            } else {
                stepping = true
                setAction(.stalk)
            }
            return
        }
        let ahead = g.forward - (tuning.tapReach - frontLoss(pushHeading))
        if abs(ahead) > 2 {
            let target = pose.position + floorOffset(screenHeading: pushHeading, forward: ahead, right: 0, tilt: tilt)
            _ = moveToward(target, speed: ahead > 22 ? tuning.followSpeed : tuning.stalkSpeed, dt: dt, faceMovement: false)
            setAction(.stalk)
        } else {
            following = false
        }
    }

    /// その場で、足を踏み替えながら向き h へ少しずつ回る。向き終わったら true。
    private mutating func turnInPlace(to h: CGFloat, dt: Double) -> Bool {
        // 座った・寝た所からは、起き上がってから向き直る（起き上がる途中で回すと、丸まった体が台の上で回って鼻先が1コマ 20pt 跳んだ）。
        if (lastTime ?? 0) < riseUntil || pose.action.posture != .up { return false }
        let tilt = tuning.floorTilt
        let yaw = floorYaw(screenHeading: pose.heading, tilt: tilt)
        let off = angleDifference(floorYaw(screenHeading: h, tilt: tilt), yaw)
        if abs(off) < 0.03 {
            pose.heading = h
            if CatAction.gaits.contains(pose.action) { pivotRest = (pose.gaitPhase / .pi).rounded(.up) * .pi }
            return true
        }
        pivotRest = nil
        let turn = min(abs(off), tuning.pivotTurnRate * CGFloat(dt)) * (off > 0 ? 1 : -1)
        let next = yaw + turn
        pose.heading = atan2(sin(next) * tilt, cos(next))
        pose.gaitPhase += Double(abs(turn) / tuning.pivotCycle) * 2 * .pi
        return false
    }

    /// 向き直りの後の足踏み（pivotRest まで・向き直る時と同じ足の速さ）。まだ足踏みしているなら true。
    private mutating func stepOut(_ dt: Double) -> Bool {
        guard let rest = pivotRest, CatAction.gaits.contains(pose.action), pose.gaitPhase < rest - 1e-9 else {
            pivotRest = nil
            return false
        }
        // （着いた tick は、カーソルへ向き直る足踏み・歩いて着いた分がもう入っている＝重ねると足が 2 倍の速さで回った）
        let room = Double(tuning.pivotTurnRate / tuning.pivotCycle) * 2 * .pi * dt - abs(pose.gaitPhase - tickPhase)
        pose.gaitPhase = min(rest, pose.gaitPhase + max(0, room))
        return true
    }

    /// チョンの出し方を1つ選んで、前足を持ち上げ始める。
    private mutating func startTap(_ now: Double, passTo: CGPoint? = nil) {
        if let to = passTo {
            // friend：譲る＝もう1匹の方へ、払って（つま先の猫はつついて）渡す。続けて叩かない。
            let swipe = tuning.swipes
            let raised = now + (swipe ? 0.12 : 0.1)
            var t = Tap(kind: .dab, begin: now, from: pose.pawExtension, hover: swipe ? tuning.swipeHover : 0.5,
                        raised: raised, strike: raised + 0.05, hit: raised + 0.05 + (swipe ? 0.07 : 0.05))
            t.swipe = swipe
            t.passTo = to
            tap = t
            shownLeft = tapLeft
            shownSwipe = swipe
            pass = .rolling
            return
        }
        var kind = Tap.Kind.dab
        if !firstTap {
            let roll = Double.random(in: 0..<1, using: &rng)
            if roll < tuning.swatChance {
                kind = .swat
            } else if roll < tuning.swatChance + tuning.pressChance {
                kind = .press
            } else if roll < tuning.swatChance + tuning.pressChance + tuning.shyChance, !lastShy {
                kind = .shy
            }
        }
        // 肉球の横払い（子猫）＝ちょん・ぺしっを横から払う。前足を下ろしきる前に始める時は、見せている動きのまま（つま先⇄横払いで跳ばない）。
        var swipe = false
        if tuning.swipes {
            if pose.pawExtension > 0 {
                swipe = shownSwipe
                if swipe, kind == .press || kind == .shy { kind = .dab }
            } else if kind == .dab || kind == .swat {
                swipe = firstTap || Double.random(in: 0..<1, using: &rng) >= tuning.toeTapChance
            }
        }
        let from = pose.pawExtension
        var t: Tap
        switch kind {
        case .dab where swipe:
            // 外へ振りかぶって、横から払う。
            let raised = now + 0.12
            let strike = raised + (firstTap ? 0 : Double.random(in: 0...0.08, using: &rng))
            t = Tap(kind: kind, begin: now, from: from, hover: tuning.swipeHover, raised: raised, strike: strike, hit: strike + 0.07)
            if !firstTap, Double.random(in: 0..<1, using: &rng) < tuning.doubleChance {
                t.again = Double.random(in: 0..<1, using: &rng) < 0.3 ? 2 : 1
            }
        case .swat where swipe:
            // 大きく振りかぶって狙いを付け、一気に払い飛ばす。
            let raised = now + 0.16
            let strike = raised + Double.random(in: 0.18...0.42, using: &rng)
            t = Tap(kind: kind, begin: now, from: from, hover: tuning.swipeHover, raised: raised, strike: strike, hit: strike + 0.06)
        case .dab:
            // さっと持ち上げて、ちょん。
            let raised = now + 0.1
            let strike = raised + (firstTap ? 0 : Double.random(in: 0...0.08, using: &rng))
            t = Tap(kind: kind, begin: now, from: from, hover: 0.5, raised: raised, strike: strike, hit: strike + 0.05)
            if !firstTap, Double.random(in: 0..<1, using: &rng) < tuning.doubleChance {
                t.again = Double.random(in: 0..<1, using: &rng) < 0.3 ? 2 : 1
            }
        case .swat:
            // 前足を引いて高く構え、狙いを付けてから、一気に振り下ろす。
            let raised = now + 0.16
            let strike = raised + Double.random(in: 0.18...0.42, using: &rng)
            t = Tap(kind: kind, begin: now, from: from, hover: 0.3, raised: raised, strike: strike, hit: strike + 0.05)
        case .press:
            // そっと乗せて、じっと見る。
            let raised = now + 0.14
            t = Tap(kind: kind, begin: now, from: from, hover: 0.5, raised: raised, strike: raised, hit: raised + 0.14,
                    hold: Double.random(in: 0.5...1.1, using: &rng))
        case .shy:
            // そろそろと手を伸ばして、カーソルのすぐ上で止まる。
            let raised = now + Double.random(in: 0.35...0.6, using: &rng)
            let strike = raised + Double.random(in: 0.15...0.4, using: &rng)
            t = Tap(kind: kind, begin: now, from: from, hover: 0.8, raised: raised, strike: strike, hit: strike)
        }
        t.swipe = swipe
        tap = t
        shownLeft = tapLeft
        shownSwipe = swipe
    }

    private mutating func tapStep(_ tapNow: Tap, edge: Edge, now: Double, pointer: CGPoint) -> (CGPoint?, Bool) {
        var t = tapNow
        setAction(shownPaw)
        pose.pawTip = CGVector(dx: pointer.x - pose.position.x, dy: pointer.y - pose.position.y)
        if now < t.hit {
            if now < t.raised {
                let u = CGFloat(smoothstep((now - t.begin) / (t.raised - t.begin)))
                pose.pawExtension = t.from + (t.hover - t.from) * u
            } else if now < t.strike {
                pose.pawExtension = t.hover
            } else {
                let u = CGFloat((now - t.strike) / (t.hit - t.strike))
                pose.pawExtension = t.hover + (1 - t.hover) * u * u
            }
            return (nil, false)
        }
        if t.kind == .shy {
            // 触れずに、さっと引っ込める。
            endTap(now, after: t)
            return (nil, false)
        }
        pose.pawExtension = 1
        if t.path == nil {
            if let to = t.passTo {
                // 渡す：出だしが速く、相手の前足の手前で止まる（まっすぐ＝相手の前で横へそれない）。
                let amount = pointer.distance(to: to)
                t.path = Stroke(from: pointer, to: to, bend: 0, start: now, duration: 0.15 + Double(amount) * 0.004)
            } else {
                t.path = makeStroke(t.kind, swipe: t.swipe, from: pointer, edge: edge, start: now + t.hold)
            }
            tap = t
        }
        guard let s = t.path, now >= s.start else { return (nil, false) } // おさえている間
        // 滑る物のように、出だしが速く、だんだん遅くなって止まる。
        let p = min(1, (now - s.start) / s.duration)
        var point = s.point(at: CGFloat(1 - (1 - p) * (1 - p)))
        // 1 tick に動かす量の上限。前の位置は OS が整数に切り捨てている（最大 √2 pt ずれる）ので、その分を引いておく。
        let limit = tuning.warpStep - 1.5
        let d = pointer.distance(to: point)
        if d > limit { point = pointer.lerp(to: point, limit / d) }
        // 前足は届く所までカーソルを追い、その先はカーソルだけが滑っていく。
        let (tip, away) = pawTip(toward: point, left: shownLeft)
        pose.pawTip = tip
        if p >= 1 && d <= limit {
            if t.again > 0, !away, remainingToEdge(point, edge) > 1 {
                // 同じ前足を構えに戻して、続けてもう1回（横払いは振りかぶり直して、もう一度払う）。
                let raised = now + 0.09
                let strike = raised + Double.random(in: 0.02...0.1, using: &rng)
                tap = Tap(kind: .dab, begin: now, from: 1, hover: t.swipe ? tuning.swipeHover : 0.55, raised: raised, strike: strike,
                          hit: strike + (t.swipe ? 0.07 : 0.05), again: t.again - 1, swipe: t.swipe)
            } else {
                endTap(now, after: t)
            }
        }
        return (point, away)
    }

    private mutating func endTap(_ now: Double, after t: Tap) {
        tap = nil
        if t.passTo != nil { pass = .done }
        firstTap = false
        lastShy = t.kind == .shy
        retractRate = t.kind == .shy ? 14 : 8
        // ふだんは左右交互、ときどき同じ前足が続く。
        if Double.random(in: 0..<1, using: &rng) >= tuning.samePawChance { tapLeft.toggle() }
        if t.kind == .shy {
            nextTapAt = now + Double.random(in: 0.3...0.6, using: &rng)
        } else if Double.random(in: 0..<1, using: &rng) < tuning.pauseChance {
            nextTapAt = now + Double.random(in: tuning.tapPause, using: &rng)
        } else {
            nextTapAt = now + Double.random(in: tuning.tapGap, using: &rng)
        }
        // 弾いたカーソルは、少し見送ってから追う。
        followAt = now + (t.kind == .swat ? Double.random(in: 0.25...0.5, using: &rng) : Double.random(in: 0.08...0.2, using: &rng))
    }

    /// point にあるカーソルへ前足（left）を伸ばした時の、前足の先（足元からの画面上の差）。
    /// 届く範囲の外なら、いちばん近い届く所と true（＝カーソルは前足を離れている）。
    private func pawTip(toward point: CGPoint, left: Bool) -> (CGVector, Bool) {
        let v = CGVector(dx: point.x - pose.position.x, dy: point.y - pose.position.y)
        let g = floorFrame(v, heading: pose.heading)
        let side: CGFloat = left ? -1 : 1
        let loss = frontLoss(pose.heading)
        // （手前の端＝その場で叩く範囲の手前の端。前足の短い猫はもっと手前から叩く＝子猫の 22 のままだと、叩き始めに前足がカーソルから外れた）
        let f = min(max(g.forward, tuning.tapZone.lowerBound - loss), tuning.pawFollow - loss)
        // 遠くへ伸ばすほど、体の真ん中を越えて反対側へは届かなくなる。
        let cross = crossLimit(f + loss)
        let r = min(max(g.right * side, -cross), tuning.pawWide + 5) * side
        if abs(f - g.forward) < 0.75 && abs(r - g.right) < 0.75 { return (v, false) }
        return (floorOffset(screenHeading: pose.heading, forward: f, right: r, tilt: tuning.floorTilt), true)
    }

    /// 今いる所から向き直るだけで、カーソルが体の前・使う前足の側（lane）に来る向き。
    /// 奥へは maxUpTilt まで・端の向きからは pushSideAngle まで。
    private func aimHeading(at pointer: CGPoint, lane: CGFloat) -> CGFloat {
        let t = tuning.floorTilt
        let dx = pointer.x - pose.position.x, dy = (pointer.y - pose.position.y) / t
        let d = hypot(dx, dy)
        guard d > abs(lane) + 4 else { return pushHeading }
        let yaw = atan2(dy, dx) + atan2(lane, sqrt(d * d - lane * lane))
        var h = atan2(sin(yaw) * t, cos(yaw))
        if let edge = pushEdge {
            let off = angleDifference(h, edge.heading)
            h = edge.heading + min(max(off, -tuning.pushSideAngle), tuning.pushSideAngle)
        }
        if sin(h) > sin(tuning.maxUpTilt) { h = cos(h) >= 0 ? tuning.maxUpTilt : .pi - tuning.maxUpTilt }
        return h
    }

    /// friend：譲る時に、カーソルを to へ弾いて渡せるか。渡せるなら、使う前足（払う側が to の方＝右前足なら猫の左へ）と、弾いて止める所。
    /// 渡せない＝to が後ろ側（向きから passTurn より開く）・奥へ向きすぎる（maxUpTilt）・その前足が今のカーソルに届かない（pawCross）・近すぎる。
    private func passPlan(to target: CGPoint, pointer: CGPoint) -> (left: Bool, to: CGPoint)? {
        let tilt = tuning.floorTilt
        let to = pushScreen.insetBy(dx: tuning.edgeInset, dy: tuning.edgeInset).clamp(target)
        let dx = to.x - pointer.x, dy = to.y - pointer.y
        let len = hypot(dx, dy)
        guard len >= 12, dy / len <= sin(tuning.maxUpTilt) else { return nil }
        let off = angleDifference(atan2(dy / tilt, dx), floorYaw(screenHeading: pose.heading, tilt: tilt))
        guard abs(off) <= Self.passTurn else { return nil }
        // （右前足は猫の左へ払う＝床の上で向きより左回り（off > 0）の側）
        let left = off < 0
        let here = floorFrame(CGVector(dx: pointer.x - pose.position.x, dy: pointer.y - pose.position.y), heading: pose.heading)
        guard canTap(here, left: left, heading: pose.heading) else { return nil }
        return (left, to)
    }

    /// friend：今の立ち位置のまま、右・左の前足で今のカーソルを叩けるか（譲る時に、もう1匹がどちらの側へ回れば渡せるか
    /// ＝右前足は猫の左へ・左前足は右へ払う）。
    public func tapPaws(pointer: CGPoint) -> (right: Bool, left: Bool) {
        let here = floorFrame(CGVector(dx: pointer.x - pose.position.x, dy: pointer.y - pose.position.y), heading: pose.heading)
        return (canTap(here, left: false, heading: pose.heading), canTap(here, left: true, heading: pose.heading))
    }

    /// 譲る時に弾いて渡せる向きの開き（床の上・rad）＝これより後ろ側の相手には、前足で渡さない。
    private static let passTurn: CGFloat = 1.75

    private func floorDistance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(b.x - a.x, (b.y - a.y) / tuning.floorTilt)
    }

    /// 画面上の差 v を、向き h の猫から見た床の上の前・右に分ける。
    private func floorFrame(_ v: CGVector, heading h: CGFloat) -> (forward: CGFloat, right: CGFloat) {
        let yaw = floorYaw(screenHeading: h, tilt: tuning.floorTilt)
        let fx = v.dx, fy = v.dy / tuning.floorTilt
        return (fx * cos(yaw) + fy * sin(yaw), fx * sin(yaw) - fy * cos(yaw))
    }

    /// 足元から、ドリブルで右（left＝false）・左の前足が叩く所までの画面上の差。
    private func dribbleTap(_ h: CGFloat, left: Bool) -> CGVector {
        floorOffset(screenHeading: h, forward: tuning.dribbleTapForward,
                    right: left ? -tuning.dribbleTapRight : tuning.dribbleTapRight, tilt: tuning.floorTilt)
    }

    /// 右の前足がカーソルの所に着いた瞬間から、向き h のままドリブルを始める。
    private mutating func startDribble(heading h: CGFloat, pointer: CGPoint, screens: [CGRect], now: Double) {
        dribblePlanned = nil
        let screen = screenContaining(pointer, screens) ?? screens.first ?? .zero
        let direction = CGVector(dx: cos(h), dy: sin(h))
        // 1周期の床の上の距離 → 画面上の距離（奥・手前へは縮んで見える）。
        let half = tuning.dribbleStride / 2 / hypot(direction.dx, direction.dy / tuning.floorTilt)
        let tapRight = dribbleTap(h, left: false)
        var d = Dribble(origin: pointer - tapRight, direction: direction, half: half,
                        tapRight: tapRight, tapLeft: dribbleTap(h, left: true),
                        bounds: screen.insetBy(dx: tuning.edgeInset, dy: tuning.edgeInset), goal: 0, toEdge: false)
        let edge = d.distanceToEdge(from: pointer)
        let length = CGFloat.random(in: tuning.dribbleLength, using: &rng)
        d.toEdge = edge <= length * tuning.dribbleToEdge
        // 端まで転がす回は、端に着くまで（左右に振れる分、斜めだと予定の距離では端の手前に止まる）＝少し先まで走り、端に着いたら終わる。
        d.goal = d.toEdge ? edge + half : length
        dribble = d
        pose.position = d.origin
        pose.heading = h
        pose.gaitPhase = 0
        setAction(.dribble)
        pose.pawTip = tapRight
        enter(.dribble, now)
    }

    /// 走りながら両前足で交互に叩いて、カーソルを転がしていく。止まる手前で減速する。
    /// 端まで転がしたら飽きる。途中で止まったら、いつものチョンチョンへ。返り値の2つ目＝カーソルが前足から離れて転がっているか。
    private mutating func dribbleStep(now: Double, dt: Double, pointer: CGPoint) -> (CGPoint?, Bool) {
        guard mayTouch, var d = dribble else {
            dribble = nil
            enter(.chase, now)
            return (nil, false)
        }
        // 残りが dribbleBrake を切ったら、等加速度で減速（v² ∝ 残り）。止まりきる直前だけ下限の速さで寄せる。
        let left = d.goal - d.s
        let speed = left > tuning.dribbleBrake
            ? tuning.dribbleSpeed
            : max(tuning.stalkSpeed, tuning.dribbleSpeed * sqrt(left / tuning.dribbleBrake))
        let before = d.tapIndex(d.s)
        var step = min(speed * CGFloat(dt), left)
        // 1 tick のカーソル移動量の上限。前の位置は OS が整数に切り捨てている（最大 √2 pt ずれる）ので、その分を引いておく。
        let was = d.cursor(d.s), limit = tuning.warpStep - 1.5
        for _ in 0..<2 {
            let moved = was.distance(to: d.cursor(d.s + step))
            if moved <= limit { break }
            step *= limit / moved
        }
        d.s += step
        let k = d.tapIndex(d.s)
        let cursor = d.cursor(d.s)
        pose.position = d.origin + d.direction * d.s
        pose.gaitPhase = Double(d.s / d.half) * .pi
        setAction(.dribble)
        let planted = d.tapPoint(k)
        pose.pawTip = CGVector(dx: planted.x - pose.position.x, dy: planted.y - pose.position.y)
        // 見る先は、転がしている道の真ん中（叩くたびに左右へ振れるカーソルを目で追うと、頭が左右に振られて見えた）。
        pose.lookAt = pose.position + (d.tapRight + d.tapLeft) * 0.5 + d.direction * (d.half * 0.5)
        // 端まで転がす回は、端に着いたかで見る（OS の切り捨てで、予定の位置に届かないことがあるため）。
        if d.goal - d.s <= 0.5 || (d.toEdge && d.distanceToEdge(from: cursor) <= 0.5) {
            dribble = nil
            if d.toEdge || d.distanceToEdge(from: cursor) <= 0.5 {
                becomeBored(now, pointer: cursor)
            } else {
                setAction(.crouch)
                enter(.chase, now)
            }
            // 止まった tick のカーソルは、転がった先（前足の上ではない）。
            return (cursor, true)
        } else {
            dribble = d
        }
        // 叩く所が画面の外（カーソルは端で止まっている）なら、前足はカーソルの上にない。
        return (cursor, k == before || !d.bounds.contains(planted))
    }

    // MARK: - 跳びかかり

    /// spot（カーソル）へ跳びかかる。over＝勢い余って押さえ損ね、先まで跳ぶ。
    private mutating func startPounce(at spot: CGPoint, over: Bool, screens: [CGRect], _ now: Double) {
        let h = heading(from: pose.position, to: spot)
        let tilt = tuning.floorTilt
        pose.heading = h
        pounceFrom = pose.position
        pounceSpot = spot
        pounceOver = over
        pounceStill = false
        windUpFirst = false
        // 両前足がカーソルを挟む所に着く（追い越す回は、その先へ）。
        var to = spot - floorStep(screenHeading: h, length: tuning.clingReach, tilt: tilt)
        if over {
            to = to + floorStep(screenHeading: h, length: CGFloat.random(in: 30...60, using: &rng), tilt: tilt)
        }
        let screen = screenContaining(spot, screens) ?? screens.first ?? .zero
        pounceTo = screen.insetBy(dx: 30, dy: 20).clamp(to)
        pouncePlanned = false
        overshootPlanned = true
        overshootSpot = nil
        dribblePlanned = false
        setAction(.pounce)
        enter(.pounce, now)
    }

    /// 跳んでいる間（止まらない＝カーソルが逃げても気づかない）。体の進み方は 3D の pounce と合わせる
    /// （蹴る〜宙で進み、前足が着く POUNCE_LAND＝0.62 からは進まない。走ってきた勢いのまま跳ぶ＝出だしは速く、着く所で止まる）。
    private mutating func pounceStep(now: Double, pointer: CGPoint, stillFor: Double, screens: [CGRect]) {
        let u = min(1, (now - modeStart) / tuning.pounceTime)
        // 走ってきた勢いのまま跳ぶ時は出だしが速い。止まった所（足踏み）からは、沈む間は進まず、蹴り始め（0.12）から進む
        // （3D の後ろ足は 0.12〜POUNCE_OFF＝0.18 の間、床に着いたまま体が進む分だけ後ろへ流れる）。
        let k = min(1, max(0, (u - 0.12) / 0.5))
        let s = pounceStill ? CGFloat(k * k * (3 - 2 * k)) : CGFloat(1 - pow(1 - min(1, u / 0.62), 1.5))
        pose.position = CGPoint(x: pounceFrom.x + (pounceTo.x - pounceFrom.x) * s, y: pounceFrom.y + (pounceTo.y - pounceFrom.y) * s)
        pose.pawTip = CGVector(dx: pounceSpot.x - pose.position.x, dy: pounceSpot.y - pose.position.y)
        pose.lookAt = pounceSpot
        setAction(.pounce)
        guard u >= 1 else { return }
        if pounceOver {
            // 押さえ損ねて行き過ぎた＝「あれ？」と止まり、振り返ってから戻る（押す端と向きは、ここから選び直す）。
            pushEdge = nil
            enter(.chase, now)
            overshootPause = now + Double.random(in: 0.3...0.6, using: &rng)
            setAction(.crouch)
            return
        }
        if mayTouch && stillFor >= tuning.stillDelay && pointer.distance(to: pounceSpot) <= tuning.catchRadius {
            // 押さえた。少しそのまま確かめてから、起き上がってチョンチョン（動かされたら、しがみついて引きずられる）。
            startCling(now, pointer: pointer)
            pinUntil = now + Double.random(in: tuning.pinTime, using: &rng)
            return
        }
        // 跳んでいる間に逃げられた＝何もない所を押さえて、勢いのまま行き過ぎる。
        let d = floorStep(screenHeading: pose.heading, length: 1, tilt: tuning.floorTilt)
        let len = max(0.01, hypot(d.dx, d.dy))
        let screen = screenContaining(pose.position, screens) ?? screens.first ?? .zero
        miss = Miss(phase: .skid, until: 0, direction: CGVector(dx: d.dx / len, dy: d.dy / len),
                    left: CGFloat.random(in: tuning.missSkid, using: &rng) * 0.4,
                    bounds: screen.insetBy(dx: 30, dy: 10), spot: pounceSpot)
        setAction(.crouch)
        enter(.miss, now)
    }

    private mutating func startDash(at spot: CGPoint, speed: CGFloat, _ now: Double) {
        dashSpot = spot
        dashSpeed = speed
        face(toward: spot)
        enter(.dash, now)
    }

    /// 狙った場所へ減速せずに突っ込む。カーソルが逃げていても見ていない。
    /// 着いた所にカーソルが止まっていればドリブル、無ければ空振り。
    private mutating func dash(now: Double, dt: Double, pointer: CGPoint, stillFor: Double, screens: [CGRect]) {
        let grab = dribbleTap(pose.heading, left: false)
        pose.lookAt = dashSpot
        if tuning.pounces, floorDistance(pose.position, dashSpot) <= tuning.clingReach + tuning.pounceLeap {
            startPounce(at: dashSpot, over: false, screens: screens, now)
            return
        }
        let before = pose.position
        guard moveToward(dashSpot - grab, speed: dashSpeed, dt: dt, faceMovement: false, brake: false,
                         acceleration: tuning.pounceAcceleration) else {
            setAction(.run)
            return
        }
        if mayTouch && stillFor >= tuning.stillDelay && pointer.distance(to: dashSpot) <= tuning.catchRadius {
            if tuning.dribbles {
                startDribble(heading: pose.heading, pointer: pointer, screens: screens, now: now)
            } else {
                // ドリブルしない猫は、着いたらそこからふつうのチョンチョンへ。
                enter(.chase, now)
            }
            return
        }
        // 空振り。何もない所を叩いて、勢いのまま行き過ぎる。
        var dx = pose.position.x - before.x
        var dy = pose.position.y - before.y
        var len = hypot(dx, dy)
        if len < 0.01 { dx = cos(pose.heading); dy = sin(pose.heading); len = 1 }
        let screen = screenContaining(pose.position, screens) ?? screens.first ?? .zero
        miss = Miss(phase: .skid, until: 0, direction: CGVector(dx: dx / len, dy: dy / len),
                    left: CGFloat.random(in: tuning.missSkid, using: &rng),
                    bounds: screen.insetBy(dx: 30, dy: 10), spot: dashSpot)
        enter(.miss, now)
    }

    /// 空振りの後始末。行き過ぎ →「あれ？」→ キョロキョロ →（ときどき照れ隠しの毛づくろい）→ また気づく。
    /// この間はカーソルが動いても気にしない（照れているので）。
    private mutating func missStep(now: Double, dt: Double, pointer: CGPoint) {
        switch miss.phase {
        case .skid:
            let speed = max(tuning.stalkSpeed, tuning.runSpeed * sqrt(miss.left / tuning.missSkid.upperBound))
            let step = min(speed * CGFloat(dt), miss.left)
            let next = miss.bounds.clamp(pose.position + miss.direction * step)
            let moved = pose.position.distance(to: next)
            pose.position = next
            miss.left -= step
            setAction(.paw)
            pose.pawExtension = 1
            pose.pawTip = reach(pose.heading)
            pose.lookAt = pose.position + reach(pose.heading)
            // 行き過ぎきったか、画面の端で止まった。
            if miss.left <= 0.5 || moved < step * 0.5 {
                miss.phase = .blank
                miss.until = now + Double.random(in: 0.5...0.9, using: &rng)
            }
        case .blank:
            setAction(.crouch)
            pose.lookAt = pose.position + reach(pose.heading)
            if now >= miss.until {
                miss.phase = .look
                miss.until = now + Double.random(in: 0.7...1.3, using: &rng)
            }
        case .look:
            setAction(.lookAround)
            if now >= miss.until {
                if Double.random(in: 0..<1, using: &rng) < 0.6 {
                    miss.phase = .groom
                    miss.until = Double.random(in: 1.2...2.6, using: &rng)
                    // カーソルからは顔をそむけて（足を踏み替えて回ってから＝一気に向きを変えない）。
                    miss.away = pose.position.distance(to: pointer) > 4
                        ? restHeading(heading(from: pointer, to: pose.position)) : nil
                    miss.groomFrom = nil
                } else {
                    enter(.notice, now, length: Double.random(in: tuning.noticeTime, using: &rng))
                }
            }
        case .groom:
            if let away = miss.away {
                if turnInPlace(to: away, dt: dt) {
                    miss.away = nil
                } else {
                    setAction(.stalk)
                    break
                }
            }
            if miss.groomFrom == nil { miss.groomFrom = now }
            setAction(.groom)
            if now >= miss.groomFrom! + miss.until {
                enter(.notice, now, length: Double.random(in: tuning.noticeTime, using: &rng))
            }
        }
    }

    /// 触れた所からの、カーソルの道すじ。猫の向いている方へ、端の方へ少し寄せて弾く（弾いた先へ歩いて追える＝横へ弾くと、
    /// 1回ごとに立ち位置を合わせ直すことになる）。毎回すこし斜めに・強さもまちまちに（まっすぐ一方向に進まないように）。
    /// 横払い（swipe）は、払う側（右前足なら猫の左）へ swipeAngle だけ寄せて弾く＝払い抜ける前足がカーソルに付いて行く（左右交互に払うと、ジグザグに進む）。
    private mutating func makeStroke(_ kind: Tap.Kind, swipe: Bool, from pointer: CGPoint, edge: Edge, start: Double) -> Stroke {
        let tilt = tuning.floorTilt
        let yaw = floorYaw(screenHeading: pose.heading, tilt: tilt)
        let toEdge = angleDifference(edge.heading, yaw)
        // たまに大きくそれる。
        let spread: CGFloat = Double.random(in: 0..<1, using: &rng) < 0.2 ? 0.75 : 0.4
        // （横払いは払う側へ寄せる分、ばらつきは半分）
        let wobble = swipe ? spread * 0.5 : spread
        var a = yaw + min(max(toEdge, -0.6), 0.6) + CGFloat.random(in: -wobble...wobble, using: &rng)
        if swipe { a += (shownLeft ? -1 : 1) * CGFloat.random(in: tuning.swipeAngle, using: &rng) }
        // 床の上で長さ 1 の向き → 画面上（奥・手前へは縮む）。
        var dir = CGVector(dx: cos(a), dy: sin(a) * tilt)
        // 奥（画面の上）へは maxUpTilt まで＝奥を向かない猫が、前へ歩くだけで追える向きに。
        let len = hypot(dir.dx, dir.dy)
        if dir.dy / len > sin(tuning.maxUpTilt) {
            dir = CGVector(dx: (dir.dx >= 0 ? 1 : -1) * cos(tuning.maxUpTilt) * len, dy: sin(tuning.maxUpTilt) * len)
        }
        // 端から遠ざかる向きにはしない。
        let n = edge.vector
        var along = dir.dx * n.dx + dir.dy * n.dy
        if along < 0.2 {
            dir = CGVector(dx: dir.dx + n.dx * (0.2 - along), dy: dir.dy + n.dy * (0.2 - along))
            along = 0.2
        }
        let range = kind == .swat ? tuning.swatLength : (kind == .press ? tuning.pressLength : tuning.dabLength)
        let length = CGFloat.random(in: range, using: &rng)
        // 端に近ければ、端を越えない長さに縮める。
        let amount = min(length, remainingToEdge(pointer, edge) / along)
        let bounds = pushScreen.insetBy(dx: tuning.edgeInset, dy: tuning.edgeInset)
        let target = bounds.clamp(pointer + dir * amount)
        let bend = kind == .press ? 0 : amount * CGFloat.random(in: -0.2...0.2, using: &rng)
        let duration: Double
        switch kind {
        case .swat: duration = 0.2 + Double(amount) * 0.004
        case .press: duration = Double.random(in: 0.3...0.5, using: &rng)
        default: duration = 0.12 + Double(amount) * 0.004
        }
        return Stroke(from: pointer, to: target, bend: bend, start: start, duration: duration)
    }

    private mutating func becomeBored(_ now: Double, pointer: CGPoint) {
        tap = nil
        pushEdge = nil
        // 振り向かずに、その向きのまま毛づくろい・あくび・座る（くるっと180度振り向くのが変）。
        setAction([.groom, .yawn, .sit].randomElement(using: &rng)!)
        enter(.bored, now, length: Double.random(in: tuning.boredTime, using: &rng))
    }

    // MARK: - 押しやりの幾何

    /// 押しやる端と、叩く時の向きを決める。猫が今いる側からそのまま叩ける端を選ぶ（近い端を少しひいき）
    /// ＝止まったらすぐチョンチョン（必ず端の真後ろへ回り込ませると、その分だけ遅れる）。
    private mutating func choosePushEdge(pointer: CGPoint, screens: [CGRect]) {
        let screen = screenContaining(pointer, screens) ?? screens.first ?? .zero
        let approach = heading(from: pose.position, to: pointer)
        var best: (edge: Edge, heading: CGFloat, score: CGFloat)?
        for edge in Edge.allCases {
            // 今いる側から。カーソルを自分の方へ引き寄せる形になる側にいる時だけ、端の向きから pushSideAngle まで回り込む。
            let off = angleDifference(approach, edge.heading)
            var h = edge.heading + min(max(off, -tuning.pushSideAngle), tuning.pushSideAngle)
            // 下から来て奥を向きすぎるなら、横へ寝かせる（奥を向くと前足が頭の陰になる）。
            if sin(h) > sin(tuning.maxUpTilt) { h = cos(h) >= 0 ? tuning.maxUpTilt : .pi - tuning.maxUpTilt }
            // 端までの残りは床の上の距離で比べる（下の端は画面の上下＝奥行きが floorTilt 倍に縮んで見えている。
            // 画面の pt のまま比べると、見下ろしを浅くした時（0.4）に遠い下の端を選んで、押しきるまで何分もかかった）
            let remain = remainingToEdge(pointer, edge, in: screen) / (edge == .bottom ? tuning.floorTilt : 1)
            var score = abs(off) + remain / 700 + CGFloat.random(in: 0...0.5, using: &rng)
            // そこに立つと画面から出るなら、選ばない。
            let stand = pointer - reach(h, tuning.tapReach - frontLoss(h))
            if !screens.contains(where: { $0.insetBy(dx: 4, dy: 4).contains(stand) }) { score += 100 }
            if best == nil || score < best!.score { best = (edge, h, score) }
        }
        pushEdge = best!.edge
        pushHeading = best!.heading
        pushScreen = screen
    }

    /// h の向きに前足を伸ばした時の、足元から前足の先までの画面上の差（length を省けば届く距離いっぱい）。
    private func reach(_ h: CGFloat, _ length: CGFloat? = nil) -> CGVector {
        floorStep(screenHeading: h, length: length ?? tuning.pawReach, tilt: tuning.floorTilt)
    }

    private func remainingToEdge(_ p: CGPoint, _ edge: Edge) -> CGFloat {
        remainingToEdge(p, edge, in: pushScreen)
    }

    private func remainingToEdge(_ p: CGPoint, _ edge: Edge, in s: CGRect) -> CGFloat {
        let inset = tuning.edgeInset
        let r: CGFloat
        switch edge {
        case .left: r = p.x - (s.minX + inset)
        case .right: r = (s.maxX - inset) - p.x
        case .bottom: r = p.y - (s.minY + inset)
        }
        return max(0, r)
    }

    // MARK: - 移動

    /// 目標へ近づく。着いたら true。
    /// - 速さは急に変えない（走り出しは加速し、brake＝true なら着く手前で減速する）。
    /// - faceMovement＝true なら、体の向きを行きたい方へ少しずつ回しながら「向いている方へ」進む（弧を描いて曲がる）。
    ///   大きく向きが違う間は進まず、その場で足を踏み替えて向き直る。向きがほぼ合えば、まっすぐ目標へ。
    ///   false なら向きは変えずに、まっすぐ目標へ動く（着く間際の位置合わせ・突っ込み）。
    /// - 足の運び（歩き・速足・走り）は速さから決めて gait に入れる。
    /// - steer＝false なら、すぐ進む方を向いて、まっすぐ歩く（数 pt の立ち位置合わせ用）。
    private mutating func moveToward(_ target: CGPoint, speed desired: CGFloat, dt: Double, faceMovement: Bool = true,
                                     steer: Bool = true, brake: Bool = true, acceleration: CGFloat? = nil, hop: Bool = false,
                                     turnRate: CGFloat? = nil) -> Bool {
        let now = lastTime ?? 0
        // 前の tick に進んでいなければ、止まっていた所からの走り出し。
        if now - movedAt > dt * 1.5 + 0.02 { speed = 0 }
        movedAt = now
        // 座った・寝た所からは、立ち上がるまで歩き出さない。
        if now < riseUntil {
            speed = 0
            // 押さえた後に高く立ってから低い構えへ戻ると、体が上下に1回弾んで「もう一回バウンドする」に見えた。
            gait = riseLow ? .crouch : .stand
            return false
        }
        let dx = target.x - pose.position.x
        let dy = target.y - pose.position.y
        let distance = hypot(dx, dy)
        if distance <= 0.5 {
            pose.position = target
            return true
        }
        // 出したい速さ：着く手前では、止まりきれる速さまで。
        var want = desired
        if brake {
            want = min(want, sqrt(tuning.arriveSpeed * tuning.arriveSpeed + 2 * tuning.braking * distance))
        }
        let cruise = want

        // 向き（床の上の角度で回す＝画面の上下は縮んで見えているので、画面上の角度のまま回すと速さがむらになる）。
        let tilt = tuning.floorTilt
        var along = CGVector(dx: dx / distance, dy: dy / distance)
        var pivoting = false
        var pivotPhase = 0.0
        if faceMovement {
            let yaw = floorYaw(screenHeading: pose.heading, tilt: tilt)
            let toward = atan2(dy / tilt, dx)
            let off = angleDifference(toward, yaw)
            var rate = turnRate ?? (speed > tuning.runAbove ? tuning.runTurnRate : tuning.turnRate)
            // 進まずにその場で向き直る間は、足の運びが追いつく速さ（pivotTurnRate）で回る。
            if abs(off) - rate * CGFloat(dt) >= tuning.pivotAngle { rate = min(rate, tuning.pivotTurnRate) }
            // ほぼ向いたら、まっすぐ目標へ（turnRate を渡された時＝くわえて運ぶ間は、その速さの内側で＝口先が 1 tick に跳ばない）。
            if abs(off) < (turnRate == nil ? 0.15 : min(0.15, rate * CGFloat(dt))) || !steer {
                pose.heading = atan2(dy, dx)
            } else {
                let turn = min(abs(off), rate * CGFloat(dt)) * (off > 0 ? 1 : -1)
                let next = yaw + turn
                pose.heading = atan2(sin(next) * tilt, cos(next))
                let left = abs(off) - abs(turn)
                if left >= tuning.pivotAngle {
                    want = 0
                    pivoting = true
                } else {
                    want *= min(1, (tuning.pivotAngle - left) / (tuning.pivotAngle * 0.6))
                    // 曲がりきれる速さまで（速いほど大回りになる＝近い目標へ速いまま向かうと、そのまわりを回ってしまう）。
                    want = min(want, rate * distance / (2.2 * sin(min(left, .pi / 2))))
                }
                along = CGVector(dx: cos(pose.heading), dy: sin(pose.heading))
                // 進まずにその場で向き直る間は、足を踏み替えて回る（描く側は足の前後の振れを縮めて足踏みにする）。
                // 進みながら曲がる時は、進んだ分だけ足を運ぶ（回った分を足すと、着いている足が動きの上で後ろへ流れて床をこする）。
                if pivoting { pivotPhase = Double(abs(turn) / tuning.pivotCycle) * 2 * .pi }
            }
        }

        if speed < want {
            speed = min(want, speed + (acceleration ?? tuning.acceleration) * CGFloat(dt))
        } else {
            speed = max(want, speed - tuning.braking * CGFloat(dt))
        }
        // 足の運び：走り出しは出したい速さの運びで飛び出し、遅くなる時は今の速さに合わせて落とす。
        let pace = pivoting ? 0 : max(speed, cruise)
        let wasRun = gait == .run, wasTrot = gait == .trot || wasRun
        if tuning.runs, pace > tuning.runAbove * (wasRun ? 0.8 : 1) {
            gait = .run
        } else if pace > tuning.trotAbove * (wasTrot ? 0.85 : 1) {
            gait = .trot
        } else {
            gait = .walk
        }
        // ぴょんこ（向き直りの足踏みは歩きのまま＝跳ねながらその場で回らない）。
        if hop {
            if pivoting { hopEnd = nil } else { gait = .hop }
        }

        // 上下（床の奥行き）へ進む時は画面の上で遅く（depthEase）＝足が速く回りすぎない。
        let depth = hypot(along.dx, along.dy / tilt)
        let stepLength = speed * CGFloat(dt) * (tuning.depthEase > 0 ? pow(depth, -tuning.depthEase) : 1)
        // 着いた：この 1 歩で届く。弧を描いて曲がっている途中は、目標のすぐ脇（3pt）を通り過ぎる時も着いたことにする。
        let ahead = along.dx * dx + along.dy * dy
        if !pivoting, ahead > 0, distance <= max(stepLength, 0.5) || (ahead <= stepLength && distance * distance - ahead * ahead <= 9) {
            pose.position = target
            return true
        }
        pose.position.x += along.dx * stepLength
        pose.position.y += along.dy * stepLength
        // 足の回り方は床の上の距離で数える（画面の上下へ進むと、床の上では 1/floorTilt 倍進んでいる）。
        // 向きを変えずに動く時は、向いている方へ進んだ分だけ足が回る＝後ずさりは歩きの逆回し（足が床の上を滑らない）。
        let stride = gait == .hop ? tuning.hopStride
            : (gait == .run ? tuning.runStride : (gait == .trot ? tuning.trotStride : tuning.walkStride))
        var floorLength = stepLength * hypot(along.dx, along.dy / tilt)
        if !faceMovement {
            let yaw = floorYaw(screenHeading: pose.heading, tilt: tilt)
            floorLength = stepLength * (along.dx * cos(yaw) + along.dy / tilt * sin(yaw))
        }
        let reach = gait == .run && tuning.runDepthStride > 0 ? pow(depth, tuning.runDepthStride) : 1
        // （止まりながら向き直る間は、進んだ分と回った分の多い方＝足すと、足踏みが速くなりすぎた）
        let walked = Double(floorLength / (stride * reach)) * 2 * .pi
        pose.gaitPhase += walked >= 0 ? max(walked, pivotPhase) : walked - pivotPhase
        return false
    }

    /// rest＝true なら、真上（奥）は向かずに斜め後ろまで（じっとしている時）。
    private mutating func face(toward p: CGPoint, rest: Bool = false) {
        if pose.position.distance(to: p) > 4 {
            let h = heading(from: pose.position, to: p)
            pose.heading = rest ? restHeading(h) : h
        }
    }

    private func restHeading(_ h: CGFloat) -> CGFloat {
        guard sin(h) > sin(tuning.restUpTilt) else { return h }
        // 真上の近くでは、今向いている側のまま（カーソルが左右に少し揺れるたびに、斜め左・斜め右を行き来しない）。
        let right = abs(cos(h)) < 0.35 ? cos(pose.heading) >= 0 : cos(h) >= 0
        return right ? tuning.restUpTilt : .pi - tuning.restUpTilt
    }

    /// p の方へ向く。ずれが小さければそのまま合わせ、大きければその場で足を踏み替えて少しずつ回る（turnInPlace）。
    /// p が体のすぐそば（足元）にある時は回らない＝カーソルが体の上をかすめるたびに、くるっと向きを変えない。
    private mutating func turnToward(_ p: CGPoint, rest: Bool = false, dt: Double) {
        guard floorDistance(pose.position, p) > 12 else { return }
        let h = rest ? restHeading(heading(from: pose.position, to: p)) : heading(from: pose.position, to: p)
        let tilt = tuning.floorTilt
        if abs(angleDifference(floorYaw(screenHeading: h, tilt: tilt), floorYaw(screenHeading: pose.heading, tilt: tilt))) <= 0.15 {
            pose.heading = h
        } else {
            _ = turnInPlace(to: h, dt: dt)
        }
    }

    private mutating func setAction(_ a: CatAction) {
        if pose.action != a {
            // 座った・寝た所から動き出す時は、立ち上がる間を取る（ビクッと跳ねる時は別＝その場で跳ね起きる）。
            if a.posture == .up, a != .jump, pose.action.posture != .up {
                let rise = pose.action.posture == .lying ? tuning.wakeTime
                    : (pose.action.posture == .sprawl ? tuning.sprawlRiseTime : tuning.riseTime)
                riseUntil = (lastTime ?? 0) + rise
                riseLow = pose.action.posture == .sprawl
            }
            pose.action = a
            pose.actionTime = 0
        }
    }

    /// 寝る場所で向きが決まった後：ふみふみしてから、またはすぐに寝る。
    private mutating func lieDownSoon(_ now: Double) {
        if tuning.kneads, Double.random(in: 0..<1, using: &rng) < tuning.kneadBeforeSleepChance {
            kneadUntil = now + Double.random(in: tuning.kneadBeforeSleep, using: &rng)
            setAction(.knead)
        } else {
            enterSleep(now)
        }
    }

    /// 寝始める（寝姿 sleepAction は寝る場所に着いた時に決めてある）。
    private mutating func enterSleep(_ now: Double) {
        enter(.sleep, now)
        ownWakeAt = tuning.selfWake.upperBound > 0 ? now + spread(tuning.selfWake, now) : nil
    }

    /// 寝姿の背中・お尻がこちらを向かない向き（画面上の角度）。今の向きで良ければ nil。
    /// 丸まる寝姿は手前を向いて寝ると顔が前に来る（`clips.SLEEP` の spin＝体ごと回して頭を前に）＝奥を向いて寝ると背中しか見えない
    /// （寝る前のふみふみも手前向き）。
    /// 棒寝・うつ伏せ寝も奥を向くとお尻と後ろ足しか見えない（横か手前を向く）。
    /// 向き直る先は範囲の端ぴったりにしない＝端と内側の間で毎回ばらつかせる
    /// （横から着くとどちらも端に止まって、2匹とも同じ角度で寝ていた）。
    private mutating func bedHeading(_ action: CatAction, from h: CGFloat) -> CGFloat? {
        if action == .sleepFlat || action == .sleepProne {
            let limit = asin(tuning.flatBedUp)
            guard sin(h) > tuning.flatBedUp else { return nil }
            let a = CGFloat.random(in: -tuning.bedTurnSpread...limit, using: &rng)
            return cos(h) >= 0 ? a : .pi - a
        }
        let d = angleDifference(h, -.pi / 2)
        guard abs(d) > tuning.curlBedSpread else { return nil }
        let a = tuning.curlBedSpread * CGFloat.random(in: (1 - tuning.bedTurnSpread)...1, using: &rng)
        return -.pi / 2 + (d > 0 ? a : -a)
    }

    /// friend：兄のそばで寝る向き（face）を、寝姿の背中・お尻がこちらを向かない範囲に収めた向き（乱数は引かない）。今の向きのままで良ければ nil。
    private func bedFacing(_ action: CatAction, _ face: CGFloat) -> CGFloat? {
        var h = face
        if action == .sleepFlat || action == .sleepProne {
            if sin(h) > tuning.flatBedUp { h = cos(h) >= 0 ? asin(tuning.flatBedUp) : .pi - asin(tuning.flatBedUp) }
        } else {
            let d = angleDifference(h, -.pi / 2)
            h = -.pi / 2 + min(tuning.curlBedSpread, max(-tuning.curlBedSpread, d))
        }
        return abs(angleDifference(h, pose.heading)) < 0.05 ? nil : h
    }

    private mutating func enter(_ m: CatMode, _ now: Double, length: Double = 0) {
        wakeAt = nil
        chaseGoal = nil
        pose.groggy = false
        if m != .wander {
            kneadUntil = nil
            bedTurn = nil
        }
        pivotRest = nil
        if m == .chase {
            settled = false
            turning = false
            grabPlanned = nil
            chasingFar = false
            creeping = false
            hopPlanned = nil
            hopEnd = nil
        }
        if m == .notice { turning = false }
        if m != .windUp { stealing = false }
        if m != .startle && m != .hiss { teasedBy = nil }
        nudgedBy = nil
        snooze = nil
        meowing = nil
        wakingSelf = false
        stretchPending = false
        stretchStart = nil
        mode = m
        modeStart = now
        modeLength = length
    }

    private func screenContaining(_ p: CGPoint, _ screens: [CGRect]) -> CGRect? {
        screens.first { $0.contains(p) }
    }

    /// 散歩の行き先＝
    /// 画面の内側から引いた所を真ん中へ寄せ、今いる所の反対側へずらす（`wanderCross`）＝画面を横切って真ん中も通る。道は曲がる（`chooseBend`）。
    /// friend＝弟を突っ切る行き先は、弧で弟のまわりを回り込めればそのまま・回り込めなければ最大8回引き直す（2匹の時だけ乱数が増える）。
    /// ⚠️ 前は向きを回して画面の内側の縁へ押し込んでいた（`clearPath`）＝行き先が縁ちょうどになり、兄が端沿いを歩いた＝今は引き直しても行けない時だけ。
    private mutating func randomSpot(_ screens: [CGRect]) -> CGPoint {
        let current = screenContaining(pose.position, screens)
        let screen = (Double.random(in: 0..<1, using: &rng) < 0.8 ? current : nil) ?? screens.randomElement(using: &rng) ?? .zero
        let r = screen.insetBy(dx: min(90, screen.width / 3), dy: min(60, screen.height / 3))
        // （別の画面へ行く時は、その画面の真ん中寄りへ＝今いる所の反対は無い）
        let me = screen == current ? r.clamp(pose.position) : CGPoint(x: r.midX, y: r.midY)
        let k = tuning.wanderCross
        func pick() -> CGPoint {
            let u = CGPoint(x: CGFloat.random(in: r.minX...r.maxX, using: &rng), y: CGFloat.random(in: r.minY...r.maxY, using: &rng))
            return r.clamp(CGPoint(x: r.midX + (u.x - r.midX) * (1 - k) + (r.midX - me.x) * k,
                                   y: r.midY + (u.y - r.midY) * (1 - k) + (r.midY - me.y) * k))
        }
        var p = pick()
        if share.other != nil {
            for _ in 0..<8 where nearestPass(to: p) < tuning.friendGap && bendAround(to: p, screens) == nil { p = pick() }
        }
        // （向きを変えた行き先は今いる画面の内側へ＝別の画面の内側へ寄せると、また弟の横を通る）
        let here = current.map { $0.insetBy(dx: min(90, $0.width / 3), dy: min(60, $0.height / 3)) } ?? r
        let q = nearestPass(to: p) < tuning.friendGap && bendAround(to: p, screens) == nil ? clearPath(p, in: here) : p
        let spot = (q == p ? r : here).clamp(apart(q))
        chooseBend(to: spot, screens)
        return spot
    }

    /// 曲がる道を決める（向き・大きさ・弧か S 字か＝乱数）。画面からはみ出す・friend で相手のそばを通る向きなら反対へ・それでもなら半分・だめならまっすぐ。
    /// friend でまっすぐだと相手のそばを通る時は、相手のまわりを回り込む弧（`bendAround`）。
    private mutating func chooseBend(to spot: CGPoint, _ screens: [CGRect]) {
        wanderFrom = pose.position
        let length = floorDistance(pose.position, spot)
        let size = CGFloat.random(in: tuning.wanderBend, using: &rng)
        let left = Bool.random(using: &rng)
        wanderWaves = Double.random(in: 0..<1, using: &rng) < tuning.wanderWiggle ? 2 : 1
        wanderBend = 0
        if nearestPass(to: spot) < tuning.friendGap, let b = bendAround(to: spot, screens) {
            wanderWaves = 1
            wanderBend = b
            return
        }
        guard length >= tuning.wanderBendFrom else { return }
        let b = min(tan(size) * length / (.pi * wanderWaves), tuning.wanderBendMax) * (left ? 1 : -1)
        for bend in [b, -b, b / 2, -b / 2] where bendClear(to: spot, bend: bend, waves: wanderWaves, screens) {
            wanderBend = bend
            return
        }
    }

    /// friend：まっすぐだと相手のそばを通る行き先へ、相手のまわりを回り込む弧（ふくらみ・無ければ nil）。
    /// 出だしは行き先から 1 rad まで開く・ふくらみは `wanderBendMax` の 1.5 倍まで（⚠️ 上限が無いと、弟のすぐそばから遠い画面へ
    /// 出る時に 1265pt の弧になり、出だしの急な角を切って弟の上を通った）。
    private func bendAround(to spot: CGPoint, _ screens: [CGRect]) -> CGFloat? {
        let length = floorDistance(pose.position, spot)
        for a: CGFloat in [0.5, 0.75, 1] {
            let b = min(tan(a) * length / .pi, tuning.wanderBendMax * 1.5)
            for side: CGFloat in [1, -1] where bendClear(to: spot, bend: side * b, waves: 1, screens) { return side * b }
        }
        return nil
    }

    /// 曲がる道が画面の内側（端から 30/20pt）を通り、friend で相手の足元から床の上で friendGap より離れて通るか
    /// （歩く時は道の `wanderLead` 先を狙う＝出だしは今いる所からそこへまっすぐ＝その間も見る）。
    private func bendClear(to spot: CGPoint, bend: CGFloat, waves: CGFloat, _ screens: [CGRect]) -> Bool {
        let lead = tuning.wanderLead / max(floorDistance(pose.position, spot), 1)
        if lead < 1, nearestPass(to: bendPoint(from: pose.position, to: spot, bend: bend, waves: waves, at: lead)) < tuning.friendGap { return false }
        return (1...19).allSatisfy { i in
            let q = bendPoint(from: pose.position, to: spot, bend: bend, waves: waves, at: CGFloat(i) / 20)
            return screens.contains { $0.insetBy(dx: 30, dy: 20).contains(q) }
                && (share.other.map { floorDistance(q, $0) >= tuning.friendGap } ?? true)
        }
    }

    /// 曲がる道の上の点（v＝0 歩き出した所〜1 行き先・床の上で横へ bend×sin(π·山の数·v)）。
    private func bendPoint(from a: CGPoint, to b: CGPoint, bend: CGFloat, waves: CGFloat, at v: CGFloat) -> CGPoint {
        let tilt = tuning.floorTilt
        let ax = b.x - a.x, ay = (b.y - a.y) / tilt
        let l = max(hypot(ax, ay), 1e-3)
        let side = bend * sin(.pi * waves * v)
        return CGPoint(x: a.x + ax * v - ay / l * side, y: a.y + (ay * v + ax / l * side) * tilt)
    }

    /// 曲がる散歩の道で、今狙う所＝今いる所を歩き出した所→行き先の線へ落とした所から `wanderLead` 先の道の上（行き先に届いたら行き先）。
    private func wanderAim(_ target: CGPoint, _ screens: [CGRect]) -> CGPoint {
        guard wanderBend != 0, let a = wanderFrom else { return target }
        let tilt = tuning.floorTilt
        let ax = target.x - a.x, ay = (target.y - a.y) / tilt
        let l = hypot(ax, ay)
        guard l > tuning.wanderLead else { return target }
        let u = ((pose.position.x - a.x) * ax + (pose.position.y - a.y) / tilt * ay) / (l * l)
        let v = max(0, u) + tuning.wanderLead / l
        if v >= 1 { return target }
        let q = bendPoint(from: a, to: target, bend: wanderBend, waves: wanderWaves, at: v)
        return screenContaining(q, screens) != nil ? q : target
    }

    /// friend：今いる所から q へまっすぐ歩いた時に、もう1匹の足元へいちばん近づく距離（床の上・相手がいなければ無限）。
    private func nearestPass(to q: CGPoint) -> CGFloat {
        guard let o = share.other else { return .infinity }
        let tilt = tuning.floorTilt, me = pose.position
        let ax = q.x - me.x, ay = (q.y - me.y) / tilt, bx = o.x - me.x, by = (o.y - me.y) / tilt
        let u = min(1, max(0, (ax * bx + ay * by) / max(ax * ax + ay * ay, 1e-6)))
        return hypot(bx - ax * u, by - ay * u)
    }

    /// friend：今いる所から p へまっすぐ歩くと、もう1匹の足元のそば（床の上で friendGap）を通るなら、反対・横の向きへ
    /// （引き直しても通る時だけ＝乱数は引かない）。どれも通るなら p のまま。
    private func clearPath(_ p: CGPoint, in r: CGRect) -> CGPoint {
        guard share.other != nil else { return p }
        let tilt = tuning.floorTilt, me = pose.position
        let pass = nearestPass
        if pass(p) >= tuning.friendGap { return p }
        let dx = p.x - me.x, dy = (p.y - me.y) / tilt
        // （床の上で反対・左右へ回した向き・r＝今いる画面の内側）
        // その向きで r の縁に当たるなら、縁までの 7 割の所（⚠️ 長いまま縁へ押し込むと行き先が縁ちょうどになり、端沿いを歩いた）。
        func inside(_ c: CGFloat, _ s: CGFloat) -> CGPoint {
            let v = CGVector(dx: dx * c - dy * s, dy: (dx * s + dy * c) * tilt)
            var t: CGFloat = 1
            if v.dx > 0 { t = min(t, (r.maxX - me.x) / v.dx) } else if v.dx < 0 { t = min(t, (r.minX - me.x) / v.dx) }
            if v.dy > 0 { t = min(t, (r.maxY - me.y) / v.dy) } else if v.dy < 0 { t = min(t, (r.minY - me.y) / v.dy) }
            if t < 1, t > 0 { t *= 0.7 }
            return r.clamp(CGPoint(x: me.x + v.dx * max(t, 0), y: me.y + v.dy * max(t, 0)))
        }
        var best = (q: p, pass: pass(p))
        for (c, s) in [(CGFloat(-1), CGFloat(0)), (0, 1), (0, -1)] {
            let q = inside(c, s)
            if pass(q) >= tuning.friendGap { return q }
            if pass(q) > best.pass { best = (q, pass(q)) }
        }
        // 画面の隅で、どれも相手のそばを通る＝細かく回した向きのうち、相手からいちばん離れて通る向き
        // （⚠️ 元の向きのまま、隅で休んでいた弟へまっすぐ歩いて重なった＝CatSim R seed 9）。
        for k in 1..<12 {
            let a = CGFloat(k) / 12 * 2 * .pi, c = cos(a), s = sin(a)
            let q = inside(c, s)
            if pass(q) > best.pass + 1 { best = (q, pass(q)) }
        }
        return best.q
    }

    /// friend：もう1匹の足元から friendGap（床の上）より近ければ、相手から離れる向きへ押し出す（散歩の行き先・寝る所）。
    private func apart(_ p: CGPoint) -> CGPoint {
        guard let o = share.other else { return p }
        let tilt = tuning.floorTilt
        var v = CGVector(dx: p.x - o.x, dy: (p.y - o.y) / tilt)
        let d = hypot(v.dx, v.dy)
        guard d < tuning.friendGap else { return p }
        if d < 1e-3 { v = CGVector(dx: pose.position.x - o.x, dy: (pose.position.y - o.y) / tilt) }
        let l = max(hypot(v.dx, v.dy), 1e-3)
        return CGPoint(x: o.x + v.dx / l * tuning.friendGap, y: o.y + v.dy / l * tuning.friendGap * tilt)
    }

    /// friend：立つ所 p がもう1匹に近ければ、c（カーソル）を中心に同じ距離のまま、相手から離れる向きへ回す（画面の外へは回さない）。
    private func spaced(_ p: CGPoint, around c: CGPoint, screens: [CGRect]) -> CGPoint {
        guard let o = share.other else { return p }
        // （相手が向かっている所からも離す＝相手が今いる所だけ見ると、2匹ともカーソルへ寄って行く間に、着いた所で寄り集まった）
        let og = share.otherGoal ?? o
        guard floorDistance(p, o) < tuning.friendGap || floorDistance(p, og) < tuning.friendGap else { return p }
        let tilt = tuning.floorTilt
        let r = floorDistance(p, c)
        let a0 = atan2((p.y - c.y) / tilt, p.x - c.x)
        let ao = atan2((o.y - c.y) / tilt, o.x - c.x)
        let away: CGFloat = angleDifference(a0, ao) >= 0 ? 1 : -1
        // （相手を突っ切って向こう側へ行く所は選ばない＝画面の端で、離れた所が相手の向こうにしか無い時に、
        // まっすぐ歩いて相手に重なったまま止まった）
        let me = pose.position
        func crosses(_ q: CGPoint) -> Bool {
            let ax = q.x - me.x, ay = (q.y - me.y) / tilt, bx = o.x - me.x, by = (o.y - me.y) / tilt
            let u = min(1, max(0, (ax * bx + ay * by) / max(ax * ax + ay * ay, 1e-6)))
            return hypot(bx - ax * u, by - ay * u) < tuning.friendGap * 0.5
        }
        for k in 1...15 {
            for side in [away, -away] {
                let a = a0 + side * CGFloat(k) * 0.2
                let q = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r * tilt)
                if floorDistance(q, o) >= tuning.friendGap, floorDistance(q, og) >= tuning.friendGap, screenContaining(q, screens) != nil, !crosses(q) { return q }
            }
        }
        return p
    }

    /// 寝る場所＝今いる所から少し歩いた所（画面の内側）。⚠️ 前は画面の下の近い方の隅＝いつも右下で寝ていた。
    private mutating func bedSpot(_ screens: [CGRect]) -> CGPoint {
        let s = screenContaining(pose.position, screens) ?? screens.first ?? .zero
        let r = s.insetBy(dx: min(90, s.width / 3), dy: min(60, s.height / 3))
        let a = CGFloat.random(in: -.pi ... .pi, using: &rng)
        let d = CGFloat.random(in: tuning.bedWalk, using: &rng)
        return r.clamp(apart(CGPoint(x: pose.position.x + cos(a) * d, y: pose.position.y + sin(a) * d)))
    }

    private mutating func keepOnScreen(_ screens: [CGRect]) {
        guard !screens.isEmpty, screenContaining(pose.position, screens) == nil else { return }
        let nearest = screens.min { a, b in
            a.clamp(pose.position).distance(to: pose.position) < b.clamp(pose.position).distance(to: pose.position)
        }!
        // 端ぴったりまで戻す（内側へ余分に押し戻すと、画面が L 字に並んだ角で、隣の画面へ向かう猫が
        // 進んだ分を毎回取り上げられて、角から出られなくなる）。
        pose.position = nearest.clamp(pose.position)
    }

    private var frameRate: Double {
        switch mode {
        // 60fps は速く動く時だけ（30fps だと走りがカクつく）。それ以外は 30fps で足りる。
        case .startle, .dribble, .dash, .cling, .pounce, .hiss: 60
        // くわえている間だけ 60fps（30fps だと、くわえたカーソルがカクカク動く）。
        case .carry: carry.map { $0.phase != .aim } ?? false ? 60 : 30
        case .miss: miss.phase == .skid ? 60 : 30
        case .windUp: 30
        case .chase: pose.action == .run ? 60 : 30
        // 振り下ろしてカーソルを弾く間だけ 60fps（30fps だと、弾いたカーソルがカクカク動く）。構えている間は 30fps で足りる。
        case .pushAway: (tap.map { (lastTime ?? 0) >= $0.strike - 0.04 } ?? false) ? 60 : 30
        case .notice, .lookAround: 30
        // （friend の追いかけっこ・目線で見る間は 30・走っている間は 60）
        case .wander: pose.action == .run ? 60 : (wanderTarget != nil || pose.action == .knead || share.playTo != nil || share.stareAt != nil || share.pokeAt != nil || snooze != nil || stretching || (share.strollTo != nil && CatAction.gaits.contains(pose.action))
                        || (share.tuneAt != nil && pose.action != .sit) ? 30 : 12)
        case .bored: 15
        // 寝た後だけ 4fps（寝ると決めた tick はまだ歩いている＝4fps だと最後の1歩と丸まり始めが 0.25 秒ずつ跳んだ）。
        case .sleep: pose.action.posture == .lying ? 4 : 30
        }
    }
}
