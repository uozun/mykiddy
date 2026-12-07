import CoreGraphics

// 猫を何匹かまとめて動かす役（friend）。1匹（kiddy）もここを通す＝1匹の時の別の道は無い。
// 2匹の動きはここに置く＝`CatBrain.swift` には入口の小さな口（`share`・`sawWarp`・`lastUserMove`）だけ。
//
// - 止まったカーソルに触るのは1匹ずつ＝先に触り始めた方（`holder`）。もう1匹はそばで見る（カーソルが動くまで触らない）。
// - カーソルを動かすのは同じ tick に1匹だけ。動かした先は、もう1匹にも「自分が動かした」と同じに伝える（`sawWarp`）
//   ＝相手のチョンを「ユーザーが動かした」と取り違えない。
// - 重ならない＝譲る方（`FriendShare.yields`）が立つ所を相手から離す。散歩の行き先は相手のいる所を避ける。
// - 寝るまわり：眠くなるのは兄が先・兄が寝たら弟は兄の横へ行って座り、少ししてそこで寝る（ときどき、くっついて＝`bedPlan`）。
// - 2匹は兄弟（並びの 0＝兄・1＝弟）。弟が触っているのを見ている兄は、ときどきうずうず（足踏み）してから走ってきて横取りする。
//   兄が触っている所へ弟が追いついたら、ときどき譲る。替わった後、外れた方はそばで見る（カーソルが動くまで触らない）。
//   カーソルが動き出した時に、ときどき2匹並んで座って眺める。どれも決めるのはここ＝乱数もここの（1匹の時は引かない）。
// - じゃれあい（2匹とも散歩・休んでいる時）：追いかけっこ＝片方が追い、片方が逃げる・捕まえたら入れ替わる。
//   途中でカーソルが動いたら、基本は2匹ともすぐ追う（頭脳がふだんどおり気づく）・たまーに2匹そろって目線だけで見て、うずうずしてから走り出す。
// - 自由行動の間も2匹は一緒にいる：散歩の行き先は兄が決め、弟は兄の後をついて歩く・兄が休んだら弟は横に並んで休む（`strollPlan`）。
//   兄が座って休んでいる所に弟が追いついたら、ときどき兄のしっぽをチョンチョンする→兄はビクッとして、振り向いて威嚇するか走り出す（`teasePlan`）。

/// 覗けるかもしれないウィンドウ＝位置と大きさだけ（題名・中身は読まない）。
/// frame＝グローバル座標（y は上へ＝上の縁は maxY）・edges＝上の縁のうち見えている区間（x・ほかのウィンドウに隠れていない所）。
/// `CatFriends.step` に前から順に渡す（カーソルの下のいちばん前のウィンドウだけを見る）。
public struct PeekWindow: Sendable, Equatable {
    public var frame: CGRect
    public var edges: [ClosedRange<CGFloat>]
    public init(frame: CGRect, edges: [ClosedRange<CGFloat>]? = nil) {
        self.frame = frame
        self.edges = edges ?? [frame.minX...frame.maxX]
    }
}

/// ミュージックで再生中のウィンドウ＝2匹が中に並んで座るウィンドウと、揺れる速さ。
/// アプリが、ミュージックが最前面で再生中の時だけ `CatFriends.step(…, music:)` に渡す（無い時は nil＝今までどおり＝乱数は引かない）。
public struct MusicEdge: Sendable, Equatable {
    public var window: PeekWindow
    /// テンポ（拍/分）＝曲に BPM があればそれ・無ければ既定。
    public var tempo: Double
    public init(window: PeekWindow, tempo: Double = 96) {
        self.window = window
        self.tempo = tempo
    }
}

/// まとめる役から1匹の頭脳へ、毎 tick 渡すもの。既定（1匹）は今までどおり。
public struct FriendShare: Sendable {
    /// 止まったカーソルに触ってよいか（false＝もう1匹が触っている・触っていた＝そばで見る）。
    public var mayTouch = true
    /// もう1匹の足元（いない時は nil）。
    public var other: CGPoint?
    /// もう1匹がカーソルに触っている（見ている方は飽きずに見続ける）。
    public var otherTouching = false
    /// 立つ所を譲る（相手から離れた所に立つ）。
    public var yields = false
    /// もう1匹が今カーソルに触っている（＝カーソルはまだ端に着いていない）。散歩・飽きている最中でも気づいて、そばへ来て見る
    /// （相手が動かしたカーソルは「ユーザーが動かした」と取らない＝これが無いと、飽きていた方はずっと気づかなかった）。
    public var come = false
    /// 横取りに行く＝そばで見ていたら、カーソルへ向いて足踏み（うずうず）してから走って行く（相手が触り終えたら false＝やめる）。
    public var steal = false
    /// 動いているカーソルを、2匹並んで座って眺める所（その間だけ）。
    public var gazeAt: CGPoint?
    /// 小さいウィンドウの上の縁から覗く所（足元＝前足の先が縁の線に来る所・その間だけ）と、そこへ行く途中の所（ウィンドウの横を回る）・向き（手前）。
    public var peekAt: CGPoint?
    public var peekVia: CGPoint?
    public var peekFace: CGFloat = -.pi / 2
    /// ミュージックで再生中＝カーソルを気にしない（気づかない・追わない・寝ていたら起きない）。
    public var music = false
    /// ミュージックのウィンドウの中に並んで座る所（足元）と向き（手前）。2匹とも起きている時だけ。
    public var tuneAt: CGPoint?
    public var tuneFace: CGFloat = -.pi / 2
    /// もう1匹がカーソルをくわえて運んでいる間に、向かって歩く所（運ぶ猫が通った道の少し斜め後ろの、少し先＝横に並んで走らない）。顔はカーソルへ。
    public var trail: CGPoint?
    /// ついて行く速さ（画面の上・pt/秒）＝運ぶ猫の速さに、離された分を足したもの（着いて止まらずに、同じ速さで歩き続ける）。
    public var trailPace: CGFloat = 0
    /// ついて行かずに、その場で待ってカーソルを見る（運ぶ猫が止まった・追いつきすぎた・曲がって戻ってきた）。
    public var trailWait = false
    /// ついて行く間に見る所＝くわえられたカーソルの真下の床（カーソルは口の高さ＝画面の上で carryTip.up だけ上）。
    /// ⚠️ 描く側は見る先を床の点として頭を回す＝カーソルのままだと床の上で約 110pt 奥を見て、約2割の時間は運ぶ猫と反対の側を向いた。
    public var trailLook: CGPoint?
    /// もう1匹がくわえて小走り（速足）で運んでいる＝急いでついて行く（走らない猫はいちばん速い速足で）。
    public var hurry = false
    /// 譲る（触っている方へ）：次の1回のチョンで、カーソルをここ（もう1匹の前足の届く所の手前）まで弾いて渡す。
    /// 頭脳は渡せる向きか（払う側が相手の方・相手が後ろでない・奥へ向きすぎない・その前足が今のカーソルに届く）を見て、
    /// 弾き終えたら `CatBrain.pass` を `.done`、渡せなければ `.refused` にする。
    public var passTo: CGPoint?
    /// もう1匹が受け取る所で構えた＝渡してよい（それまでは、前足を下ろして待つ＝カーソルを動かして相手を歩き直させない）。
    public var passNow = false
    /// 渡される方が待つ所＝触っている方の前寄り（前足で渡せる向き）でカーソルから少し離れた所。そこへ歩いて、カーソルの方を向いて構える
    /// （転がってくるカーソルから、譲る側の立ち位置へ歩いてどかない）。
    public var receiveAt: CGPoint?
    /// 追いかけっこ：向かう所（追う方＝相手の足元・逃げる方＝相手から離れた所）と速さ（画面の上・pt/秒・止まらずに）。nil＝していない。
    public var playTo: CGPoint?
    public var playPace: CGFloat = 0
    /// 追いかけっこの間に見る所（相手の足元）。
    public var playLook: CGPoint?
    /// 追いかけっこで、その場で相手の方を向いて構えて待つ（始める前・捕まって入れ替わった直後の追う方・おしまいに息をつく間）。
    public var playWait = false
    /// 待つ間はお尻フリフリ（うずうず）で＝これから追う方。
    public var playReady = false
    /// 散歩中にカーソルが動いても追わない（目線だけで見る回の追いかけっこと、見ている間）＝まとめる役が `CatBrain.stirred` を見て stareAt に替える。
    public var calm = false
    /// 動いたカーソルを、その場で目線だけで見る（散歩中・追いかけっこの途中から）。
    public var stareAt: CGPoint?
    /// うずうず＝カーソルへ向いて足踏みしてから走り出す（stareAt の後・横取りの足踏みと同じ道）。
    public var itch = false
    /// 自由行動の間（2匹とも散歩・休んでいる）に、弟が兄について向かう所と速さ（画面の上・pt/秒）。nil＝ついて行かない（自分で散歩する）。
    /// 兄が歩いている間＝兄が通った道の少し後ろの、少し先（着かない所・止まらずに）。兄が休んでいる間＝兄のそばの休む所（着いたら strollRest で休む）。
    public var strollTo: CGPoint?
    public var strollPace: CGFloat = 0
    /// その場で待つ（兄に追いつきすぎた・兄が止まった・兄が戻ってきた）＝座って休んでいたらそのまま・立っていたら兄の方を向いて立つ。
    public var strollWait = false
    /// 待つ間の向き直りを、ずれが小さくても見る先（strollLook）へ合わせる（寝ている兄のしっぽを眺める所に着いた時＝歩いてきた向きのままだと背中が見えた）。
    public var strollSquare = false
    /// strollTo へ、向きを変えずに後ずさる（しっぽをチョンチョンした兄がビクッとした時に、兄を見たまま身を引く＝振り向いた兄と顔が重ならない所まで）。
    public var strollBack = false
    /// 兄が休んでいる＝strollTo へ歩いて行って、これで休む。
    public var strollRest: CatAction?
    /// ついて行く間に見る所（兄の足元）。
    public var strollLook: CGPoint?
    /// 弟：休んでいる兄のしっぽの先（真下の床・高さ pokeHeight pt）をチョンチョンする。strollTo（立つ所）へ strollPace で歩いて、向き直って突く。
    public var pokeAt: CGPoint?
    public var pokeHeight: CGFloat = 0
    /// 兄：しっぽをチョンチョンされた＝ビクッとして、この所（弟の足元）を見る（ビクッとした tick だけ）。
    /// 寝ている間に渡すと＝目を開けて起きる（`pokedSnooze`）。
    public var poked: CGPoint?
    /// 兄：ビクッの後に振り向いて威嚇する・振り向いて「にゃー」と鳴く（どちらも false＝散歩へ戻る＝まとめる役が追いかけっこにつなぐ）。
    public var pokedHiss = false
    public var pokedMeow = false
    /// 兄：寝ている所を突かれた（poked）＝目を開けて起きる。true＝起きた後、立って弟を少し見てから同じ所で寝直す（false＝散歩へ＝まとめる役が追いかけっこにつなぐ）。
    public var pokedSnooze = false
    /// 追う途中で、相手の足元を通る道になった＝この点（相手の横の少し先）へ止まらずに歩いて回り込む（よけ終わったら nil）。
    /// 頭脳は chase で向かう所（`CatBrain.chaseGoal`）の代わりにここへ向かうだけ。
    public var dodge: CGPoint?
    /// もう1匹が追う間に向かっている所（`CatBrain.chaseGoal`・追っていない時は nil）＝見ている方は、そこからも離れて立つ。
    public var otherGoal: CGPoint?
    /// 弟：先に寝た兄のそばで寝る＝ここへ歩いて行って（相手から離さない）、bedFace の向きで寝る（寝姿の背中をこちらへ向けない範囲に収める）。
    /// 渡された tick に寝に行く（自分の sleepAfter を待たない＝眠くなるのは兄が先・弟は兄が寝てから）。
    public var bedAt: CGPoint?
    public var bedFace: CGFloat = 0
    /// くっついて寝る回＝丸まって寝る（棒寝・うつ伏せ寝を選ばない＝手前を向いた棒寝は細く、空けた間が開いて見えた）。
    public var bedCurl = false
    /// もう1匹が寝ていて自分で起きた（30分くらい寝た・`CatBrain.wokeOnOwnAt`）＝寝ていたら自分も起きて伸びをする（2匹は一緒にいる）。
    public var rouse = false
    public init() {}
}

/// 何匹か（1〜2匹）の頭脳をまとめて回す。
public struct CatFriends: Sendable {
    public private(set) var cats: [CatBrain]
    /// 止まったカーソルに触っている猫（いない時は nil）。
    public private(set) var holder: Int?
    /// 立つ所を譲らない方（触っている猫・いなければカーソルに近い方）。
    private var leader = 0
    /// 相手が触っていた間に見ていた時刻＝カーソルが動くまで触らない（相手が飽きた後に、見ていた方が続きを始めない）。
    private var watchedAt: [Double?]
    /// 最後に誰かが触っていた時刻＝触っている猫が立ち位置を直す間など、一瞬触る状態から外れても、見ている方は見続ける。
    private var touchedAt = -Double.infinity
    /// 触り終えてから、見ている方が見続ける間（秒）。端まで押した（一仕事終えた）後は、この後に見ている方も離れる。
    private static let watchOn = 2.0
    /// 兄（2匹の時だけ・並びの先＝アプリは子猫・マンチカンの順）。
    private var elder: Int? { cats.count == 2 ? 0 : nil }
    private var rng: SplitMix64
    /// 横取り・譲るで替わった後、新しく触る猫が触る状態に入るまで holder を預かる（その間に動かされたら・打ち切りでやめる）。
    private var claim: (cat: Int, until: Double, since: Double)?
    /// 今の holder の一続き（替わるたびに作り直す）。見ている方がそばに来た時に、横取り・譲るを1回だけ決める。
    private var stint: Stint?
    private struct Stint {
        var cat: Int
        var nearSince: Double?
        /// もう決めた（替わってできた一続きは決めない＝横取りの後に譲り返さない・譲った後に横取りしない）。
        var planned: Bool
        var stealAt: Double?
        var yieldAt: Double?
    }
    /// くわえて運ぶ猫の後ろをついて行く間（運び終わったら nil）。
    private var trail: Trail?
    private struct Trail {
        /// ついて行く側（運ぶ猫から見て右＋1・左−1＝ついて行き始めた時に決めて、運び終わるまで変えない）。
        var side: CGFloat
        /// 運ぶ猫が通った道（古い順・床の上で trailCrumb ごと）と、運び始めた時の向き（道が足りない分はその向きの後ろへ延ばす）。
        var crumbs: [CGPoint]
        var startHeading: CGFloat
        /// 運ぶ猫の前の所と時刻・ならした速さ（画面の上・pt/秒）。
        var last: (at: CGPoint, time: Double)
        var pace: CGFloat = 0
        var waiting = false
    }
    /// ついて行く所＝運ぶ猫が通った道を、床の上で friendGap の trailBack 倍だけ戻った所・その横へ trailAside 倍。
    /// 向かって歩くのは、そこから道を trailLead 倍だけ先（すぐ前の点へ向かうと毎 tick 着いて、止まる⇄進むを繰り返した）。
    /// ⚠️ 前は運ぶ猫の向きにくっつけた所（後ろ 1.3 倍）＝鼻先が運ぶ猫のお尻に付くほど近く、運ぶ猫が少し向きを変えるだけで横へ跳んだ。
    private static let trailBack: CGFloat = 1.9
    private static let trailAside: CGFloat = 0.35
    private static let trailLead: CGFloat = 0.6
    private static let trailCrumb: CGFloat = 3
    /// 離された分（床の上・pt）を速さに足す割合（/秒）。
    private static let trailGain: CGFloat = 2.0
    /// 待つ⇄歩くの入れ替え（行ったり来たりしない幅を取る）：ついて行く速さがこれより遅くなったら待つ・これより速くなったら歩く（pt/秒）。
    private static let trailStop: CGFloat = 15
    private static let trailGo: CGFloat = 45
    /// 待つ：向かう所への向きがカーソルへの向きから trailTurnBack（rad）より開いていて、trailNear（床の上・pt）より近い
    /// （振り返って戻るとカーソルに背を向けて歩く）・運ぶ猫に trailBack 倍の trailClose より近い。歩き出すのは、はっきり外れてから。
    private static let trailTurnBack: CGFloat = 1.2
    private static let trailNear: CGFloat = 140
    private static let trailClose: CGFloat = 0.7
    /// 自由行動の間に、弟が兄の後をついて歩く道（兄が歩いている間だけ・休んだら nil）と、兄が休んでいる間に弟が休む所。
    /// 道の拾い方・速さ・待つかは、運ぶ猫について行く（trail）のと同じ（`trailPlan`）。
    private var stroll: Trail?
    /// rest＝弟の休み方（着いて settleAt を過ぎてから決める）・changeAt＝次に休み方を変える時刻・linger＝兄が歩き出しても休んだままでいる時刻まで。
    private var lounge: (spot: CGPoint, rest: CatAction?, elderAt: CGPoint, settleAt: Double?, changeAt: Double)?
    private var linger: Double?
    /// 兄の通った道を friendGap のこの倍だけ戻った所・横へこの倍（運ぶ猫の時より近く＝口にカーソルが無いのでぶつからない）。
    private static let strollBack: CGFloat = 1.5
    private static let strollAside: CGFloat = 0.25
    /// 休む所＝兄から friendGap のこの倍（床の上）・兄がこれより動いたら決め直す（床の上・pt）。
    private static let loungeGap: CGFloat = 1.2
    private static let loungeMoved: CGFloat = 50
    /// 休む所へ歩く道が、兄の足元から gap のこの倍より近くを通るなら選ばない。
    private static let loungeCross: CGFloat = 0.8
    /// 兄からの間（床の上・friendGap の倍）がこの間なら、その場で休む。
    private static let loungeStay: ClosedRange<CGFloat> = 0.85...1.8
    /// その場で休む・休む所へ行くのは、画面の上で横に friendGap のこの倍より離れている時（所）だけ。
    private static let loungeSide: CGFloat = 0.9
    /// 遠く（床の上でこれより）から兄の所へ行く時は、速足で（一仕事の後に、離れた所から兄の所へ）。
    private static let strollFar: CGFloat = 260
    /// 自由行動にも性格の差（弟は疲れやすく休みがち・散歩は兄の方が速い・離れた兄が振り返って「どうしたの？」と戻る）：
    /// 弟は兄の歩く速さのこの割合で歩く（兄が歩き出すたびに決める）・兄の後ろの所から strollLag（床の上）より離されたら、
    /// いちばん速い足の運びで、その所より strollCaught だけ兄に近い所まで間を詰める（詰めきる＝上下へ歩く時に、数秒おきに速足を繰り返さない）。
    private static let strollSlower: ClosedRange<CGFloat> = 0.7...0.85
    private static let strollLag: CGFloat = 130
    private static let strollCaught: CGFloat = -25
    /// 間を詰める速さ＝弟の歩く速さ＋兄との間が兄の後ろの所より遠い分（床の上）×これ（1/秒・いちばん速い足の運びまで）。
    private static let strollEase: CGFloat = 3
    /// 弟の疲れ：兄について歩いた秒（間を詰める速足は倍に数える）が tireAfter を超えたら、その場で tiredRest 秒休む（休み方は tiredRests）。
    private static let tireAfter = 7.0...16.0
    private static let tiredRest = 6.0...13.0
    private static let tiredRests: [CatAction] = [.sit, .sit, .sit, .groom, .yawn]
    /// 兄が振り返って戻る：弟が疲れて returnRested 秒より長く休んでいて、床の上でこれより離れたら returnChance で（休む1回に1回だけ決める）。
    /// ＝毎回ではなく、弟がだいぶ後ろで休んでいた時だけ。
    /// ついて歩く間の離れ方は床の上で約 305pt まで（strollLag から速足で詰める）＝その倍ほど離れてから。
    /// 止まって振り返り（visitLook 秒＝足を踏み替えて弟の方へ）・弟のそば（休む所と同じ選び方）へ歩いて、着いたら弟を見て visitStay 秒（弟もそこで起きる）。
    /// 画面の上でも returnFarScreen より離れてから（上下＝奥行きへ離れると床の上で 600pt でも画面の上は約 300pt＝見た目は「割と近く」のまま）。
    private static let returnFar: CGFloat = 600
    private static let returnFarScreen: CGFloat = 450
    private static let returnRested = 3.0
    private static let returnChance = 0.75
    private static let visitLook = 0.5...1.0
    private static let visitStay = 1.5...3.0
    /// 弟について歩いた秒・疲れる秒（休むたびに決め直す）・疲れて休んでいる間（休む所・休み方・起きる時刻・兄が戻るかを決めたか）。
    private var walked = 0.0
    private var tireAt: Double?
    private var tired: (spot: CGPoint, rest: CatAction, since: Double, until: Double, decided: Bool)?
    /// 疲れて休む弟と同じ動きに兄が替えた＝この時刻に弟は別の動きへ（そばで休む時の `loungeMatch` と同じ）。
    private var tiredSwap: Double?
    /// 兄が弟の所へ戻っている間（止まる所・振り返る間の終わり・行く所・着いてから戻るまでの終わり）。
    private var visit: (stop: CGPoint, lookUntil: Double?, spot: CGPoint?, leaveAt: Double?)?
    /// 弟が速足で間を詰めている間・兄の今の散歩で弟が歩く速さの割合・前の tick の時刻。
    private var catchingUp = false
    private var lagShare: CGFloat?
    private var strollTick: Double?
    /// 数（検算用）：弟が疲れて休んだ・兄が振り返って戻った（着いた）・弟が速足で間を詰めた回。
    public private(set) var tiredRests = 0, returns = 0, returnsArrived = 0, catchUps = 0
    /// 弟が疲れて休んでいる・兄が戻っている・弟が間を詰めている最中か（検算用）。
    public var youngerTired: Bool { tired != nil }
    public var elderReturning: Bool { visit != nil }
    public var youngerHurrying: Bool { catchingUp }
    /// 寝るまわり：
    /// 眠くなるのは兄が先（兄はふだんどおり止まってから sleepAfter）。兄が寝に行く間、弟はその場で兄を見て待ち、兄が寝たら兄の横（画面の上で左右）の
    /// 寝る所へ歩いて座り、兄が寝て bedLag 秒たったら、そこで兄と同じ向き（± bedFaceJitter）で寝る（`FriendShare.bedAt`）。
    /// 寝る所＝2匹の寝姿の画面の上の幅（`sleepSpan`）の間を bedEdge 空けた所・bedSnuggle の割合で、くっついて（snuggleEdge）寝る。
    /// faced＝着いて兄のしっぽの先の方へ向き直った（faceFrom＝向き直りを始めた時刻）。
    /// watch＝寝るまで座ってしっぽを眺める所（寝る所 spot とは別＝`watchSpot`）・via＝そこへ行く途中の所（兄を突っ切らずに回り込む）。
    private var bed: (spot: CGPoint, face: CGFloat, snuggle: Bool, sleepAt: Double, rest: CatAction, changeAt: Double, told: Bool,
                      faced: Bool, faceFrom: Double?, nudgeAt: Double?, watch: CGPoint, via: [CGPoint])?
    /// しっぽを眺める所（斜め後ろ姿ばかりにせず、いろいろな角度から顔が見えるように）＝寝ている兄のしっぽの先のまわり。
    /// しっぽの先からの床の上の距離（friendGap の倍）・しっぽを見ると顔がこちらを向く所／横顔の所の重み（背中が見える所は選ばない）・
    /// 前に眺めた所（兄の寝姿の真ん中から見た向き）からこの角度（rad）の内は重みをこの倍に（毎回違う所から）。
    private static let watchReach: [CGFloat] = [0.9, 1.15, 1.4]
    private static let watchFaceWeight = 3.0, watchSideWeight = 2.0
    /// 顔（しっぽへの向きの sin がこれより下）・横顔（± これの内）・それより奥向きは背中が見える＝選ばない。
    private static let watchFaceSin: CGFloat = -0.3, watchBackSin: CGFloat = 0.25
    private static let watchRepeat: CGFloat = 0.8, watchRepeatWeight = 0.15
    /// 寝姿の体と離す分（床の上・体の幅の半分に足す）・体と画面の上で横に重なる所は、奥へこれ以上（画面の上・pt）離れた所だけ
    /// （寝姿は低い＝弟は兄の上に見える・足元が兄の体の陰に入りすぎない）・手前は選ばない（背中が見える）。
    private static let watchClear: CGFloat = 45
    private static let watchBehind: CGFloat = 50
    /// 前に眺めた所（兄の寝姿の真ん中から見た床の上の向き）。
    private var lastWatch: CGFloat?
    /// 数（検算用）：眺める所を決めた回のうち、顔が見える向きの所・横顔の所（しっぽへの向きで分ける）。
    public private(set) var watchFaces = 0, watchSides = 0
    /// しっぽの上下を見る（弟の頭も一緒に上下する）＝兄のしっぽの先が何回か上下してはしばらく止まる（`tailBeat`＝時刻だけで決まる・乱数は引かない）。
    /// 弟がそばで座って起きている間は、弟はしっぽの先（真下の床）を見て、頭を同じ持ち上げ量で上げ下げする。
    /// この tick の弟の見る持ち上げ量としっぽの先（真下の床）（見ていない時は nil）。
    private var bedWatch: (lift: CGFloat, tail: CGPoint)?
    /// 兄のしっぽの上下の時計（兄が寝始めたらすぐ動き出し、弟が寝てしばらくしたら終わる）＝
    /// from＝兄が寝姿になった時刻（ここから `tailBeat`）・until＝弟が寝姿になってから `beatAfter` 秒（この後、しっぽが止まっている所でおしまい）・
    /// done＝おしまいにした（兄が起きるまで動かさない）。兄が寝姿でなくなったら nil（寝直したら、また初めから）。
    private var beatClock: (from: Double, until: Double?, done: Bool)?
    /// この tick の兄のしっぽ（持ち上げ量・止まっているか・もうすぐ動き出すか＝動いていない時は nil）。
    private var beatNow: (lift: CGFloat, still: Bool, soon: Bool)?
    /// 弟が寝てから、しっぽの上下をおしまいにするまで（秒）。
    private static let beatAfter = 25.0
    /// この tick、弟はしっぽの先へきちんと向き直る（`FriendShare.strollSquare`）。
    private var bedSquare = false
    /// 兄が寝姿になってからしっぽが動き出すまで（寝姿へのつなぎ＝最長 2.6 秒の間は描く側が動かさない）・1回の上下（秒）・
    /// 続けて上下する回数と、その後に止まっている秒（順に繰り返す）。
    private static let beatLead = 2.8
    private static let beatPeriod = 1.4
    private static let beatBouts: [(beats: Int, rest: Double)] = [(3, 2.2), (2, 3.4), (4, 2.8)]
    /// しっぽが動いている間（と動き出す少し前）の回す回数（寝ている間の 4回/秒のままだと、上下が数コマに飛んだ）。
    private static let beatRate: Double = 30
    /// 着いてから向き直るのを待つ上限（秒）。
    private static let faceGiveUp = 3.0
    private static let bedLag: ClosedRange<Double> = 12...30
    private static let bedEdge: ClosedRange<CGFloat> = 30...55
    /// （くっつく間の下限 2pt＝弟は寝る向きが今の向きから 0.05 rad 以内なら向き直らない＝丸まりの幅が約 1pt ずれる・1pt だと重なった）
    private static let snuggleEdge: ClosedRange<CGFloat> = 2...5
    private static let bedSnuggle = 0.35
    private static let bedFaceJitter: CGFloat = 0.25
    /// 寝ている兄のそばで、寝るまでの休み方（loungeChange 秒ごとに替える）。
    private static let bedRests: [CatAction] = [.sit, .sit, .groom, .yawn]
    /// 寝る所へ歩いて行っても着けない（間に何かあった）時に、着かないまま寝に行かせるまで（秒・bedLag の後）。
    private static let bedGiveUp = 25.0
    /// 数（検算用）：弟が兄のそばへ寝に行った・そのうち、くっついて寝に行った回。
    public private(set) var bedsides = 0, snuggles = 0
    /// 弟が兄のそばへ寝に行くと決めた寝る所と、くっついてか（検算用・決めていない時は nil）。
    public var youngerBed: (spot: CGPoint, snuggle: Bool)? { bed.map { ($0.spot, $0.snuggle) } }
    /// 弟がしっぽを眺める所（検算用・決めていない時は nil）。
    public var youngerWatch: CGPoint? { bed?.watch }

    /// 寝姿の画面の上の左右の幅（猫の足元から左・右へ pt）＝3D の寝姿を描いた絵で測った値（子猫とマンチカンはほぼ同じ）。
    /// 丸まる（sleep）＝幅 約 95pt・顔を向けた側と反対へ少し寄る（右を向くと体は左へ約 20pt）・棒寝・うつ伏せ寝＝横を向くと 約 120pt・手前を向くと 約 45pt。
    public static func sleepSpan(_ action: CatAction, heading h: CGFloat) -> (left: CGFloat, right: CGFloat) {
        if action == .sleepFlat || action == .sleepProne {
            let half = 23 + 37 * abs(cos(h))
            return (-half, half)
        }
        let c = -20 * cos(h)
        return (c - 48, c + 48)
    }

    /// 2匹の寝姿の画面の上の間（a が左・b が右に並んだ時の、a の右の端から b の左の端まで＝負なら重なる）。y の差が大きい（奥と手前）時は見ない＝検算用。
    public static func sleepEdge(_ a: (CGPoint, CatAction, CGFloat), _ b: (CGPoint, CatAction, CGFloat)) -> CGFloat {
        let (l, r) = a.0.x <= b.0.x ? (a, b) : (b, a)
        return (r.0.x + sleepSpan(r.1, heading: r.2).left) - (l.0.x + sleepSpan(l.1, heading: l.2).right)
    }
    /// 2匹が同じ動きを同じ時にしない：
    /// 弟は休む所に着いてからこの間（秒）立って兄を見てから休む・休む間はこの間ごとに休み方を変える・兄が歩き出してもこの間は休んだまま。
    /// 休み方は兄が今している動きと違うもの（変える時は今の自分とも違うもの）。
    private static let loungeSettle: ClosedRange<Double> = 0.5...2.5
    private static let loungeChange: ClosedRange<Double> = 4...9
    private static let loungeLinger: ClosedRange<Double> = 0.4...1.6
    private static let loungeRests: [CatAction] = [.sit, .sit, .stand, .groom, .yawn]
    /// 兄が弟と同じ動きに替えたら、弟はこの間（秒）の後に別の動きへ替える。
    private static let loungeMatch: ClosedRange<Double> = 0.6...1.5
    /// 並んで眺めている間（猫ごとの座る所と、打ち切り）。
    private var gaze: (spots: [CGPoint], until: Double)?
    /// ウィンドウの上の縁から覗いている間（覗くウィンドウ・猫ごとの覗く所・ウィンドウの横を回る側（−1 左・+1 右・回らない時は nil）・
    /// 始めた時刻・2匹とも縁に着いて伏せた時刻）。
    private var peek: (window: CGRect, spots: [CGPoint], side: [CGFloat?], since: Double, arrived: Double?)?
    /// ミュージックで再生中：始めた時刻・テンポ・弟の側（兄から見て +1 右・−1 左＝始めた時の並び）。
    private var tune: (since: Double, tempo: Double, right: CGFloat)?
    /// 前にカーソルが動いた時刻（動き出しを見分ける）。
    private var lastMove: Double
    /// 前の tick のカーソル（上の縁をまたいでウィンドウへ入ったかを見る）。
    private var lastPointer: CGPoint?
    /// 縁に着いてから、この秒たったら（カーソルがウィンドウの中にいても）降りていつもどおりへ（nil＝ずっと居る・今の既定）。
    /// アプリは UserDefaults の `peekStay`（秒）から入れる。
    public var peekStayLimit: Double?
    /// 追いかけっこ（していない時は nil）。
    private var play: Play?
    private struct Play {
        /// 追う方（逃げる方は 1 − chaser）。
        var chaser: Int
        /// 残りの区切り（捕まえる・追いきれないで入れ替わるたびに 1 減る・0 でおしまい）。
        var legsLeft: Int
        /// 追う方が構えて待つ間（始め・入れ替わった直後）・逃げる方が走り出す時刻・今の区切りで追い始めた時刻。
        var waitUntil: Double
        var fleeAfter: Double
        /// 逃げる方の向かう所と、決めた時刻（ときどき決め直す）。
        var fleeTo: CGPoint?
        var fleePicked = -Double.infinity
        /// 逃げる道＝決めた所から fleeTo への弧（ふくらみ・床の上・0＝まっすぐ）。
        var fleeFrom: CGPoint?
        var fleeBend: CGFloat = 0
        /// この回は、カーソルが動いても2匹そろって目線だけで見る回（始める時に決める）。
        var calm: Bool
        /// おしまい＝その場で向き合って息をつく間（終わる時刻）。
        var endUntil: Double?
        /// 前の tick の足元（2匹の速さを見る）。
        var last: [CGPoint]
        /// 捕まった方が、逃げていた勢いのまま滑って止まる間（この時刻まで・向かう所＝逃げていた向きの先）＝その後に振り向いて構える。
        var skid: (cat: Int, until: Double, to: CGPoint)?
        /// 追う方が走り出した時刻（構えて待っている間は nil）。
        var chaseFrom: Double?
        /// しっぽをチョンチョンされて走り出した兄が、いちばん速い足の運びで逃げる間（この時刻まで・最初の区切りだけ）。
        var bolt: Double?
    }
    /// 2匹とも自由になってから追いかけっこを始める時刻・次に始めてよい時刻。
    private var playAt: Double?
    private var nextPlay = 0.0
    private var lastTick: Double?
    /// 目線だけで見ている間（うずうずし始める時刻・打ち切り）。
    private var stare: (itchAt: Double, end: Double)?
    /// 追いかけっこ：2匹とも散歩・休んでから始めるまで（秒）・終わってから次まで（秒）・2匹がこれより近い時だけ（床の上＝その時刻の後で近づいた時に始める）。
    private static let playDelay = 6.0...20.0
    private static let playCooldown = 25.0...60.0
    private static let playNear: CGFloat = 600
    /// 兄が先に追う割合（やんちゃ）・区切りの数（入れ替わりは区切りの数 − 1）・1区切りの上限（秒＝追いきれなければ逃げる方が振り向いて入れ替わる）。
    private static let elderChases = 0.65
    private static let playLegs = 3...5
    private static let legMax = 6.0
    /// 追う方が待つ：相手がここまで離れたら走り出す＝捕まえる所＋（追う速さ − 逃げる速さ）× legAim 秒（床の上・上限 headMax）・待つのは最短の後 headWait 秒まで。
    private static let legAim = 2.0
    private static let headMax: CGFloat = 420
    private static let headWait = 1.5
    /// 捕まえた＝足元の間が friendGap のこの倍より近い（床の上）。
    private static let catchGap: CGFloat = 1.2
    /// 追いつく間際に寄る速さ（相手との間が縮む速さ・画面の上の pt/秒）＝捕まえる所でここまで落とす。
    private static let catchClose: CGFloat = 60
    /// 追う方が構えて待つ（始め・入れ替わった直後＝逃げる方に先に走らせる）・逃げる方が気づいて走り出すまで（始め・秒）・おしまいに息をつく間。
    private static let startReady = 0.7...1.1
    private static let tagPause = 0.6...1.0
    private static let fleeNotice = 0.35
    private static let playRest = 1.0...2.0
    /// 逃げる方：向かう所までの長さ（床の上）・決め直す間（秒）・着いたら決め直す（床の上）。
    private static let fleeLength: CGFloat = 260
    private static let fleeRepick = 1.2
    private static let fleeArrive: CGFloat = 70
    /// 逃げる所を真ん中寄りに：画面の端からこれより近い所は、近い分 × fleeWall だけ点を下げる（画面の上の pt）・
    /// 画面の真ん中から離れる分（床の上）× fleeCenter だけ点を下げる。
    private static let fleeEdge: CGFloat = 260
    private static let fleeWall: CGFloat = 2.0
    private static let fleeCenter: CGFloat = 0.3
    /// 逃げる道の弧：出だしが弦から開く角度（rad・乱数）・乱数で決めた側でない方の点の下げ・
    /// 弧の上で狙う先（床の上）・ときどき切り返す割合（決め直す時に）と、その時に曲がる角度（rad・外れる向きは点を下げる＝⚠️ 下限だけだと、ほぼ真後ろを選んでその場で向き直った）。
    private static let fleeArc: ClosedRange<CGFloat> = 0.3...0.65
    private static let fleeOtherSide: CGFloat = 40
    private static let fleeLead: CGFloat = 90
    private static let fleeCutChance = 0.2
    private static let fleeCut: ClosedRange<CGFloat> = 1.2...1.9
    /// 逃げる速さ＝追う方の速さのこの倍まで（追いつける）。
    private static let fleeShare: CGFloat = 0.8
    /// じゃれあいの途中でカーソルが動いた時に、2匹そろって目線だけで見る割合（たまーに）・見てからうずうずし始めるまで（秒）。
    private static let stareChance = 0.2
    private static let stareTime = 1.2...2.5
    /// 休んでいる兄のしっぽを、追いついた弟がチョンチョンしている間。兄の反応＝ビクッ→振り向いて威嚇／振り向いて「にゃー」／走り出す（追いかけっこ）。
    private var tease: Tease?
    private struct Tease {
        /// しっぽの先の真下の床・高さ（pt）・弟が立つ所・兄の足元（動いたらやめる）。
        var tip: CGPoint
        var height: CGFloat
        var spot: CGPoint
        /// 立つ所へ行く途中の所（兄のまわりを回り込む・着いたら消す）。
        var via: [CGPoint]
        var elderAt: CGPoint
        /// 何回届いたら兄がビクッとするか・始めた時の弟の `pokes`。
        var want: Int
        var hitsFrom: Int
        /// 反応＝振り向いて威嚇・振り向いて「にゃー」（どちらも false＝走り出す→そのまま追いかけっこ＝兄が逃げて弟が追う）。
        var hiss: Bool
        var meow: Bool
        /// 着いて最初に届くまでの打ち切り。
        var until: Double
        /// 兄にビクッを送った時刻・兄がビクッとした（散歩を出た）。
        var pokedAt: Double?
        var jolted = false
        /// ビクッとした兄から弟が身を引く所（向きを変えずに後ずさる・`teaseBackSpot`）。
        var backTo: CGPoint?
    }
    private struct TeaseShare {
        var to: CGPoint?
        var pace: CGFloat = 0
        var wait = false
        var back = false
        var rest: CatAction?
        var look: CGPoint?
        var pokeAt: CGPoint?
        var pokeHeight: CGFloat = 0
        var poked: CGPoint?
        var hiss = false
        var meow = false
        var snooze = false
    }
    private var nextTease = 0.0
    /// 兄が座って休んでいる所に弟が来たら、この割合でちょっかいを出す（弟が兄から床の上でこれより近くに来た時＝追いついた）・終わってから次まで（秒）。
    private static let teaseChance = 0.7
    private static let teaseNear: CGFloat = 250
    /// 兄が座ってからこの間（秒）たってから始める（座る途中のしっぽは、まだ床に置いていない）。
    private static let teaseSettle = 0.8
    /// 決めた散歩の区切りの行き先（1区切りに1回だけ決める）・兄が行き先のこの手前（床の上・pt）まで来たら決める。
    private var teaseAsked: CGPoint?
    private static let teaseAhead: CGFloat = 60
    /// このひと休みでちょっかいを出すと決めた＝兄は横向きに座る所（seat）へ歩いて rest で休み、弟が teaseNear まで来るのを休んだまま待つ（until まで）。
    /// tease＝false はちょっかいを出せなかった（弟の立つ所が取れない）＝ふつうに休んでから散歩へ戻る。
    private var teaseHold: (seat: CGPoint, rest: CatAction, until: Double, tease: Bool)?
    /// 兄が弟を待って休んでいる長さの上限（秒）・座る時の休み方（しっぽを床に置く動きだけ）。
    private static let teaseWait = 15.0
    private static let teaseGiveUp = 2.0...5.0
    private static let teaseSeats: [CatAction] = [.sit, .sit, .groom, .yawn]
    /// 横向きに座る＝行き先への向きが画面の上で横からこの角度（床の上・ラジアン）より外れていたら、今いる所から横へ teaseSeatStep 歩いて座る。
    private static let teaseSeatTurn: CGFloat = 0.6
    private static let teaseSeatStep: CGFloat = 60
    private static let teaseCooldown = 20.0...45.0
    /// カーソルに最後に触ってから（端まで押し終えてから）この間（秒）は、ちょっかいを出さない。
    private static let teaseAfterPlay = 45.0
    /// 何回届いたらビクッとするか・ビクッの後に威嚇する割合（残りは走り出す）・着いて最初に届くまでの打ち切り（秒）。
    private static let teaseWant = 2...3
    private static let teaseHissChance = 0.35
    /// 振り向いて「にゃー」。
    private static let teaseMeowChance = 0.3
    private static let teaseTime = 9.0
    /// 走り出した兄が、いちばん速い足の運びで逃げる間（秒）。
    private static let boltTime = 0.5...0.9
    /// しっぽを床に置いて休んでいる動き（立つ・ふみふみはしっぽが上がっている＝前足が届かない）。
    private static let teaseRests: Set<CatAction> = [.sit, .groom, .yawn]
    /// 弟が立つ所は、兄の足元から friendGap のこの倍より離す（床の上）。
    private static let teaseApart: CGFloat = 0.7
    /// 立つ所へ歩く道が、兄の足元から friendGap のこの倍より近くを通るなら選ばない（兄のすぐ横から回り込むので、休む所より近くまで許す）。
    private static let teaseCross: CGFloat = 0.55
    /// 立つ所は、兄の足元から画面の上で横に friendGap のこの倍より離す。
    private static let teaseSide: CGFloat = 0.6
    /// 回り込む時に兄のまわりを歩く間（friendGap の倍・床の上）・途中の所に着いたとみなす近さ（床の上・pt）。
    private static let teaseRound: CGFloat = 0.85
    /// 兄がビクッとしたら、弟は兄を見たまま向きを変えずに後ずさる（突いた所（床の上で friendGap の teaseApart 倍）のまま兄が振り向くと、顔どうしが画面の上で重なった）。
    /// 下がる所＝兄が弟の方を向き、弟も兄の方を向いた時に、2匹の体（画面の上の形・`teaseBody`）の間が `teaseBackClear` pt 空く所（後ずさる長さは friendGap の `teaseBackMax` 倍まで）。
    private static let teaseBackMax: CGFloat = 1.2
    private static let teaseBackClear: CGFloat = 8
    /// 体の形（床の上の長さ・幅・画面の上の高さ＝pt・CatSim R の `Silhouette` と同じ）。
    private static let teaseBody = (length: CGFloat(95), width: CGFloat(30), height: CGFloat(45))
    /// 威嚇・にゃーの後、兄は少し立ってから（`teaseLeaveAfter` 秒）弟から離れる向きへ friendGap の `teaseLeaveLength` 倍歩いてから散歩へ戻る
    /// （そのまま散歩へ戻ると、床の上では離れていても画面の上で弟の体の前・後ろを通る行き先が多かった）。弟はその間その場で兄を見る。
    /// 道＝弟から離れる向きから少しずつ回した向きのうち、まっすぐ歩く間ずっと弟の体と画面の上で `teaseBackClear` 空く・画面の内側の向き（乱数なし）。
    private var teaseLeave: (from: Double, spot: CGPoint, until: Double)?
    private static let teaseLeaveAfter = 1.0
    /// 兄の行く手で待つ弟が、兄の通り道（兄の向きの横へ friendGap のこの倍・前へこの倍まで）にいたら、横へよけてから待つ。
    private static let strollAsideLane: CGFloat = 0.8
    private static let strollAsideAhead: CGFloat = 3
    private static let teaseLeaveLength: CGFloat = 1.6
    private static let teaseLeaveTime = 5.0
    private static let teaseVia: CGFloat = 20
    /// 数（検算用）：ちょっかいを出し始めた・兄がビクッとした・そのうち威嚇した・走り出した回。
    public private(set) var teases = 0, teaseJolts = 0, teaseHisses = 0, teaseMeows = 0, teaseBolts = 0
    /// しっぽをチョンチョンしている最中か・兄がビクッとした後か（検算用）。
    public var teasing: Bool { tease != nil }
    public var teaseJolted: Bool { tease?.jolted ?? false }
    /// 走り出した兄が逃げている最中か（検算用）。
    public var bolting: Bool { play?.bolt != nil }

    /// 寝ている兄を、そばで座っている弟がチョンチョンして起こす（しっぽもチョンチョンする）。決めるのは `bedPlan`（座ってしっぽの方へ
    /// 向き直った時に1回だけ・カーソルが止まっている間に1回まで）・その後は `nudgePlan`。弟は寝姿のしっぽの先か、弟の側の体の端（`nudgeInset` 内側）へ
    /// 立つ所（`teaseSpot`＝しっぽのチョンチョンと同じ）から何回か突く→兄は目を開けて（`CatTuning.nudgeWake`）起き上がる→追いかけっこ（兄が追う）か、
    /// 立って弟を少し見てから同じ所で寝直す（`CatTuning.snoozeStand`）。
    private var nudge: Nudge?
    private struct Nudge {
        /// 突く所（真下の床）・高さ（pt）・弟が立つ所・そこへ行く途中の所・兄の足元（動いたらやめる）。
        var tip: CGPoint
        var height: CGFloat
        var spot: CGPoint
        var via: [CGPoint]
        var elderAt: CGPoint
        /// しっぽを突く（false＝体）・何回届いたら起きるか・始めた時の弟の `pokes`・起きた兄が追いかけっこをする（false＝また寝る）。
        var tail: Bool
        var want: Int
        var hitsFrom: Int
        var chase: Bool
        /// 着いて最初に届くまでの打ち切り・兄を起こした時刻・兄が起き上がった（散歩へ出た）。
        var until: Double
        var pokedAt: Double?
        var woke = false
    }
    /// 弟が兄のそばで座って向き直った時に、起こしに行く割合（ときどき）・向き直ってから起こしに行くまで（秒）・起こしに行ってから弟が寝るまでに空ける間（秒）。
    /// もう1匹が自分で起きてから、寝ている方も起きるまで（秒）＝そろって起きる（`FriendShare.rouse`）。
    private static let rouseAfter = 2.5
    private static let nudgeChance = 0.5
    private static let nudgeAfter: ClosedRange<Double> = 3...8
    private static let nudgeRoom = 4.0
    /// しっぽを突く割合（残りは体）・何回届いたら起きるか・起きた兄が追いかけっこを始める割合（残りは、また寝る）。
    private static let nudgeTailChance = 0.6
    private static let nudgeWant = 2...4
    private static let nudgeChaseChance = 0.5
    /// 体を突く所＝寝姿の画面の上の幅（`sleepSpan`）の弟の側の端から、この分（pt）内側・床からの高さ（pt）。
    /// （丸まり寝は端ちょうど＝10pt 内側だと弟の頭が兄の体にめり込んだ・棒寝・うつ伏せ寝は 15pt 内側＝幅は顔の側の前足まで入れた値で、
    /// お尻の側は短い＝端ちょうどだと前足がお尻から約 15pt 外の床に落ちた＝FILM）
    private static let nudgeInset: CGFloat = 0
    private static let nudgeFlatInset: CGFloat = 15
    private static let nudgeBodyHeight: CGFloat = 12
    /// 弟が立つ所は、寝姿の体の真ん中から friendGap のこの倍より離す（床の上）・画面の上で横にこの倍より離す（座っている兄の teaseApart・teaseSide より近い）。
    private static let nudgeApart: CGFloat = 0.5
    private static let nudgeSide: CGFloat = 0.45
    /// 突くしっぽの先は、寝姿の体の真ん中よりこの分（画面の上・pt）までしか奥にしない・弟が立つ所は真ん中より奥にしない（FILM で見た）。
    /// ⚠️ しっぽを突けるのは、しっぽの先が体の外へ出ている寝姿（棒寝で横へ伸びた等）だけ＝丸まり寝はしっぽの先が体のすぐ前（真ん中から約 13pt）＝
    /// 立つ所を寄せると弟が兄に半分かぶさった・うつ伏せ寝はしっぽが体の 8〜11pt 奥のお尻の陰＝突くと弟が背中を向けて前足が見えず、
    /// 弟が奥に立つと前足が兄のお尻の陰に入った。取れない時は体を突く。
    private static let nudgeBack: CGFloat = 8
    /// 起こすと決めた時の、カーソルが最後に動いた時刻（カーソルが止まっている間に起こすのは1回まで＝寝直した後・追いかけっこの後は起こさない）。
    private var nudgeQuiet: Double?
    /// 数（検算用）：起こしに行った（そのうちしっぽ）・兄が起きた・追いかけっこを始めた・また寝た回。
    public private(set) var nudges = 0, nudgeTails = 0, nudgeWakes = 0, nudgeChases = 0, nudgeSnoozes = 0
    /// 寝ている兄を起こしに行っている最中か（兄が起きて寝直すまで・追いかけっこを始めるまで）・兄を突いて起こした後か（検算用）。
    public var nudging: Bool { nudge != nil }
    public var nudgeWoke: Bool { nudge?.pokedAt != nil }
    /// 突く所（真下の床・高さ・しっぽか）＝検算用（起こしに行っていない時は nil）。
    public var nudgeTip: (floor: CGPoint, height: CGFloat, tail: Bool)? { nudge.map { ($0.tip, $0.height, $0.tail) } }

    /// 追う途中ですれ違う相手を、すり抜けずに回り込む。猫ごとの、よける側（自分の進む向きの左＋1・右−1＝よけ終わるまで変えない）と、
    /// 前の tick の足元・時刻（2匹の速さを見る）。
    private var dodgeSide: [CGFloat?]
    private var seen: (at: [CGPoint], time: Double)?
    /// よける＝向かう所へまっすぐ歩くと、この先 dodgeLook 秒のうちに相手（今の速さのまま進む）の足元から床の上で friendGap の dodgeClear 倍より
    /// 近くを通る時。向かう点＝その時の相手の足元から、自分の進む向きの横へ dodgeClear 倍・前へ dodgeLead 倍（相手を後ろにしたら、まっすぐ）。
    /// よけ始めたら dodgeKeep 倍まで続ける（入れ替えに幅）。よける側＝相手のいない側（2匹とも同じ決め方＝正面からは2匹とも右へ・
    /// 同じ向きなら後ろの1匹だけ＝お互いに同じ側へよけて、正面でにらめっこしない）。
    private static let dodgeLook = 1.5
    private static let dodgeClear: CGFloat = 0.95
    private static let dodgeKeep: CGFloat = 1.15
    private static let dodgeLead: CGFloat = 0.5
    /// 数（検算用）：よけ始めた回。
    public private(set) var dodges = 0
    /// よけている最中か（検算用）。
    public func dodging(_ i: Int) -> Bool { dodgeSide.indices.contains(i) && dodgeSide[i] != nil }

    /// 譲る時に、触っている方（from）が次のチョンで、もう1匹（to）の方へカーソルを渡している間。
    private var passing: (from: Int, to: Int, until: Double, spot: CGPoint?)?
    /// 渡すのを待つ上限（秒）＝これを過ぎて叩いていなければ、今までどおり前足を下ろした合間に譲る。
    private static let passWait = 4.0
    /// 渡される方が待つ所の開き（触っている方の向きから・床の上・rad）＝前足で払って渡せる向き。
    private static let passFace: CGFloat = 1.3
    /// 数（検算用）。passes＝譲ったうち、チョンと渡した回。
    public private(set) var steals = 0, yields = 0, gazes = 0, passes = 0
    /// 兄が触った一続きの数・そのうち弟がそばに来た（譲るかを決めた）数（検算用）。
    public private(set) var elderStints = 0, yieldChances = 0
    /// 追いかけっこ（検算用）：始めた・入れ替わった・カーソルが動いてやめた（すぐ追った）・目線だけで見た回。
    public private(set) var plays = 0, playSwaps = 0, playBreaks = 0, stares = 0
    /// 逃げる方が切り返した回（検算用）。
    public private(set) var playCuts = 0
    /// 追いかけっこの最中・目線だけで見ている最中か（検算用）・追う方。
    public var playing: Bool { play != nil }
    public var staring: Bool { stare != nil }
    public var playChaser: Int? { play?.endUntil == nil ? play?.chaser : nil }
    /// 逃げる方が今向かっている所（検算用＝決め直すたびに変わる・道の上の狙う所ではない）。
    public var fleeSpot: CGPoint? { play?.endUntil == nil ? play?.fleeTo : nil }
    /// 並んで眺めている最中か（検算用）。
    public var gazing: Bool { gaze != nil }
    /// ウィンドウの上の縁から覗いている最中か・覗く所・覗いているウィンドウ（検算用）。
    public var peeking: Bool { peek != nil }
    /// ミュージックで再生中の間（カーソルを気にしない・寝ていたら寝たまま）。
    public var grooving: Bool { tune != nil }
    /// この tick に2匹が座りに行くウィンドウの中の所（2匹とも起きている時だけ・無ければ nil）。
    public private(set) var tuneSpots: [CGPoint]?
    public private(set) var tunes = 0
    public var peekSpots: [CGPoint]? { peek?.spots }
    public var peekWindow: CGRect? { peek?.window }
    /// 覗き始めた回（検算用）。
    public private(set) var peeks = 0

    /// 兄が弟のチョンを見ているうちに横取りする割合と、そばに来てから足踏みを始めるまで（秒）。
    private static let stealChance = 0.5
    private static let stealWait = 1.5...4.0
    /// 弟が追いついてきた時に兄が譲る割合（毎回ではない＝兄も子猫）と、譲るまでの間（秒）。
    private static let yieldChance = 0.55
    private static let yieldWait = 0.4...1.0
    /// 横取り・譲るのは、カーソルが画面の端からこれより内側にある時だけ（pt）。
    private static let handRoom: CGFloat = 120
    /// 替わった猫が触り始めるまで待つ上限（秒）。
    private static let claimTime = 4.0
    /// 並んで眺める：止まっていたカーソル（gazeQuiet 秒）が動き出した時の割合・2匹がこれより近い時だけ（床の上）・長さ・
    /// カーソルが止まってから眺めるのをやめるまで・カーソルがこれより遠くへ行ったらやめる（床の上）・横に並ぶ間（画面の上）。
    private static let gazeChance = 0.25
    private static let gazeQuiet = 1.0
    private static let gazeNear: CGFloat = 320
    private static let gazeLength = 3.0...7.0
    private static let gazeRelease = 0.7
    private static let gazeFar: CGFloat = 520
    private static let gazeSide: CGFloat = 100
    /// ウィンドウの上の縁から覗く：画面の面積のこの割合以下のウィンドウだけ・
    /// 縁の上に頭が入る余白（画面の上の端まで・pt）・2匹の足元の横の間（画面の上）・見えている縁の端から足元までの余白・
    /// カーソルが止まってから降りる（ふだんのチョンへ）まで（秒）・ウィンドウの横を回る時に縁から離れて歩く間（pt）。
    private static let peekShare: CGFloat = 0.25
    private static let peekRoom: CGFloat = 90
    private static let peekSide: CGFloat = 76
    private static let peekMargin: CGFloat = 28
    /// 縁に着かないまま（道が塞がった等）この秒たったらやめる（止まっていても着くまでは行く）。
    private static let peekGiveUp = 14.0
    /// 2匹ともウィンドウの上側にいる時だけ覗く＝横はウィンドウの幅からこれだけ外まで。
    static let peekAboveSide: CGFloat = 120
    private static let peekAround: CGFloat = 44
    /// ミュージックのウィンドウの中に並んで座る：2匹の足元の横の間（画面の上）・足元をウィンドウの真ん中からこれだけ下に
    /// （座った体が真ん中あたりに来る）・座れるウィンドウの大きさ（横＝2匹の間＋両側にこれだけ・縦）・弟の揺れの遅れ（拍）・揺れている間に回す回数。
    private static let tuneSide: CGFloat = 84
    private static let tuneDrop: CGFloat = 30
    private static let tuneRoom = CGSize(width: 70, height: 150)
    private static let tuneLag = 0.5
    private static let grooveRate = 30.0

    public struct Output: Sendable {
        /// 猫ごとの出力（warp は頭脳が返したまま＝検算用）。
        public var cats: [CatOutput]
        /// 実際にカーソルを動かす先（1 tick に1匹ぶんだけ）。
        public var warp: CGPoint?
        /// どの猫が動かしたか。
        public var warper: Int?
        /// 回す回数（回/秒）＝いちばん多い猫に合わせる。
        public var frameRate: Double
        /// この tick に起きた2匹のこと（横取り・譲る・並んで眺める＝ログ用）。
        public var event: String?
    }

    public init(_ cats: [CatBrain], seed: UInt64 = 0x5EED) {
        precondition(!cats.isEmpty)
        self.cats = cats
        watchedAt = Array(repeating: nil, count: cats.count)
        dodgeSide = Array(repeating: nil, count: cats.count)
        rng = SplitMix64(seed: seed)
        lastMove = cats.map(\.lastUserMove).max() ?? 0
    }

    public var pushEnabled: Bool {
        get { cats[0].pushEnabled }
        set { for i in cats.indices { cats[i].pushEnabled = newValue } }
    }

    /// カーソルに触っている状態（ここに入ったら、ほかの猫は触らない）。跳びかかり・足踏みの溜めは、その先で触る。
    public static func touching(_ m: CatMode) -> Bool {
        switch m {
        case .pushAway, .dribble, .carry, .cling, .pounce, .windUp: true
        default: false
        }
    }

    public mutating func step(now: Double, pointer: CGPoint, screens: [CGRect], windows: [PeekWindow] = [], music: MusicEdge? = nil) -> Output {
        var event: String?
        // ミュージックで再生中：2匹の時だけ・ウィンドウの中に並んで座れる時だけ。触っている一続きがあれば、それが終わってから始める
        // ＝チョンは今の1回を終えて前足を下ろした所（端まで押し終えるのを待つと、2匹で譲り合いながら 60 秒より長く押し続けた）・
        // 運ぶ・しがみつき・ドリブル・跳びかかりはその動きが終わるまで（乱数は引かない）。始めたらカーソルを気にしない（頭脳へ share.music）・寝ていたら寝たまま・2匹とも起きていればウィンドウの中に並んで座る。
        // 覗く・並んで眺める・目線だけで見るより先（やめる）。追いかけっこ・散歩・しっぽのチョンチョンは、頭脳の freeToPlay が外れて終わる。
        tuneSpots = nil
        if let m = music, cats.count == 2, let elder {
            let right = tune?.right ?? (cats[1 - elder].pose.position.x >= cats[elder].pose.position.x ? 1 : -1)
            if let spots = musicSpots(m, right: right, screens: screens) {
                let busy = cats.contains { Self.touching($0.mode) && !($0.mode == .pushAway && $0.pose.pawExtension <= 0.01) }
                if tune == nil, !busy {
                    tune = (now, m.tempo, right)
                    tunes += 1
                    event = "ミュージックで再生中→ウィンドウの中に並んで座る"
                }
                if var t = tune {
                    t.tempo = m.tempo
                    tune = t
                    if cats.allSatisfy({ $0.mode != .sleep && !$0.bedBound }) {
                        tuneSpots = spots
                        peek = nil
                        gaze = nil
                        stare = nil
                    }
                }
            } else if tune != nil {
                tune = nil
                event = "ゆらゆらをやめる（ウィンドウに座れない）"
            }
        } else if tune != nil {
            tune = nil
            event = "ゆらゆらをやめる"
        }
        // 覗いているウィンドウが動いた・閉じた・縁が隠れた・カーソルが外へ出た・誰かが触った＝やめる（ふだんどおり追う）。
        // カーソルがウィンドウの中にいる間は、止まっていても縁にずっと居る。
        if let pk = peek {
            let w = windows.first { $0.frame == pk.window }
            let moved = cats.map(\.lastUserMove).max() ?? lastMove
            if pk.arrived == nil, cats.indices.allSatisfy({ cats[$0].pose.action == .crouch && cats[$0].pose.position.distance(to: pk.spots[$0]) <= 1 }) {
                peek!.arrived = now
            }
            // （縁に着かないまま＝道が塞がった等は peekGiveUp 秒でやめる）
            let stuck = peek!.arrived == nil && now - max(moved, pk.since) >= Self.peekGiveUp
            let stayed = peekStayLimit.flatMap { lim in peek!.arrived.map { now - $0 >= lim } } ?? false
            if w == nil || !pk.window.contains(pointer) || stuck || stayed
                || cats.contains(where: { Self.touching($0.mode) })
                || !pk.spots.allSatisfy({ p in w!.edges.contains { $0.contains(p.x) } }) {
                peek = nil
                event = "覗くのをやめる"
            }
        }
        if let c = claim, Self.touching(cats[c.cat].mode) || now > c.until || cats[c.cat].lastUserMove > c.since { claim = nil }
        if let h = holder, !Self.touching(cats[h].mode), claim?.cat != h { holder = nil }
        if holder != nil { touchedAt = now }
        // 譲らない方：触っている猫。いなければカーソルに（床の上で）近い方＝入れ替わるのは、はっきり近くなった時だけ（毎 tick 入れ替わらない）。
        if let h = holder {
            leader = h
        } else if cats.count > 1 {
            let tilt = cats[0].tuning.floorTilt
            func far(_ i: Int) -> CGFloat {
                let p = cats[i].pose.position
                return hypot(pointer.x - p.x, (pointer.y - p.y) / tilt)
            }
            if let best = cats.indices.min(by: { far($0) < far($1) }), best != leader, far(best) < far(leader) - 30 { leader = best }
        }
        let tilt = cats[0].tuning.floorTilt
        func floor(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, (a.y - b.y) / tilt) }

        // 兄弟でカーソルを分け合う：見ている方がそばに来たら1回だけ決める＝兄は横取りするか・兄は譲るか。
        if stint?.cat != holder {
            stint = holder.map { Stint(cat: $0, planned: false) }
            if holder == elder { elderStints += 1 }
        }
        var stealer: Int?
        if let elder, let h = holder, var st = stint {
            let w = 1 - h
            // そばに来た＝追う状態でカーソルのそばにいる（止まって構えるのを待たない＝押されていくカーソルについて歩いている間も）
            let near = cats[w].mode == .chase && floor(cats[w].pose.position, pointer) <= cats[w].tuning.friendWatch + 50
            if near, st.nearSince == nil { st.nearSince = now }
            if !st.planned, let since = st.nearSince {
                st.planned = true
                if w == elder {
                    if Double.random(in: 0..<1, using: &rng) < Self.stealChance { st.stealAt = since + Double.random(in: Self.stealWait, using: &rng) }
                } else {
                    yieldChances += 1
                    if Double.random(in: 0..<1, using: &rng) < Self.yieldChance { st.yieldAt = since + Double.random(in: Self.yieldWait, using: &rng) }
                }
            }
            stint = st
            // もうすぐ端に着く（一仕事終わる）所では替わらない（替わった方は回り込む所が画面の外になって叩けなかった）。
            let room = (screens.first { $0.contains(pointer) } ?? screens.first ?? .zero).insetBy(dx: Self.handRoom, dy: Self.handRoom).contains(pointer)
            // 横取り：弟がチョンチョンしている間だけ（足踏みの途中で弟が触り終えたら、兄はやめて見る側へ）。
            if let at = st.stealAt, now >= at, room, cats[h].mode == .pushAway { stealer = w }
            // 譲る：弟がそばで見ている時に、兄の次の1回のチョンで弟の方へ渡す。
            if let at = st.yieldAt, now >= at, near, room, cats[h].mode == .pushAway, passing == nil {
                passing = (h, w, now + Self.passWait, nil)
            }
        }
        // 渡している兄が触るのをやめた（動かされた・飽きた）ら、渡すのもやめる。
        if let ps = passing, holder != ps.from || cats[ps.from].mode != .pushAway { passing = nil }
        // 渡すのを待ちきれない（弟が前寄りへ回れない＝画面の端・奥・兄が立ち位置を直していて叩けない）＝今までどおり、前足を下ろした合間に譲る。
        if let ps = passing, now > ps.until, cats[ps.from].pass == .idle, cats[ps.from].pose.pawExtension <= 0.01 {
            passing = nil
            handOver(from: ps.from, to: ps.to, now: now)
            yields += 1
            event = "譲る（\(ps.from)→\(ps.to)・渡すのを待ちきれない）"
        }

        // くわえて運んでいる猫の通った道の少し斜め後ろ＝もう1匹がついて行く所。
        var trailShare: (steer: CGPoint, pace: CGFloat, wait: Bool, look: CGPoint)?
        if let h = holder, cats.count > 1, cats[h].carryWalking {
            trailShare = follow(porter: h, now: now, pointer: pointer, screens: screens)
        } else {
            trail = nil
        }

        // 休んでいる兄のしっぽを弟がチョンチョンする（走り出した回は、ここで追いかけっこを始める＝playPlan より先）。
        // 寝ている兄を弟が起こす（追いかけっこを始める回は、ここで始める＝playPlan より先）。
        let teaseShare = teasePlan(now: now, screens: screens, event: &event) ?? nudgePlan(now: now, event: &event)
        // じゃれあい（追いかけっこ・目線だけで見る）＝2匹とも散歩・休んでいる時だけ。
        let plan = playPlan(now: now, screens: screens, event: &event)
        // 自由行動の間も2匹は一緒にいる＝弟は兄の後をついて歩き、兄が休んだらそばで休む。
        // 兄が寝に行く・寝ている間＝弟は兄を見て待ち、兄の横へ行って座り、少ししてそこで寝る。
        var bedTell: (at: CGPoint, face: CGFloat, curl: Bool)?
        bedWatch = nil
        beatNow = beatTick(now: now)
        bedSquare = false
        let strollShare: [(to: CGPoint, pace: CGFloat, wait: Bool, rest: CatAction?, look: CGPoint?)?]?
        if let s = strollPlan(now: now, screens: screens, event: &event) {
            bed = nil
            strollShare = s
        } else {
            strollShare = bedPlan(now: now, screens: screens, tell: &bedTell, event: &event)
        }
        // 追う途中ですれ違う相手を回り込む。
        let dodgeShare = dodgePlan(now: now, screens: screens, event: &event)

        var outs: [CatOutput] = []
        var stole: Int?
        for i in cats.indices {
            if let h = holder, h != i { watchedAt[i] = now }
            if let w = watchedAt[i], cats[i].lastUserMove > w { watchedAt[i] = nil }
            var s = FriendShare()
            s.mayTouch = (holder == nil || holder == i) && watchedAt[i] == nil
            s.otherTouching = (holder != nil && holder != i) || (watchedAt[i] != nil && now - touchedAt < Self.watchOn)
            s.yields = cats.count > 1 && i != leader
            s.come = holder != nil && holder != i
            s.other = nearestOther(i)
            s.steal = stealer == i
            s.gazeAt = gaze?.spots[i]
            if let pk = peek {
                s.peekAt = pk.spots[i]
                s.peekVia = peekVia(i, screens: screens)
            }
            if tune != nil {
                s.music = true
                s.come = false
                s.tuneAt = tuneSpots?[i]
            }
            if holder != i, let t = trailShare {
                s.trail = t.steer
                s.trailPace = t.pace
                s.trailWait = t.wait
                s.trailLook = t.look
            }
            s.hurry = holder.map { $0 != i && cats[$0].carryTrotting } ?? false
            if let pl = plan?[i] {
                s.playTo = pl.to
                s.playPace = pl.pace
                s.playLook = pl.look
                s.playWait = pl.wait
                s.playReady = pl.ready
            }
            if let st = strollShare?[i] {
                s.strollTo = st.to
                s.strollPace = st.pace
                s.strollWait = st.wait
                s.strollRest = st.rest
                s.strollLook = st.look
                s.strollSquare = bedSquare
            }
            if let tz = teaseShare?[i] {
                s.strollTo = tz.to
                s.strollPace = tz.pace
                s.strollWait = tz.wait
                s.strollBack = tz.back
                s.strollRest = tz.rest
                s.strollLook = tz.look
                s.pokeAt = tz.pokeAt
                s.pokeHeight = tz.pokeHeight
                s.poked = tz.poked
                s.pokedHiss = tz.hiss
                s.pokedMeow = tz.meow
                s.pokedSnooze = tz.snooze
            }
            if let b = bedTell, let elder, i == 1 - elder {
                s.bedAt = b.at
                s.bedFace = b.face
                s.bedCurl = b.curl
            }
            s.dodge = dodgeShare[i]
            s.rouse = cats.count == 2 && (cats[1 - i].wokeOnOwnAt.map { now - $0 >= Self.rouseAfter && now - $0 < Self.rouseAfter + 30 } ?? false)
            s.otherGoal = cats.count == 2 && cats[1 - i].mode == .chase ? cats[1 - i].chaseGoal : nil
            s.calm = (play?.calm ?? false) || stare != nil
            if let st = stare, cats[i].mode == .wander || cats[i].mode == .windUp {
                s.stareAt = pointer
                s.itch = now >= st.itchAt
            }
            if var ps = passing {
                // （待つ所はカーソル・兄の向きと一緒に動く＝取れない tick は前の所のまま・渡し始めたら動かさない）
                if cats[ps.from].pass == .idle, let spot = receiveSpot(for: ps.to, from: ps.from, pointer: pointer, screens: screens) { ps.spot = spot }
                passing = ps
                if ps.to == i { s.receiveAt = ps.spot }
                // 兄は今のチョンを終えたら前足を下ろして待ち、弟が待つ所に着いて構えたら、次の1回で弟の方へ渡す。
                if ps.from == i {
                    s.passTo = passSpot(to: ps.to, pointer: pointer)
                    s.passNow = ps.spot.map { floor(cats[ps.to].pose.position, $0) <= 6 && cats[ps.to].pose.action == .crouch } ?? false
                }
            }
            cats[i].share = s
            let before = (mode: cats[i].mode, moved: cats[i].lastUserMove)
            let out = cats[i].step(now: now, pointer: pointer, screens: screens)
            // （見ている方は触れない＝横取りの足踏み（windUp）の間に相手が触り終えても、ここで holder にならない）
            if holder == nil, Self.touching(out.mode), watchedAt[i] == nil { holder = i }
            // 足踏みを終えて走り出した＝次の tick から、この猫が触る（相手は外れてそばで見る）。
            if s.steal, before.mode == .windUp, out.mode == .chase, cats[i].lastUserMove == before.moved { stole = i }
            outs.append(out)
        }
        // 動かすのは1匹だけ（触っている猫）。ほかの猫には、その先を「自分が動かした」と同じに伝える。
        var warper: Int?
        if let h = holder, outs[h].warp != nil {
            warper = h
        } else if holder == nil {
            warper = outs.indices.first { outs[$0].warp != nil }
        }
        let warp = warper.flatMap { outs[$0].warp }
        if let warp {
            for i in cats.indices where i != warper { cats[i].sawWarp(warp) }
        }
        // 渡し終えた（カーソルが弟の前足の届く所の手前で止まった）・渡せない向きだった（前足は下りている）＝ここで替わる。
        if let ps = passing, cats[ps.from].pass == .done || cats[ps.from].pass == .refused {
            passing = nil
            let passed = cats[ps.from].pass == .done
            handOver(from: ps.from, to: ps.to, now: now)
            yields += 1
            if passed { passes += 1 }
            event = passed ? "譲る（\(ps.from)→\(ps.to)・チョンと渡す）" : "譲る（\(ps.from)→\(ps.to)）"
        }
        if let i = stole, let h = holder, h != i, cats[h].mode == .pushAway {
            handOver(from: h, to: i, now: now)
            steals += 1
            event = "横取り（\(h)→\(i)）"
        }

        // 目線だけで見る回の追いかけっこの途中で、カーソルが動いた（頭脳は追わずにいる）＝2匹そろってその場で目線だけで見る。
        if let p = play, p.calm, cats.contains(where: \.stirred), cats.allSatisfy({ $0.mode == .wander }) {
            play = nil
            nextPlay = now + Double.random(in: Self.playCooldown, using: &rng)
            let itchAt = now + Double.random(in: Self.stareTime, using: &rng)
            stare = (itchAt, itchAt + 5)
            stares += 1
            event = "カーソルが動いた→2匹そろって目線で見る"
        }

        // ウィンドウの上の縁から覗く：2匹が追っているカーソルを、上から小さいウィンドウへ入れた tick（乱数は引かない）。
        let moved = cats.map(\.lastUserMove).max() ?? lastMove
        // 始めるのは、2匹が追っているカーソルを、上から縁をまたいでウィンドウの中へ入れた時だけ＝前の tick のカーソルが縁の線より上で、その間の線が縁の横の幅の内で縁をまたいだ。
        // 2匹ともウィンドウの上側にいる時だけ（`cameFromAbove`＝縁へまっすぐ取り付ける・遅れていてもよい・横や下にいる猫がいたら覗かずにいつもどおり追う）。
        // （誰かが触っている間は始めない＝しがみつき（cling）でゆっくり動かされている間に、始めてすぐやめるを毎 tick くり返した）
        if moved > lastMove, peek == nil, tune == nil, !cats.contains(where: { Self.touching($0.mode) }),
           cats.allSatisfy({ [.chase, .notice].contains($0.mode) }),
           let from = lastPointer, let entry = Self.enteredFromTop(from: from, to: pointer, windows: windows),
           cats.allSatisfy({ Self.cameFromAbove($0.pose.position, window: entry.window) }),
           let spots = peekSpots(pointer: pointer, screens: screens, windows: windows) {
            peek = (spots.window, spots.spots, Array(repeating: nil, count: cats.count), now, nil)
            gaze = nil
            peeks += 1
            event = "ウィンドウの上の縁から覗く"
        }
        // 並んで眺める：止まっていたカーソルが動き出した時に、ときどき（2匹ともそれを見ていて・近くにいる時だけ）。
        // 兄はその場で、弟は兄の横（画面の上で左右の近い方）へ歩いて、2匹とも座って目で追う。
        if moved > lastMove {
            let quiet = moved - lastMove
            lastMove = moved
            let watching: Set<CatMode> = [.chase, .notice]
            // （動き出した tick は、触っていた猫も追う側に戻っている＝holder が外れるのは次の tick）
            if let elder, gaze == nil, peek == nil, tune == nil, quiet >= Self.gazeQuiet, !cats.contains(where: { Self.touching($0.mode) }),
               cats.allSatisfy({ watching.contains($0.mode) }),
               ![.walk, .trot, .run, .hop].contains(cats[elder].pose.action),
               floor(cats[0].pose.position, cats[1].pose.position) <= Self.gazeNear,
               Double.random(in: 0..<1, using: &rng) < Self.gazeChance {
                let y = 1 - elder
                let e = cats[elder].pose.position
                let side = cats[y].pose.position.x >= e.x ? Self.gazeSide : -Self.gazeSide
                let area = (screens.first { $0.contains(e) } ?? screens.first ?? .zero).insetBy(dx: 60, dy: 40)
                // （画面の端で寄せた所が兄に近すぎたら、反対の側へ）
                var spot = area.clamp(CGPoint(x: e.x + side, y: e.y))
                if floor(spot, e) < cats[y].tuning.friendGap { spot = area.clamp(CGPoint(x: e.x - side, y: e.y)) }
                var spots = cats.map(\.pose.position)
                spots[y] = spot
                gaze = (spots, now + Double.random(in: Self.gazeLength, using: &rng))
                gazes += 1
                event = "並んで眺める"
            }
        }
        if let g = gaze, let elder {
            let watching: Set<CatMode> = [.chase, .notice]
            if now - moved >= Self.gazeRelease || now >= g.until || cats.contains(where: { Self.touching($0.mode) })
                || !cats.allSatisfy({ watching.contains($0.mode) })
                || floor(cats[elder].pose.position, pointer) > Self.gazeFar {
                gaze = nil
            }
        }
        // 寝ている兄のしっぽの上下と、それを見ている弟の頭（描く側が骨に掛ける＝頭脳の姿勢には入れない）。
        if let b = beatNow, let elder {
            let young = 1 - elder
            outs[elder].pose.tailLift = b.lift
            let busy = !b.still || b.soon
            if busy { outs[elder].frameRate = max(outs[elder].frameRate, Self.beatRate) }
            if let w = bedWatch {
                outs[young].pose.watchLift = w.lift
                outs[young].pose.lookAt = w.tail
                if busy { outs[young].frameRate = max(outs[young].frameRate, Self.beatRate) }
            }
        }
        // ミュージックのウィンドウの中に並んで座っている猫の揺れの位相（描く側が頭と首に掛ける＝頭脳の姿勢には入れない）＝2π で2拍・弟は tuneLag 拍遅れる。
        if let t = tune, let sp = tuneSpots, let elder {
            for i in cats.indices where outs[i].pose.action == .sit && cats[i].pose.position.distance(to: sp[i]) <= 1 {
                let beats = (now - t.since) * t.tempo / 60 - (i == elder ? 0 : Self.tuneLag)
                outs[i].pose.groove = beats * .pi
                outs[i].frameRate = max(outs[i].frameRate, Self.grooveRate)
            }
        }
        lastPointer = warp ?? pointer
        return Output(cats: outs, warp: warp, warper: warper, frameRate: outs.map(\.frameRate).max() ?? 30, event: event)
    }

    /// カーソルが上の縁をまたいでウィンドウの中へ入った（前の tick の所→今の所の線が、いちばん前のウィンドウの縁の線を、縁の横の幅の内で越えた）＝
    /// そのウィンドウと、縁をまたいだ所。
    static func enteredFromTop(from: CGPoint, to: CGPoint, windows: [PeekWindow]) -> (window: CGRect, at: CGPoint)? {
        guard let w = windows.first(where: { $0.frame.contains(to) }) else { return nil }
        let f = w.frame
        guard from.y >= f.maxY, to.y < f.maxY else { return nil }
        let u = (from.y - f.maxY) / max(from.y - to.y, 0.001)
        let x = from.x + (to.x - from.x) * u
        return x >= f.minX && x <= f.maxX ? (f, CGPoint(x: x, y: f.maxY)) : nil
    }

    /// この猫がウィンドウの上側にいる（足元が縁の線より上・横はウィンドウの幅＋peekAboveSide の内）＝縁へまっすぐ取り付ける（遅れていてもよい）。
    static func cameFromAbove(_ p: CGPoint, window f: CGRect) -> Bool {
        p.y >= f.maxY && p.x >= f.minX - peekAboveSide && p.x <= f.maxX + peekAboveSide
    }

    /// 覗く所（2匹の時だけ）：カーソルの下のいちばん前のウィンドウが、その画面の面積の peekShare 以下で、上の縁の上に peekRoom の余白があり、
    /// カーソルに近い見えている縁の区間に2匹が並べる時だけ。足元＝前足の先（`CatTuning.peekTip`・手前向き）が縁の線に来る所・
    /// 2匹の真ん中はカーソルの真上（区間の端から peekMargin の内側へ寄せる）・弟は兄の横（今いる側）。
    private func peekSpots(pointer: CGPoint, screens: [CGRect], windows: [PeekWindow]) -> (window: CGRect, spots: [CGPoint])? {
        guard cats.count == 2, let elder, let w = windows.first(where: { $0.frame.contains(pointer) }) else { return nil }
        let f = w.frame
        guard let screen = screens.first(where: { $0.contains(CGPoint(x: f.midX, y: f.midY)) }) ?? screens.first(where: { $0.contains(pointer) }),
              f.width * f.height <= screen.width * screen.height * Self.peekShare,
              screen.maxY - f.maxY >= Self.peekRoom else { return nil }
        let right: CGFloat = cats[1 - elder].pose.position.x >= cats[elder].pose.position.x ? 1 : -1
        return edgeSpots(w, screen: screen, near: pointer.x, apart: Self.peekSide, right: right).map { (f, $0) }
    }

    /// 縁の上に2匹が並ぶ所（覗く）：見えている縁の区間（画面の内・2匹が並べる＝apart＋端の余白 peekMargin×2）のうち x0 にいちばん近い区間で、
    /// 2匹の真ん中は x0（区間の端から peekMargin の内側へ寄せる）・弟は兄の right の側・足元＝手前向き（−π/2）で前足の先（`CatTuning.peekTip`）が縁の線に来る所。
    private func edgeSpots(_ w: PeekWindow, screen: CGRect, near x0: CGFloat, apart: CGFloat, right: CGFloat) -> [CGPoint]? {
        guard let elder else { return nil }
        let f = w.frame
        let need = apart + 2 * Self.peekMargin
        let spans = w.edges.compactMap { e -> ClosedRange<CGFloat>? in
            let lo = max(e.lowerBound, f.minX, screen.minX), hi = min(e.upperBound, f.maxX, screen.maxX)
            return hi - lo >= need ? lo...hi : nil
        }
        func gap(_ e: ClosedRange<CGFloat>) -> CGFloat { e.contains(x0) ? 0 : min(abs(e.lowerBound - x0), abs(e.upperBound - x0)) }
        guard let span = spans.min(by: { gap($0) < gap($1) }) else { return nil }
        let half = apart / 2
        let mid = min(max(x0, span.lowerBound + Self.peekMargin + half), span.upperBound - Self.peekMargin - half)
        let young = 1 - elder
        var spots = cats.map(\.pose.position)
        for i in cats.indices {
            let t = cats[i].tuning
            let tip = floorOffset(screenHeading: -.pi / 2, forward: t.peekTip.forward, right: t.peekTip.right, tilt: t.floorTilt)
            let x = mid + (i == young ? right : -right) * half
            spots[i] = CGPoint(x: x - tip.dx, y: f.maxY - tip.dy - t.peekTip.up)
        }
        return spots
    }

    /// ミュージックのウィンドウの中に並んで座る所：
    /// 2匹の真ん中はウィンドウの真ん中・横の間 tuneSide・足元は真ん中から tuneDrop 下・弟は兄の right の側。
    /// ウィンドウが tuneRoom より小さい・真ん中がどの画面にも無い時は nil（座らない）。
    private func musicSpots(_ m: MusicEdge, right: CGFloat, screens: [CGRect]) -> [CGPoint]? {
        guard cats.count == 2, let elder else { return nil }
        let f = m.window.frame
        guard f.width >= Self.tuneSide + 2 * Self.tuneRoom.width, f.height >= Self.tuneRoom.height,
              screens.contains(where: { $0.contains(CGPoint(x: f.midX, y: f.midY)) }) else { return nil }
        return cats.indices.map { CGPoint(x: f.midX + ($0 == elder ? -right : right) * Self.tuneSide / 2, y: f.midY - Self.tuneDrop) }
    }

    /// 覗く所へ行く途中の所＝ウィンドウの上を横切らずに、横を回って縁の奥へ（縁の線より手前にいる時だけ）。
    /// ウィンドウの上・下（横の幅の内）にいる＝近い横（回る道が短い方・画面の内側）へ横に出る→横を縁の線の高さまで上る→縁に沿って覗く所へ。
    /// ウィンドウの横にいて、まっすぐ行くとウィンドウの上を通る＝その横を縁の線の高さまで上る。
    private mutating func peekVia(_ i: Int, screens: [CGRect]) -> CGPoint? {
        guard var pk = peek else { return nil }
        let via = Self.windowVia(cats[i].pose.position, to: pk.spots[i], window: pk.window, side: &pk.side[i], screens: screens)
        peek = pk
        return via
    }

    /// p から縁の上の spot へ、ウィンドウ f の上を横切らずに行く途中の所（nil＝まっすぐ行ってよい）・side＝回る側（決めたら保つ）。
    private static func windowVia(_ p: CGPoint, to spot: CGPoint, window f: CGRect, side: inout CGFloat?, screens: [CGRect]) -> CGPoint? {
        let band = Self.peekAround / 2
        // （足元が縁の線より上＝ウィンドウの上側にいる猫は、そのまま縁へ下りる・上る＝回らない。縁の線と覗く所の間にいた猫を
        //   横へ回らせると、縁のすぐ上からウィンドウの横まで行って戻ってきた）
        guard p.y < min(spot.y - 4, f.maxY) else {
            side = nil
            return nil
        }
        if p.x > f.minX - band, p.x < f.maxX + band {
            if side == nil {
                // （回る道の長さ＝横へ出る分＋横から覗く所までの分・画面の外へ出る側は選ばない）
                func cost(_ s: CGFloat) -> CGFloat {
                    let x = s < 0 ? f.minX - Self.peekAround : f.maxX + Self.peekAround
                    let off = !screens.contains { $0.minX + 30 <= x && x <= $0.maxX - 30 }
                    return abs(p.x - x) + abs(spot.x - x) + (off ? 1e6 : 0)
                }
                side = cost(-1) <= cost(1) ? -1 : 1
            }
            let x = side! < 0 ? f.minX - Self.peekAround : f.maxX + Self.peekAround
            return CGPoint(x: x, y: p.y)
        }
        // （横にいる＝まっすぐ行く道が縁の線の高さに来る所が、ウィンドウの幅の内なら回る）
        let u = (f.maxY - p.y) / max(spot.y - p.y, 1e-6)
        let x = p.x + (spot.x - p.x) * min(max(u, 0), 1)
        guard side != nil || (x > f.minX - band && x < f.maxX + band) else { return nil }
        side = p.x < f.midX ? -1 : 1
        return CGPoint(x: side! < 0 ? f.minX - Self.peekAround : f.maxX + Self.peekAround, y: spot.y)
    }

    /// 追いかけっこの段取り（猫ごとの向かう所・速さ・見る所・待つか）。していない時は nil。始める・入れ替わる・やめるもここで。
    private mutating func playPlan(now: Double, screens: [CGRect], event: inout String?)
        -> [(to: CGPoint, pace: CGFloat, look: CGPoint, wait: Bool, ready: Bool)]? {
        defer { lastTick = now }
        guard cats.count == 2, let elder else { return nil }
        let tilt = cats[0].tuning.floorTilt
        func floor(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, (a.y - b.y) / tilt) }
        // 目線だけで見ている間：うずうずし始めたら知らせる・2匹とも走り出した（散歩・足踏みでなくなった）らおしまい。
        if let st = stare {
            if now >= st.itchAt, (lastTick ?? now) < st.itchAt { event = "うずうず→走り出す" }
            if now > st.end || !cats.contains(where: { $0.mode == .wander || $0.mode == .windUp }) { stare = nil }
            return nil
        }
        // カーソルが動いて頭脳が気づいた（散歩から出た）・どちらかが触っている＝すぐやめる（2匹とも頭脳どおり追う）。
        if play != nil, holder != nil || cats.contains(where: { $0.mode != .wander }) {
            play = nil
            nextPlay = now + Double.random(in: Self.playCooldown, using: &rng)
            playBreaks += 1
            event = "カーソルが動いた→2匹とも追う"
            return nil
        }
        let a = cats[0].pose.position, b = cats[1].pose.position
        if play == nil {
            // （弟が疲れて休んでいる・兄が戻っている間は始めない）
            guard holder == nil, now >= nextPlay, cats.allSatisfy(\.freeToPlay), tired == nil, visit == nil, tease == nil, nudge == nil else {
                playAt = nil
                return nil
            }
            // （散歩で離れていたら、その時刻の後で近くを通りかかった時に始める）
            if playAt == nil { playAt = now + Double.random(in: Self.playDelay, using: &rng) }
            // （近すぎる時も始めない＝追う方が構えた所で、すぐ相手に重なる）
            guard now >= playAt!, floor(a, b) <= Self.playNear, floor(a, b) >= cats[0].tuning.friendGap else { return nil }
            playAt = nil
            let chaser = Double.random(in: 0..<1, using: &rng) < Self.elderChases ? elder : 1 - elder
            let ready = now + Double.random(in: Self.startReady, using: &rng)
            play = Play(chaser: chaser, legsLeft: Int.random(in: Self.playLegs, using: &rng), waitUntil: ready,
                        fleeAfter: now + Self.fleeNotice, calm: Double.random(in: 0..<1, using: &rng) < Self.stareChance,
                        last: [a, b])
            plays += 1
            event = "追いかけっこ（\(chaser == elder ? "兄" : "弟")が追う）"
        }
        var p = play!
        // おしまい＝その場で向き合って息をつく→散歩へ戻る。
        if let end = p.endUntil {
            if now >= end {
                play = nil
                nextPlay = now + Double.random(in: Self.playCooldown, using: &rng)
                return nil
            }
            return restPlan(p, now: now)
        }
        var c = p.chaser, r = 1 - c
        // 捕まえた・追いきれない＝入れ替わる（捕まった方が構えてから追う＝先に逃げさせる）。区切りを使いきったらおしまい。
        // 捕まえる＝追う方の鼻先が相手のお尻に届く間（床の上 friendGap × catchGap）まで寄った時。
        // 捕まった方は逃げていた勢いのまま滑って止まってから振り向く（`skid`）＝追う方が勢いで寄る分を、捕まった方が離れる分で受ける（重ならない）。
        // ⚠️ 前は「追う方が今の速さから止まりきる分」だけ手前で捕まえて、捕まった方はその場でピタッと止まっていた＝交代した時の間が床の上で
        // 中央 189pt・最大 228pt（弟が追った回・画面の上 最大 155pt）＝鼻先がお尻に届く約 100pt より体の半分〜1体ぶん手前。
        let dt = now - (lastTick ?? now)
        let vel = (0..<2).map { i in dt > 0 ? CGVector(dx: (cats[i].pose.position.x - p.last[i].x) / dt, dy: (cats[i].pose.position.y - p.last[i].y) / dt) : .zero }
        p.last = cats.map(\.pose.position)
        // 速さ：追う方はいちばん速い足の運び（走る猫は走りに入る速さの少し上・走らない猫はいちばん速い速足）・逃げる方は追いつける速さまで。
        func top(_ t: CatTuning) -> CGFloat { t.runs ? t.runAbove + 20 : t.runSpeed }
        func paces(_ c: Int) -> (chase: CGFloat, flee: CGFloat) {
            let chase = top(cats[c].tuning)
            return (chase, min(top(cats[1 - c].tuning), chase * Self.fleeShare))
        }
        let gapNow = floor(cats[c].pose.position, cats[r].pose.position)
        // 追う方は構えて待ち、相手が離れたら走り出す（速い方が追う時は、追いつくまでが短すぎないように、相手がもっと離れるまで待つ）。
        if p.chaseFrom == nil, now >= p.waitUntil {
            let pc = paces(c)
            let want = min(Self.headMax, cats[c].tuning.friendGap * Self.catchGap + (pc.chase - pc.flee) * Self.legAim)
            if gapNow >= want || now >= p.waitUntil + Self.headWait { p.chaseFrom = now }
        }
        let caught = p.chaseFrom != nil && gapNow <= cats[c].tuning.friendGap * Self.catchGap
        if caught || now - (p.chaseFrom ?? now) > Self.legMax {
            // （捕まった方＝逃げていた方は、その速さから止まりきるまで、逃げていた向きへ滑る）
            let vr = vel[r], vs = hypot(vr.dx, vr.dy)
            let skidTime = Double(vs / cats[r].tuning.braking)
            p.skid = vs > 1 ? (r, now + skidTime, CGPoint(x: cats[r].pose.position.x + vr.dx / vs * 400, y: cats[r].pose.position.y + vr.dy / vs * 400)) : nil
            p.legsLeft -= 1
            if p.legsLeft <= 0 {
                p.endUntil = now + (p.skid.map { $0.until - now } ?? 0) + Double.random(in: Self.playRest, using: &rng)
                play = p
                event = "追いかけっこおしまい"
                return restPlan(p, now: now)
            }
            (c, r) = (r, c)
            p.chaser = c
            p.waitUntil = max(now, p.skid?.until ?? now) + Double.random(in: Self.tagPause, using: &rng)
            p.chaseFrom = nil
            p.fleeAfter = now
            p.fleeTo = nil
            p.fleePicked = -.infinity
            p.bolt = nil
            playSwaps += 1
            event = "入れ替わる（\(c == elder ? "兄" : "弟")が追う\(caught ? "" : "・追いきれない")）"
        }
        let cp = cats[c].pose.position, rp = cats[r].pose.position
        var (chasePace, fleePace) = paces(c)
        // 追う方は、追いつく間際に寄る速さ（相手との間が縮む速さ）を、捕まえる所で `catchClose` まで落ちる速さに抑える（画面の上の距離で減速）
        // ＝捕まえた時の勢いが小さい＝鼻先がお尻に届くまで寄っても重ならない。逃げる方が離れていく速さはその上に足す（追いつける）。
        if p.chaseFrom != nil {
            let line = CGVector(dx: rp.x - cp.x, dy: rp.y - cp.y), ls = max(hypot(line.dx, line.dy), 1e-3)
            let away = max(0, (vel[r].dx * line.dx + vel[r].dy * line.dy) / ls)
            let rest = max(0, gapNow - cats[c].tuning.friendGap * Self.catchGap) * ls / max(gapNow, 1e-3)
            chasePace = min(chasePace, away + sqrt(Self.catchClose * Self.catchClose + 2 * cats[c].tuning.braking * rest))
        }
        // （しっぽをチョンチョンされて走り出した兄は、はじめはいちばん速い足の運びで逃げる）
        if let b = p.bolt {
            if now < b { fleePace = top(cats[r].tuning) } else { p.bolt = nil }
        }
        // 逃げる所：相手から遠く・今の向きから大きく曲がらない所・画面の真ん中寄り。
        // 着いた・少したったら決め直す。端へ向かう所は縁へ押し込まずに点を下げる（`fleeEdge` より端に近いほど・`fleeCenter`＝真ん中から離れるほど）
        // ＝端に近づいたら内側へ折り返す。⚠️ 前は長いまま画面の内側の縁（端から 90/70pt）へ押し込んでいた＝逃げた先の 14〜20% が縁ちょうどで、端沿いを逃げた。
        // 道は弧＝出だしが弦から `fleeArc` 開く・曲がる側は乱数（もう片側は少し点を下げる）。
        // 曲がる分は弧の出だしの向きで数える＝前の弧からなめらかにつながる。ときどき（`fleeCutChance`）切り返す＝今の向きから `fleeCut` の幅で横へ曲がる向きへ、まっすぐ駆け出す。
        if now >= p.fleeAfter, p.fleeTo.map({ floor(rp, $0) < Self.fleeArrive }) ?? true || now - p.fleePicked > Self.fleeRepick {
            let screen = screens.first { $0.contains(rp) } ?? screens.first ?? .zero
            let area = screen.insetBy(dx: 90, dy: 70)
            let mid = CGPoint(x: screen.midX, y: screen.midY)
            let yaw = floorYaw(screenHeading: cats[r].pose.heading, tilt: tilt)
            // （逃げ始め＝捕まった直後は相手の方を向いている＝曲がる分を数えずに、まっすぐ離れる向きへ・その場で向き直ってから）
            let first = p.fleeTo == nil
            let arc = CGFloat.random(in: Self.fleeArc, using: &rng)
            let side: CGFloat = Bool.random(using: &rng) ? 1 : -1
            let cut = !first && Double.random(in: 0..<1, using: &rng) < Self.fleeCutChance
            let gap = cats[c].tuning.friendGap * Self.catchGap * 1.5
            let start = floor(rp, cp)
            // （しっぽをチョンチョンされて走り出した兄の逃げ始め＝弟は兄のすぐそばで兄を見ている＝床の上で離れていても、画面の上で弟の体の前を
            //   横切る道は選ばない）
            let bolting = first && p.bolt != nil
            let ch = cats[c].pose.heading
            let startGap = bolting ? Self.bodyGap(rp, cats[r].pose.heading, cp, ch, tilt: tilt) : 0
            var best: (spot: CGPoint, bend: CGFloat, score: CGFloat)?
            for k in 0..<24 {
                let f = CGFloat(k) / 24 * 2 * .pi
                let spot = area.clamp(rp + floorStep(screenHeading: atan2(sin(f) * tilt, cos(f)), length: Self.fleeLength, tilt: tilt))
                let chord = floor(rp, spot)
                // （切り返し＝弧にせず、弦そのものを曲げてまっすぐ駆け出す＝⚠️ 弧の出だしで数えると、弧が戻る側へふくらんで向きがほとんど変わらなかった）
                for s in first || cut ? [CGFloat(0)] : [side, -side] {
                    // 弧のふくらみ（床の上）＝出だしが弦から arc 開く・弦の向き f（clamp で縮んだら縮んだ弦の向き）
                    let bend = s * tan(arc) * chord / .pi
                    let fx = spot.x - rp.x, fy = (spot.y - rp.y) / tilt
                    let lead = atan2(fy, fx) + s * arc
                    let turn = abs(angleDifference(lead, yaw))
                    let bendCost = first ? 0 : cut ? 400 * (max(0, Self.fleeCut.lowerBound - turn) + max(0, turn - Self.fleeCut.upperBound)) : 60 * turn
                    // 弧の途中も端から離す・画面の外へ出る弧は選ばない
                    var edge = CGFloat.infinity, closest = CGFloat.infinity, inside = true, crosses = false
                    for i in 1...8 {
                        let q = Self.arcPoint(from: rp, to: spot, bend: bend, at: CGFloat(i) / 8, tilt: tilt)
                        if !screen.insetBy(dx: 30, dy: 20).contains(q) { inside = false }
                        edge = min(edge, q.x - screen.minX, screen.maxX - q.x, q.y - screen.minY, screen.maxY - q.y)
                        closest = min(closest, floor(q, cp))
                        if bolting {
                            let g = Self.bodyGap(q, atan2(spot.y - rp.y, spot.x - rp.x), cp, ch, tilt: tilt)
                            if g < Self.teaseBackClear, g < startGap { crosses = true }
                        }
                    }
                    let wall = Self.fleeWall * max(0, Self.fleeEdge - edge)
                    // （逃げる道が追う方のそばを通る所は選ばない＝⚠️ 真ん中寄りを選ぶと、捕まった直後に構えている相手の横を走り抜けた・CatSim R seed 39）
                    // （今いる所がいちばん近い道＝離れる道は数えない＝始めから相手のそばにいても、離れる向きは選べる）
                    let near = (closest < start && closest < gap) || crosses ? CGFloat(10_000) : 0
                    let other = s != 0 && s == -side ? Self.fleeOtherSide : 0
                    let score = floor(spot, cp) + 0.5 * chord - bendCost - wall - near - Self.fleeCenter * floor(spot, mid)
                        - other - (inside ? 0 : 5_000)
                    if score > best?.score ?? -.infinity { best = (spot, bend, score) }
                }
            }
            p.fleeTo = best?.spot
            p.fleeFrom = rp
            p.fleeBend = best?.bend ?? 0
            p.fleePicked = now
            if cut { playCuts += 1 }
        }
        play = p
        var plan = [(to: CGPoint, pace: CGFloat, look: CGPoint, wait: Bool, ready: Bool)](repeating: (.zero, 0, .zero, true, false), count: 2)
        plan[c] = p.chaseFrom == nil ? (cp, 0, rp, true, true) : (rp, chasePace, rp, false, false)
        if let k = p.skid, k.cat == c, now < k.until { plan[c] = (k.to, 0, rp, false, false) }
        plan[r] = now < p.fleeAfter || p.fleeTo == nil ? (rp, 0, cp, true, false) : (fleeAim(p, rp, tilt: tilt), fleePace, cp, false, false)
        return plan
    }

    /// おしまい＝その場で向き合って息をつく（捕まった方は滑って止まってから）。
    private func restPlan(_ p: Play, now: Double) -> [(to: CGPoint, pace: CGFloat, look: CGPoint, wait: Bool, ready: Bool)] {
        let a = cats[0].pose.position, b = cats[1].pose.position
        var plan: [(to: CGPoint, pace: CGFloat, look: CGPoint, wait: Bool, ready: Bool)] = [(a, 0, b, true, false), (b, 0, a, true, false)]
        if let k = p.skid, now < k.until { plan[k.cat] = (k.to, 0, plan[k.cat].look, false, false) }
        return plan
    }

    /// 逃げる弧の上で今狙う所＝決めた所→逃げる所の弦へ落とした所から `fleeLead` 先の弧の上（逃げる所に届いたら逃げる所）。
    /// 頭脳の散歩の `wanderAim` と同じ作り（頭脳は言われた所へ止まらずに向かうだけ）。
    private func fleeAim(_ p: Play, _ rp: CGPoint, tilt: CGFloat) -> CGPoint {
        guard let to = p.fleeTo else { return rp }
        guard p.fleeBend != 0, let a = p.fleeFrom else { return to }
        let ax = to.x - a.x, ay = (to.y - a.y) / tilt
        let l = hypot(ax, ay)
        guard l > Self.fleeLead else { return to }
        let u = ((rp.x - a.x) * ax + (rp.y - a.y) / tilt * ay) / (l * l)
        let v = max(0, u) + Self.fleeLead / l
        return v >= 1 ? to : Self.arcPoint(from: a, to: to, bend: p.fleeBend, at: v, tilt: tilt)
    }

    /// 弧の上の点（v＝0 決めた所〜1 逃げる所・床の上で弦の左へ bend×sin(π·v)＝頭脳の `bendPoint` の山1つと同じ形）。
    private static func arcPoint(from a: CGPoint, to b: CGPoint, bend: CGFloat, at v: CGFloat, tilt: CGFloat) -> CGPoint {
        let ax = b.x - a.x, ay = (b.y - a.y) / tilt
        let l = max(hypot(ax, ay), 1e-3)
        let side = bend * sin(.pi * v)
        return CGPoint(x: a.x + ax * v - ay / l * side, y: a.y + (ay * v + ax / l * side) * tilt)
    }

    /// 自由行動の間も2匹は一緒にいる：
    /// 散歩の行き先は兄が決め（頭脳のふだんの散歩）、弟は兄の通った道の少し後ろをついて歩く・兄が休んだら（飽きて立っている間も）そばで休む。
    /// 性格の差＝弟は兄より遅く歩き、離されたら速足で間を詰める・ときどき疲れてその場で休む・
    /// 弟が休んでいる間に兄がだいぶ離れたら、兄は振り返って弟の所へ戻る（どうしたの？）。
    /// 猫ごとに渡すもの（向かう所・速さ・待つか・休み方・見る所）。nil＝その猫には渡さない（兄＝ふだんの散歩・弟＝自分で散歩する）。
    private mutating func strollPlan(now: Double, screens: [CGRect], event: inout String?)
        -> [(to: CGPoint, pace: CGFloat, wait: Bool, rest: CatAction?, look: CGPoint?)?]? {
        let dt = now - (strollTick ?? now)
        strollTick = now
        guard cats.count == 2, let elder, holder == nil, play == nil, stare == nil, gaze == nil, tease == nil, nudge == nil,
              cats[1 - elder].freeToPlay, cats[elder].freeToPlay || cats[elder].mode == .bored else {
            stroll = nil
            lounge = nil
            linger = nil
            tired = nil
            visit = nil
            teaseHold = nil
            teaseLeave = nil
            catchingUp = false
            lagShare = nil
            return nil
        }
        let young = 1 - elder
        let e = cats[elder].pose.position, w = cats[young], wt = w.tuning, y = w.pose.position
        let tilt = cats[0].tuning.floorTilt
        func floor(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, (a.y - b.y) / tilt) }
        var plans = [(to: CGPoint, pace: CGFloat, wait: Bool, rest: CatAction?, look: CGPoint?)?](repeating: nil, count: 2)
        // 遠くから兄の所へ行く・離されて間を詰める時は速足で（走らない猫はいちばん速い速足・走る猫は走りに入らない速さまで）。
        let hurried = wt.runs ? (wt.trotAbove + wt.runAbove) / 2 : wt.runSpeed

        // しっぽをチョンチョンされて威嚇・にゃーした兄＝少し立ってから、弟から離れる向きへ歩く（着いたら・打ち切りで、ふだんの散歩へ）。弟はその場で兄を見る。
        if let lv = teaseLeave {
            if !cats[elder].freeToPlay || now > lv.until || (now >= lv.from && e.distance(to: lv.spot) <= 2) {
                teaseLeave = nil
            } else {
                if now >= lv.from { plans[elder] = (lv.spot, cats[elder].tuning.wanderSpeed.upperBound, false, .stand, nil) }
                plans[young] = (y, 0, true, nil, e)
                return plans
            }
        }

        // 兄が振り返って弟の所へ戻る（弟が疲れてしばらく休んでいて、だいぶ離れたら＝休む1回に1回だけ決める）。
        if var tr = tired, !tr.decided, visit == nil, cats[elder].freeToPlay, now - tr.since > Self.returnRested,
           floor(e, y) > Self.returnFar, e.distance(to: y) > Self.returnFarScreen {
            tr.decided = true
            tired = tr
            // （行く所＝弟のそばの休む所を先に取る＝画面の端で取れなければ戻らない）
            let spot = loungeSpot(near: y, from: e, gap: wt.friendGap * Self.loungeGap, side: wt.friendGap * Self.loungeSide, screens: screens)
            if Double.random(in: 0..<1, using: &rng) < Self.returnChance, spot != e {
                visit = (e, nil, spot, nil)
                returns += 1
                event = "兄が振り返って弟の所へ戻る"
            }
        }
        if var v = visit {
            let et = cats[elder].tuning
            if v.lookUntil == nil {
                // 止まる（歩いていた勢いのまま、その所で）
                if e.distance(to: v.stop) <= 2 { v.lookUntil = now + Double.random(in: Self.visitLook, using: &rng) }
                plans[elder] = (v.stop, et.wanderSpeed.lowerBound, false, .stand, y)
            }
            if let look = v.lookUntil {
                if now < look {
                    // 振り返る＝その場で足を踏み替えて弟の方へ向き直る
                    plans[elder] = (e, 0, true, nil, y)
                } else if v.leaveAt == nil {
                    let spot = v.spot ?? e
                    if e.distance(to: spot) <= 2 {
                        v.leaveAt = now + Double.random(in: Self.visitStay, using: &rng)
                        returnsArrived += 1
                        event = "兄が弟のそばに来た（どうしたの？）"
                    }
                    plans[elder] = (spot, et.wanderSpeed.upperBound, false, .stand, y)
                }
                if let leave = v.leaveAt {
                    // 着いた＝弟の方を向いて見る→戻るのをやめると、弟もそこで起きる（兄はまた散歩へ・弟は少し休んでから後を追う）。
                    if now >= leave {
                        visit = nil
                        tired = nil
                        walked = 0
                        tireAt = nil
                        plans[elder] = nil
                    } else {
                        plans[elder] = (e, 0, true, nil, y)
                    }
                }
            }
            if visit != nil { visit = v }
        }
        // 弟が疲れて休んでいる（兄が戻ってくる間は、兄が着いて見ている間まで休んだまま）。
        if let tr = tired, visit == nil, now >= tr.until {
            tired = nil
            walked = 0
            tireAt = nil
        }
        if var tr = tired {
            // 兄が着いて弟と同じ動きで休み始めた＝弟は少しして別の動きへ（散歩の道が長くなって疲れる回が増え、並んで座るのが増えた）。
            let other = cats[elder].pose.action
            if other == tr.rest, tiredSwap == nil { tiredSwap = now + Double.random(in: Self.loungeMatch, using: &rng) }
            if other != tr.rest { tiredSwap = nil }
            if let at = tiredSwap, now >= at {
                tr.rest = Self.tiredRests.filter { $0 != other }.randomElement(using: &rng) ?? .groom
                tired = tr
                tiredSwap = nil
            }
            plans[young] = (tr.spot, wt.wanderSpeed.lowerBound, false, tr.rest, e)
            return plans
        }
        tiredSwap = nil

        // 兄が散歩の区切りで座る少し前（1区切りに1回だけ決める）＝ときどき、このひと休みで兄のしっぽをチョンチョンする。
        // する回は、兄が横向きに座って、弟が追いつくまで休んだまま待つ（追いついたら teasePlan へ）。
        // （⚠️ 前は兄が座って休んでいる所に弟が来た時に決めていた＝兄が画面の上下を向いて座ると、しっぽの先が兄の真上・真下に来て弟の立つ所が取れず
        //   （決めた回の約6割）、兄の休みも 2〜8 秒で弟が来る前に立つ＝寝るまで放っておいても 30 回のうち 12 回しか出なかった）
        let et = cats[elder]
        // （カーソルを端まで押し終えた直後の休憩ではしない）
        let sleepAt = et.drowsyAt
        if teaseHold == nil, tired == nil, visit == nil, et.freeToPlay, let goal = et.strollGoal, floor(e, goal) <= Self.teaseAhead,
           teaseAsked.map({ floor($0, goal) > Self.loungeMoved }) ?? true,
           now - touchedAt >= Self.teaseAfterPlay, now + Self.teaseTime < sleepAt {
            teaseAsked = goal
            if now >= nextTease, Double.random(in: 0..<1, using: &rng) < Self.teaseChance,
               let seat = sideSeat(from: e, heading: et.pose.heading, goal: goal, screens: screens) {
                teaseHold = (seat, Self.teaseSeats.randomElement(using: &rng) ?? .sit, now + Self.teaseWait, true)
            }
        }
        if teaseHold == nil, cats[elder].freeToPlay, cats[elder].strolling, visit == nil {
            let r = trailPlan(stroll, leader: elder, now: now, back: Self.strollBack, aside: Self.strollAside, look: e,
                              hurry: false, screens: screens)
            stroll = r.trail
            // 兄が歩き出しても、休んでいた弟はすぐには立たない（同じ時に動かない）＝少し休んだままでいてから後を追う。
            if let l = lounge, !CatAction.gaits.contains(w.pose.action) {
                let until = linger ?? now + Double.random(in: Self.loungeLinger, using: &rng)
                linger = until
                if now < until {
                    plans[young] = (y, 0, l.rest == nil, l.rest, e)
                    return plans
                }
            }
            lounge = nil
            linger = nil
            // 弟は兄より遅く歩く（兄の今の速さの lagShare 倍・弟のふだんの散歩の速さの内側）・離されたら速足で間を詰める。
            let share = lagShare ?? CGFloat.random(in: Self.strollSlower, using: &rng)
            lagShare = share
            let own = min(wt.wanderSpeed.upperBound, max(wt.wanderSpeed.lowerBound * 0.7, r.trail.pace * share))
            // （兄との間そのもので見る＝兄が向きを折り返すと、道の上で離された分は近くても大きく出る＝⚠️ 兄のすぐそばで速足に入り、
            // 直後に座った兄の横を勢いのまま通り過ぎた）
            let back = wt.friendGap * Self.strollBack, d = floor(y, e)
            if !catchingUp, r.behind > Self.strollLag, d > back + Self.strollLag {
                catchingUp = true
                catchUps += 1
                event = "弟が速足で間を詰める"
            } else if catchingUp, r.behind < Self.strollCaught || d < back * 1.05 {
                catchingUp = false
            }
            // 弟が兄の行く手側にいる＝兄が通り過ぎるまで待つ（兄の後ろへ回り込もうと、兄の方へ向かって歩かない）。
            let yaw = floorYaw(screenHeading: cats[elder].pose.heading, tilt: tilt)
            let ahead = (y.x - e.x) * cos(yaw) + (y.y - e.y) / tilt * sin(yaw) > 0
            // （兄の通り道の真ん前で待つ＝兄がそのまま弟を突っ切る＝横へよけてから待つ（兄の向きの横・弟のいる側へ）
            //   ＝前からの穴：兄が行き先を決めた時は弟がまだ歩いていて、その後の所で待った）
            if ahead, cats[elder].strolling {
                let fx = y.x - e.x, fy = (y.y - e.y) / tilt
                let fwd = fx * cos(yaw) + fy * sin(yaw), lat = -fx * sin(yaw) + fy * cos(yaw)
                let lane = wt.friendGap * Self.strollAsideLane
                if fwd < wt.friendGap * Self.strollAsideAhead, abs(lat) < lane {
                    let side: CGFloat = lat >= 0 ? 1 : -1
                    let push = lane - abs(lat) + 10
                    let to = CGPoint(x: y.x - sin(yaw) * side * push, y: y.y + cos(yaw) * side * push * tilt)
                    let flip = CGPoint(x: y.x + sin(yaw) * side * (lane + abs(lat) + 10), y: y.y - cos(yaw) * side * (lane + abs(lat) + 10) * tilt)
                    let onScreen = { (q: CGPoint) in screens.contains(where: { $0.insetBy(dx: 30, dy: 20).contains(q) }) }
                    if let spot = [to, flip].first(where: onScreen) {
                        plans[young] = (spot, wt.wanderSpeed.upperBound, false, .stand, e)
                        return plans
                    }
                }
            }
            let wait = r.wait || ahead
            // 疲れ＝歩いた秒（間を詰める速足は倍）。超えたら、その場で休む（間を詰めている最中は、詰め終わってから）。
            if !wait, CatAction.gaits.contains(w.pose.action) {
                walked += dt * (catchingUp ? 2 : 1)
                let at = tireAt ?? Double.random(in: Self.tireAfter, using: &rng)
                tireAt = at
                if walked >= at, !catchingUp {
                    let rest = Self.tiredRests.randomElement(using: &rng) ?? .sit
                    tired = (y, rest, now, now + Double.random(in: Self.tiredRest, using: &rng), false)
                    tiredRests += 1
                    event = "弟が疲れて休む"
                    plans[young] = (y, wt.wanderSpeed.lowerBound, false, rest, e)
                    return plans
                }
            }
            // （詰める速さは兄の後ろの所までの残りで落とす＝⚠️ 上下へ速足で詰めている所で兄が着いて座り、止まりきれずに兄の 43pt まで寄った）
            let rush = min(hurried, own + Self.strollEase * max(0, d - back))
            plans[young] = (r.steer, catchingUp ? max(rush, min(r.pace, own)) : min(r.pace, own), wait, nil, e)
            return plans
        }
        stroll = nil
        linger = nil
        lagShare = nil
        catchingUp = false
        if lounge.map({ floor($0.elderAt, e) > Self.loungeMoved }) ?? true {
            // （もう兄のそばにいれば、その場で休む＝わざわざ兄の前を横切って回り込まない。
            // 画面の上で横に離れている時だけ＝斜め前・斜め後ろは床の上で離れていても、画面の上では重なって見える）
            let d = floor(y, e)
            let stay = Self.loungeStay.contains(d / wt.friendGap) && abs(y.x - e.x) >= wt.friendGap * Self.loungeSide
            lounge = (stay ? y : loungeSpot(near: e, from: y, gap: wt.friendGap * Self.loungeGap,
                                            side: wt.friendGap * Self.loungeSide, screens: screens), nil, e, nil, 0)
        }
        // ちょっかいを出すと決めたひと休み＝兄は横向きに座る所へ歩いて座り、座って teaseSettle 秒たって弟が teaseNear まで来たら始める（次の tick から teasePlan）。
        if var h = teaseHold {
            let seated = e.distance(to: h.seat) <= 2 && et.pose.action == h.rest && et.pose.actionTime >= Self.teaseSettle
            // （やめる＝兄が散歩でなくなった・待ちきれない・もうすぐ寝に行く（寝に行く間は strollTo で止めておけない））
            if et.mode != .wander || !et.freeToPlay || now > h.until || (h.tease && now + Self.teaseTime >= sleepAt) {
                teaseHold = nil
            } else if h.tease, seated, floor(y, e) <= Self.teaseNear {
                let tail = et.tuning.tailPoint(at: e, heading: et.pose.heading)
                if let way = teaseSpot(tip: tail.floor, elder: e, from: y, tuning: wt, screens: screens) {
                    teaseHold = nil
                    let want = Int.random(in: Self.teaseWant, using: &rng)
                    // （反応は乱数1つを割る＝威嚇 teaseHissChance・にゃー teaseMeowChance・残りは走り出す）
                    let react = Double.random(in: 0..<1, using: &rng)
                    tease = Tease(tip: tail.floor, height: tail.height, spot: way.spot, via: way.via, elderAt: e,
                                  want: want, hitsFrom: w.pokes, hiss: react < Self.teaseHissChance,
                                  meow: react >= Self.teaseHissChance && react < Self.teaseHissChance + Self.teaseMeowChance, until: now + Self.teaseTime)
                    teases += 1
                    event = "弟が兄のしっぽをチョンチョンしに行く"
                } else {
                    // （弟の立つ所が取れない＝ちょっかいは出さずに、ふつうに少し休んでから散歩へ戻る）
                    h.tease = false
                    h.until = now + Double.random(in: Self.teaseGiveUp, using: &rng)
                    teaseHold = h
                }
            }
            // 兄は座る所へ歩いて、休んだまま（弟が来るのに気づかない＝見る先は無し）。
            if let h = teaseHold { plans[elder] = (h.seat, et.tuning.wanderSpeed.lowerBound, false, h.rest, nil) }
        }
        var l = lounge!
        let pace = floor(y, l.spot) > Self.strollFar ? hurried : wt.wanderSpeed.upperBound
        if l.rest == nil {
            // 着くまでは歩くだけ（休み方は着いてから）・着いたら少し立って兄を見てから休む（兄と同じ時に座らない）。
            guard y.distance(to: l.spot) <= 2 else {
                plans[young] = (l.spot, pace, false, .stand, e)
                return plans
            }
            if l.settleAt == nil { l.settleAt = now + Double.random(in: Self.loungeSettle, using: &rng) }
            if now < l.settleAt! {
                lounge = l
                plans[young] = (l.spot, pace, true, nil, e)
                return plans
            }
        }
        // 兄が弟と同じ動きに替えた（兄は自分で休み方を替える）＝弟は少しして別の動きへ（同じ動きのまま並んで休まない）。
        if let r = l.rest, cats[elder].pose.action == r, l.changeAt > now + Self.loungeMatch.upperBound {
            l.changeAt = now + Double.random(in: Self.loungeMatch, using: &rng)
        }
        if l.rest == nil || now >= l.changeAt {
            let other = cats[elder].pose.action
            let pick = Self.loungeRests.filter { $0 != other && $0 != l.rest }
            l.rest = pick.randomElement(using: &rng) ?? .sit
            l.changeAt = now + Double.random(in: Self.loungeChange, using: &rng)
        }
        lounge = l
        plans[young] = (l.spot, pace, false, l.rest, e)
        return plans
    }

    /// 寝るまわり（`bed` の説明）＝兄が寝に行く・寝ている間の弟の動き（していない時は nil）。tell＝弟に寝に行かせる tick の寝る所と向き。
    /// 乱数は兄が寝た時の1回だけ（寝る所を決める分かれ目の中）。
    private mutating func bedPlan(now: Double, screens: [CGRect], tell: inout (at: CGPoint, face: CGFloat, curl: Bool)?, event: inout String?)
        -> [(to: CGPoint, pace: CGFloat, wait: Bool, rest: CatAction?, look: CGPoint?)?]? {
        guard cats.count == 2, let elder, holder == nil, play == nil, tease == nil, nudge == nil, gaze == nil, stare == nil else {
            bed = nil
            return nil
        }
        let young = 1 - elder
        let E = cats[elder], Y = cats[young]
        // （寝た tick はまだ寝姿になっていない＝寝姿の幅が測れない＝次の tick から）
        let lying = E.asleep && E.pose.action.posture == .lying
        guard Y.mode == .wander, E.bedBound || lying else {
            bed = nil
            return nil
        }
        let e = E.pose.position, y = Y.pose.position, wt = Y.tuning
        var plans = [(to: CGPoint, pace: CGFloat, wait: Bool, rest: CatAction?, look: CGPoint?)?](repeating: nil, count: 2)
        // 兄が寝に行く間（歩く・ふみふみ・向き直る）＝弟はその場で兄を見て待つ（座っていたら座ったまま）。
        guard lying else {
            plans[young] = (y, 0, true, nil, e)
            return plans
        }
        if bed == nil {
            let face = E.pose.heading + CGFloat.random(in: -Self.bedFaceJitter...Self.bedFaceJitter, using: &rng)
            let snuggle = Double.random(in: 0..<1, using: &rng) < Self.bedSnuggle
            let edge = CGFloat.random(in: snuggle ? Self.snuggleEdge : Self.bedEdge, using: &rng)
            let dy = CGFloat.random(in: -5...5, using: &rng)
            let lag = Double.random(in: Self.bedLag, using: &rng)
            let rest = Self.bedRests.randomElement(using: &rng) ?? .sit
            // 弟の寝姿の幅＝丸まる（向きは手前から curlBedSpread の内）・棒寝・うつ伏せ寝もある猫は、その幅も合わせた広い方。
            let curl = -.pi / 2 + min(wt.curlBedSpread, max(-wt.curlBedSpread, angleDifference(face, -.pi / 2)))
            var ys = Self.sleepSpan(.sleep, heading: curl)
            if !snuggle, wt.sleepsFlat || wt.sleepsProne {
                let f = Self.sleepSpan(.sleepFlat, heading: face)
                ys = (min(ys.left, f.left), max(ys.right, f.right))
            }
            let es = Self.sleepSpan(E.pose.action, heading: E.pose.heading)
            func at(_ side: CGFloat) -> CGPoint {
                CGPoint(x: side > 0 ? e.x + es.right + edge - ys.left : e.x + es.left - edge - ys.right, y: e.y + dy)
            }
            func onScreen(_ q: CGPoint) -> Bool { screens.contains(where: { $0.insetBy(dx: 30, dy: 20).contains(q) }) }
            // 寝るまで座ってしっぽを眺める所（毎回違う所から・顔か横顔がこちらを向く所）＝取れなければ寝る所で眺める（前のまま）。
            let tip = E.tuning.tailPoint(at: e, heading: E.pose.heading, action: E.pose.action).floor
            let look = watchSpot(tail: tip, elder: e, action: E.pose.action, heading: E.pose.heading, from: y, tuning: wt, screens: screens)
            // （寝る所は眺める所の側から＝兄を突っ切らない・画面の端で取れなければ反対側）
            let mid = e.x + (es.left + es.right) / 2
            let mine: CGFloat = (look?.spot ?? y).x >= mid ? 1 : -1
            let area = (screens.first { $0.contains(e) } ?? screens.first ?? .zero).insetBy(dx: 30, dy: 20)
            let spot = [mine, -mine].map(at).first(where: onScreen) ?? area.clamp(at(mine))
            bed = (spot, face, snuggle, now + lag, rest, now + Double.random(in: Self.loungeChange, using: &rng), false, false, nil, nil,
                   look?.spot ?? spot, look?.via ?? [])
        }
        guard let b = bed else { return nil }
        if b.told {
            // 寝に行かせた＝頭脳が寝る所へ歩いている（まだ受け取っていない tick は渡し続ける）。
            if Y.freeToPlay { tell = (b.spot, b.face, b.snuggle) }
            return plans
        }
        // （眺め終えたら寝る所へ歩いて寝る＝頭脳が `bedAt` へ歩く）
        let arrived = y.distance(to: b.watch) <= 2
        if now >= b.sleepAt, Y.freeToPlay, b.faced || now >= b.sleepAt + Self.bedGiveUp {
            bed?.told = true
            tell = (b.spot, b.face, b.snuggle)
            bedsides += 1
            if b.snuggle { snuggles += 1 }
            event = b.snuggle ? "弟が兄にくっついて寝る" : "弟が兄のそばで寝る"
            return plans
        }
        // 兄の横の寝る所へ歩いて（その間は兄を見る）、着いたら兄のしっぽの先の方へ足を踏み替えて向き直ってから座る
        // （寝るまでは、寝ている兄のそばで起きている）。座っている間は、しっぽの上下を見て頭を上げ下げする（`bedWatch`）。
        let tail = E.tuning.tailPoint(at: e, heading: E.pose.heading, action: E.pose.action).floor
        if arrived, !b.faced {
            let from = b.faceFrom ?? now
            bed?.faceFrom = from
            // （向き直りを渡した次の tick から＝着いた tick はまだ歩いている。立っていない＝座ったまま着いた時は向き直らない）
            if Y.pose.action.posture != .up || (b.faceFrom != nil && Y.pose.action == .stand) || now - from >= Self.faceGiveUp {
                bed?.faced = true
                bed?.watch = y
                bed?.rest = .sit
                bed?.changeAt = max(b.changeAt, now + Self.beatLead + 2 * Self.beatCycle)
                // 寝ている兄を起こしに行くか（カーソルが止まっている間に1回だけ決める・乱数はこの分かれ目の中だけ）。
                let quiet = cats.map(\.lastUserMove).max() ?? 0
                if nudgeQuiet != quiet {
                    nudgeQuiet = quiet
                    if Double.random(in: 0..<1, using: &rng) < Self.nudgeChance {
                        let at = now + Double.random(in: Self.nudgeAfter, using: &rng)
                        bed?.nudgeAt = at
                        bed?.sleepAt = max(b.sleepAt, at + Self.nudgeRoom)
                    }
                }
            } else {
                plans[young] = (y, 0, true, nil, tail)
                bedSquare = true
                return plans
            }
        }
        guard let c = bed else { return nil }
        // ときどき休み方を変える（同じあくびを続けない）＝しっぽが止まっている間に。
        let beat = beatNow
        if c.faced, now >= c.changeAt, beat?.still ?? true {
            bed?.rest = Self.bedRests.filter { $0 != c.rest }.randomElement(using: &rng) ?? .sit
            bed?.changeAt = now + Double.random(in: Self.loungeChange, using: &rng)
        }
        // 起こしに行く（しっぽが止まっている間に・兄が寝姿のまま）＝次の tick から nudgePlan。
        if c.faced, let at = bed?.nudgeAt, now >= at, beat?.still ?? true, E.asleep, Y.freeToPlay {
            bed?.nudgeAt = nil
            if startNudge(now: now, screens: screens, event: &event) {
                bed = nil
                plans[young] = (y, 0, true, nil, tail)
                return plans
            }
        }
        if let beat, c.faced, bed?.rest == .sit {
            bedWatch = (beat.lift, tail)
        }
        let hurried = wt.runs ? (wt.trotAbove + wt.runAbove) / 2 : wt.runSpeed
        // 眺める所へ（兄を突っ切る時は回り込む所を止まらずに通って）
        while let v = bed?.via.first, floor(y, v) <= Self.teaseVia { bed?.via.removeFirst() }
        let to = bed?.via.first ?? c.watch
        let pace = floor(y, to) + (bed?.via.isEmpty ?? true ? 0 : floor(to, c.watch)) > Self.strollFar ? hurried : wt.wanderSpeed.upperBound
        if !(bed?.via.isEmpty ?? true) {
            plans[young] = (to, pace, false, nil, e)
            return plans
        }
        // （向き直るまでは立ったまま着く＝着いた tick に座ると向き直れない）
        plans[young] = (c.watch, pace, false, c.faced ? (bed?.rest ?? c.rest) : .stand, c.faced ? tail : e)
        return plans
    }

    /// 兄のしっぽの上下の時計を進めて、この tick のしっぽを返す（`beatClock`）。2匹の時だけ・兄が寝姿の間だけ・起こしに行く間は動かさない。
    private mutating func beatTick(now: Double) -> (lift: CGFloat, still: Bool, soon: Bool)? {
        guard cats.count == 2, let elder else { beatClock = nil; return nil }
        let E = cats[elder], Y = cats[1 - elder]
        guard E.asleep, E.pose.action.posture == .lying else { beatClock = nil; return nil }
        if beatClock == nil { beatClock = (now, nil, false) }
        guard var c = beatClock, !c.done else { return nil }
        if c.until == nil, Y.mode == .sleep, Y.pose.action.posture == .lying { c.until = now + Self.beatAfter }
        let beat = Self.tailBeat(now - c.from)
        // （おしまいは、しっぽが下りて止まっている所で＝上げたまま止めない）
        if let u = c.until, now >= u, beat.still { c.done = true }
        beatClock = c
        if c.done || nudge != nil { return nil }
        return beat
    }

    /// 1回りの長さ（秒・続けて上下する間＋止まっている間）の平均（向き直った後、休み方を変えずに見ている長さを決める）。
    private static var beatCycle: Double {
        beatBouts.map { Double($0.beats) * beatPeriod + $0.rest }.reduce(0, +) / Double(beatBouts.count)
    }

    /// 座って見始めてから t 秒の、しっぽの先の持ち上げ量（0...1）・止まっているか・もうすぐ（0.5 秒以内に）動き出すか。乱数は引かない。
    static func tailBeat(_ t: Double) -> (lift: CGFloat, still: Bool, soon: Bool) {
        var u = t - beatLead
        if u < 0 { return (0, true, u > -0.5) }
        var k = 0
        while true {
            let bout = beatBouts[k % beatBouts.count]
            let moving = Double(bout.beats) * beatPeriod
            if u < moving {
                // 持ち上げて下ろす（1回ごとに床から上がって床へ戻る・始めと終わりは速さ 0）
                return (CGFloat(0.5 - 0.5 * cos(2 * .pi * u / beatPeriod)), false, false)
            }
            u -= moving
            if u < bout.rest { return (0, true, bout.rest - u < 0.5) }
            u -= bout.rest
            k += 1
        }
    }

    /// 寝ている兄を起こしに行く（突く所と弟の立つ所が取れた時だけ true）。しっぽと体のうち決めた方が取れなければ、もう片方。
    private mutating func startNudge(now: Double, screens: [CGRect], event: inout String?) -> Bool {
        guard let elder else { return false }
        let E = cats[elder], Y = cats[1 - elder]
        let e = E.pose.position, y = Y.pose.position
        let tailFirst = Double.random(in: 0..<1, using: &rng) < Self.nudgeTailChance
        let want = Int.random(in: Self.nudgeWant, using: &rng)
        let chase = Double.random(in: 0..<1, using: &rng) < Self.nudgeChaseChance
        // 寝姿の体の真ん中（画面の上の幅の真ん中＝丸まると顔と反対へ寄る）＝弟の立つ所はここから離す。
        let span = Self.sleepSpan(E.pose.action, heading: E.pose.heading)
        let mid = CGPoint(x: e.x + (span.left + span.right) / 2, y: e.y)
        let side: CGFloat = y.x >= mid.x ? 1 : -1
        for tail in tailFirst ? [true, false] : [false, true] {
            let tip: (floor: CGPoint, height: CGFloat)
            if tail {
                tip = E.tuning.tailPoint(at: e, heading: E.pose.heading, action: E.pose.action)
                // （しっぽの先が体の奥にある寝姿（うつ伏せ寝の後ろ向き等）は、体の陰で前足が見えない＝体を突く）
                if tip.floor.y > mid.y + Self.nudgeBack { continue }
            } else {
                let half = (span.right - span.left) / 2
                let inset = E.pose.action == .sleep ? Self.nudgeInset : Self.nudgeFlatInset
                tip = (CGPoint(x: mid.x + side * (half - inset), y: e.y), Self.nudgeBodyHeight)
            }
            guard let way = teaseSpot(tip: tip.floor, elder: mid, from: y, tuning: Y.tuning, screens: screens,
                                      apart: Self.nudgeApart, side: Self.nudgeSide, back: 0) else { continue }
            nudge = Nudge(tip: tip.floor, height: tip.height, spot: way.spot, via: way.via, elderAt: e, tail: tail, want: want,
                          hitsFrom: Y.pokes, chase: chase, until: now + Self.teaseTime)
            nudges += 1
            if tail { nudgeTails += 1 }
            event = tail ? "弟が寝ている兄のしっぽをチョンチョンしに行く" : "弟が寝ている兄をチョンチョンしに行く"
            return true
        }
        return false
    }

    /// 寝ている兄を起こす段取り（していない時は nil）。弟＝立つ所へ歩いて何回か突く（兄は寝たまま）→届いた回数が want になったら兄に poked
    /// （目を開けて少しして起き上がる）→起き上がった tick に、追いかけっこ（兄が追う）・また寝る回は兄が寝直すまで弟はその場で兄を見る。
    private mutating func nudgePlan(now: Double, event: inout String?) -> [TeaseShare?]? {
        guard var nz = nudge, let elder else { return nil }
        let young = 1 - elder
        let E = cats[elder], Y = cats[young]
        let e = E.pose.position, y = Y.pose.position
        // やめる：誰かが触る・カーソルが動いて気づいた（弟が散歩でない・兄が寝ても散歩でもない）。
        if holder != nil || Y.mode != .wander || !(E.mode == .sleep || E.mode == .wander) {
            nudge = nil
            return nil
        }
        var plan = [TeaseShare?](repeating: nil, count: 2)
        if nz.pokedAt == nil {
            let hits = Y.pokes - nz.hitsFrom
            // やめる：兄が寝姿でない・動いた・弟が寝に行く等で自由でない・着いて届くまでが長すぎる。
            if !E.asleep || E.pose.action.posture != .lying || e.distance(to: nz.elderAt) > 2 || !Y.freeToPlay || (hits == 0 && now > nz.until) {
                nudge = nil
                return nil
            }
            if hits < nz.want {
                let wt = Y.tuning
                let pace = floor(y, nz.spot) > Self.strollFar ? (wt.runs ? (wt.trotAbove + wt.runAbove) / 2 : wt.runSpeed) : wt.wanderSpeed.upperBound
                while let v = nz.via.first, floor(y, v) <= Self.teaseVia { nz.via.removeFirst() }
                if let v = nz.via.first {
                    plan[young] = TeaseShare(to: v, pace: pace, look: nz.tip)
                } else {
                    plan[young] = TeaseShare(to: nz.spot, pace: pace, look: nz.tip, pokeAt: nz.tip, pokeHeight: nz.height)
                }
                nudge = nz
                return plan
            }
            nz.pokedAt = now
            event = "兄が目を開ける"
        }
        if E.mode == .sleep, !nz.woke {
            // 起こした＝兄は目を開けて、少しして起き上がる（弟は突くのをやめて、その場で兄を見る）。
            plan[elder] = TeaseShare(poked: y, snooze: !nz.chase)
            plan[young] = TeaseShare(to: y, wait: true, look: e)
            nudge = nz
            return plan
        }
        if !nz.woke {
            nz.woke = true
            nudgeWakes += 1
        }
        if nz.chase {
            // 起き上がった＝追いかけっこ（兄が追う・起き上がる間は構えて待つ・弟はすぐ気づいて逃げる）。
            if E.mode == .wander, play == nil {
                play = Play(chaser: elder, legsLeft: Int.random(in: Self.playLegs, using: &rng),
                            waitUntil: now + E.tuning.wakeTime + Double.random(in: Self.tagPause, using: &rng),
                            fleeAfter: now + Self.fleeNotice, calm: false, last: cats.map(\.pose.position))
                plays += 1
                nudgeChases += 1
                event = "追いかけっこ（起こされた兄が追う）"
            }
            nudge = nil
            return nil
        }
        // また寝る：兄が立って弟を見てから寝直すまで、弟はその場で兄を見る。寝直したら、いつもの寝るまわりへ（弟は兄の横へ行って寝る）。
        if E.mode == .sleep {
            nudgeSnoozes += 1
            event = "兄がまた寝る"
            nudge = nil
            return nil
        }
        plan[young] = TeaseShare(to: y, wait: true, look: e)
        nudge = nz
        return plan
    }

    /// しっぽをチョンチョンする段取り（していない時は nil）。弟＝立つ所へ歩いて、しっぽの先を何回か突く（兄はその間、休んだまま動かない）→
    /// 届いた回数が want になったら兄にビクッ→威嚇の回はそのまま（弟はその場で兄を見る）・走り出す回は兄が散歩へ戻った tick に追いかけっこ（兄が逃げる）。
    private mutating func teasePlan(now: Double, screens: [CGRect], event: inout String?) -> [TeaseShare?]? {
        guard var tz = tease, let elder else { return nil }
        let young = 1 - elder
        let E = cats[elder], Y = cats[young]
        let e = E.pose.position, y = Y.pose.position
        func end() {
            tease = nil
            nextTease = now + Double.random(in: Self.teaseCooldown, using: &rng)
        }
        if !tz.jolted, tz.pokedAt != nil, E.mode == .startle {
            tz.jolted = true
            teaseJolts += 1
            if tz.hiss { teaseHisses += 1 }
            if tz.meow { teaseMeows += 1 }
            event = tz.hiss ? "兄がビクッ→振り向いて威嚇" : tz.meow ? "兄がビクッ→振り向いてにゃー" : "兄がビクッ→走り出す"
        }
        var plan = [TeaseShare?](repeating: nil, count: 2)
        if !tz.jolted {
            let hits = Y.pokes - tz.hitsFrom
            // やめる：誰かが触る・カーソルが動いて気づいた・兄が動いた・座って休んでいない・弟が散歩でない・着いて届くまでが長すぎる。
            if holder != nil || E.mode != .wander || Y.mode != .wander || !Y.freeToPlay || !Self.teaseRests.contains(E.pose.action)
                || e.distance(to: tz.elderAt) > 2 || (hits == 0 && now > tz.until)
                || now + 1 >= E.drowsyAt {  // 兄が寝に行く（寝に行く間は strollTo で止めておけない）
                end()
                return nil
            }
            // 兄は休んだまま（気づかない＝見る先は無し）。
            plan[elder] = TeaseShare(to: e, rest: E.pose.action)
            if hits >= tz.want {
                // 何回か届いた＝兄がビクッとして弟を見る（弟は突くのをやめて、その場で兄を見る）。
                if tz.pokedAt == nil {
                    tz.pokedAt = now
                    tz.backTo = teaseBackSpot(young: Y.pose, elder: e, tuning: Y.tuning, upTilt: E.tuning.maxUpTilt, screens: screens)
                }
                plan[elder] = TeaseShare(poked: y, hiss: tz.hiss, meow: tz.meow)
                plan[young] = backShare(tz, young: Y, elder: e)
            } else {
                let wt = Y.tuning
                let pace = floor(y, tz.spot) > Self.strollFar ? (wt.runs ? (wt.trotAbove + wt.runAbove) / 2 : wt.runSpeed) : wt.wanderSpeed.upperBound
                // 回り込む途中（止まらずに歩く＝着いたら次の所へ）・着いたら立つ所へ歩いて突く。
                while let v = tz.via.first, floor(y, v) <= Self.teaseVia { tz.via.removeFirst() }
                if let v = tz.via.first {
                    plan[young] = TeaseShare(to: v, pace: pace, look: tz.tip)
                } else {
                    plan[young] = TeaseShare(to: tz.spot, pace: pace, look: tz.tip, pokeAt: tz.tip, pokeHeight: tz.height)
                }
            }
            tease = tz
            return plan
        }
        // ビクッ→威嚇・にゃーの間（にゃーは startle のまま）＝弟はその場で兄を見る。
        if E.mode == .startle || E.mode == .hiss {
            plan[elder] = TeaseShare(hiss: tz.hiss, meow: tz.meow)
            if Y.mode == .wander { plan[young] = backShare(tz, young: Y, elder: e) }
            tease = tz
            return plan
        }
        // 兄が散歩へ戻った：威嚇・にゃーの回は、少し立ってから弟から離れる向きへ歩く（`teaseLeave`）。
        if E.mode == .wander, tz.hiss || tz.meow, let spot = teaseLeaveSpot(elder: e, young: Y.pose, tuning: E.tuning, screens: screens) {
            teaseLeave = (now + Self.teaseLeaveAfter, spot, now + Self.teaseLeaveAfter + Self.teaseLeaveTime)
        }
        // 兄が散歩へ戻った：走り出す回は、そのまま追いかけっこ（兄が逃げて弟が追う・兄ははじめ、いちばん速い足の運びで）。
        if E.mode == .wander, !tz.hiss, !tz.meow, Y.mode == .wander, holder == nil, play == nil {
            play = Play(chaser: young, legsLeft: Int.random(in: Self.playLegs, using: &rng),
                        waitUntil: now + Double.random(in: Self.tagPause, using: &rng), fleeAfter: now, calm: false,
                        last: cats.map(\.pose.position), bolt: now + Double.random(in: Self.boltTime, using: &rng))
            plays += 1
            teaseBolts += 1
            event = "追いかけっこ（しっぽをチョンチョンされた兄が逃げて、弟が追う）"
        }
        end()
        return nil
    }

    /// ビクッの後の弟＝身を引く所へ兄を見たまま後ずさり、着いたら兄の方へ向き直って立つ（下がる所が無ければ、その場で兄を見る）。
    private func backShare(_ tz: Tease, young Y: CatBrain, elder e: CGPoint) -> TeaseShare {
        guard let b = tz.backTo else { return TeaseShare(to: Y.pose.position, wait: true, look: e) }
        return TeaseShare(to: b, pace: Y.tuning.wanderSpeed.upperBound, back: true, look: e)
    }

    /// 兄がビクッとした時に弟が身を引く所＝今の向きのまま真後ろ（床の上）へ 4pt ずつ下がって、兄が弟の方を向き（奥へは upTilt まで）・
    /// 弟が兄の方を向いた時の2匹の体が画面の上で `teaseBackClear` 空く所（friendGap の `teaseBackMax` 倍まで・画面の内側・
    /// 下がるほど兄から離れる時だけ）。もう空いていれば nil（その場で兄を見る）・空く所が無ければいちばん下がれた所。
    private func teaseBackSpot(young yp: CatPose, elder e: CGPoint, tuning wt: CatTuning, upTilt: CGFloat, screens: [CGRect]) -> CGPoint? {
        let tilt = wt.floorTilt
        func onScreen(_ q: CGPoint) -> Bool { screens.contains(where: { $0.insetBy(dx: 30, dy: 20).contains(q) }) }
        func clear(_ q: CGPoint) -> Bool {
            var eh = atan2(q.y - e.y, q.x - e.x)
            if sin(eh) > sin(upTilt) { eh = cos(eh) >= 0 ? upTilt : .pi - upTilt }
            let yh = atan2(e.y - q.y, e.x - q.x)
            return Self.bodyGap(e, eh, q, yh, tilt: tilt) >= Self.teaseBackClear
        }
        let y = yp.position
        if clear(y) { return nil }
        let yaw = floorYaw(screenHeading: yp.heading, tilt: tilt)
        let back = CGVector(dx: -cos(yaw), dy: -sin(yaw) * tilt)
        guard floor(CGPoint(x: y.x + back.dx * 4, y: y.y + back.dy * 4), e) > floor(y, e) else { return nil }
        var best: CGPoint?
        var d: CGFloat = 4
        while d <= wt.friendGap * Self.teaseBackMax {
            let q = CGPoint(x: y.x + back.dx * d, y: y.y + back.dy * d)
            guard onScreen(q) else { break }
            best = q
            if clear(q) { break }
            d += 4
        }
        return best
    }

    /// 威嚇・にゃーの後に兄が歩いて離れる所（`teaseLeave`）＝弟から離れる向き（床の上）から 0.35 rad ずつ左右へ回した向きのうち、
    /// friendGap の teaseLeaveLength 倍先が画面の内側で、そこまでまっすぐ歩く間ずっと弟の体と画面の上で teaseBackClear 空く最初の向き。無ければ nil。
    private func teaseLeaveSpot(elder e: CGPoint, young yp: CatPose, tuning et: CatTuning, screens: [CGRect]) -> CGPoint? {
        let tilt = et.floorTilt, y = yp.position
        let away = atan2((e.y - y.y) / tilt, e.x - y.x)
        let length = et.friendGap * Self.teaseLeaveLength
        for k in [0, 1, -1, 2, -2, 3, -3, 4, -4] {
            let a = away + CGFloat(k) * 0.35
            let spot = CGPoint(x: e.x + cos(a) * length, y: e.y + sin(a) * length * tilt)
            guard screens.contains(where: { $0.insetBy(dx: 60, dy: 40).contains(spot) }) else { continue }
            let h = atan2(spot.y - e.y, spot.x - e.x)
            if (1...8).allSatisfy({ i in
                let q = CGPoint(x: e.x + (spot.x - e.x) * CGFloat(i) / 8, y: e.y + (spot.y - e.y) * CGFloat(i) / 8)
                return Self.bodyGap(q, h, y, yp.heading, tilt: tilt) >= Self.teaseBackClear
            }) { return spot }
        }
        return nil
    }

    /// 2匹の体の画面の上の形（床の上の体の四角を画面に写した四角と、それを高さ分持ち上げた四角を合わせた凸な形）の間（pt・重なっていれば負）。
    /// CatSim R の `Silhouette`（体が重なったか）と同じ形。
    static func bodyGap(_ a: CGPoint, _ ah: CGFloat, _ b: CGPoint, _ bh: CGFloat, tilt: CGFloat) -> CGFloat {
        func hull(_ p: CGPoint, _ h: CGFloat) -> [CGPoint] {
            let yaw = floorYaw(screenHeading: h, tilt: tilt)
            let d = CGVector(dx: cos(yaw), dy: sin(yaw)), n = CGVector(dx: -sin(yaw), dy: cos(yaw))
            var pts: [CGPoint] = []
            for u: CGFloat in [-0.5, 0.5] {
                for v: CGFloat in [-0.5, 0.5] {
                    let fx = d.dx * u * teaseBody.length + n.dx * v * teaseBody.width, fy = d.dy * u * teaseBody.length + n.dy * v * teaseBody.width
                    pts.append(CGPoint(x: p.x + fx, y: p.y + fy * tilt))
                    pts.append(CGPoint(x: p.x + fx, y: p.y + fy * tilt + teaseBody.height))
                }
            }
            return pts
        }
        // 分離軸（どちらかの形の辺の法線）で、いちばん離れている軸の間＝凸包を取らずに、全部の点の組の向きを軸にする（点が8つずつ＝軽い）。
        let pa = hull(a, ah), pb = hull(b, bh)
        var best = -CGFloat.infinity
        for poly in [pa, pb] {
            for i in poly.indices {
                for j in poly.indices where j > i {
                    let ex = poly[j].x - poly[i].x, ey = poly[j].y - poly[i].y
                    let len = hypot(ex, ey)
                    guard len > 1e-6 else { continue }
                    let ax = -ey / len, ay = ex / len
                    let p1 = pa.map { $0.x * ax + $0.y * ay }, p2 = pb.map { $0.x * ax + $0.y * ay }
                    best = max(best, max(p2.min()! - p1.max()!, p1.min()! - p2.max()!))
                }
            }
        }
        return best
    }

    private func floor(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let tilt = cats[0].tuning.floorTilt
        return hypot(a.x - b.x, (a.y - b.y) / tilt)
    }

    /// ちょっかいを出すひと休みに兄が座る所＝行き先（goal）へ画面の上で横に向かっているならそこ・上下へ向かっているなら、
    /// 今いる所から横へ teaseSeatStep 歩いた所（今の向きの左右の側・画面の外なら反対側）＝横向きに座る（しっぽの先が体の横に出て、弟が兄の横に立てる）。
    private func sideSeat(from p: CGPoint, heading h: CGFloat, goal: CGPoint, screens: [CGRect]) -> CGPoint? {
        let tilt = cats[0].tuning.floorTilt
        func onScreen(_ q: CGPoint) -> Bool { screens.contains(where: { $0.insetBy(dx: 40, dy: 30).contains(q) }) }
        let d = floor(p, goal)
        if d > 1, abs(goal.x - p.x) / d >= cos(Self.teaseSeatTurn), onScreen(goal) { return goal }
        let s: CGFloat = cos(floorYaw(screenHeading: h, tilt: tilt)) >= 0 ? 1 : -1
        for side in [s, -s] {
            let q = CGPoint(x: p.x + side * Self.teaseSeatStep, y: p.y)
            if onScreen(q) { return q }
        }
        return nil
    }

    /// 寝ている兄のしっぽを眺める所（`bed.watch`）＝しっぽの先のまわり（床の上で `watchReach`×friendGap）のうち、
    /// しっぽの先を見ると顔（画面の手前）か横顔がこちらを向く所・寝姿の体から離れた所（体と横に重なる所は奥へ `watchBehind` 以上）・
    /// どれかの画面の内側・今いる所から兄を突っ切らずに（回り込んで）行ける所を、重みつきの乱数で1つ（前に眺めた所のそばは重みを下げる）。無ければ nil。
    /// ⚠️ 前は寝る所（兄の横・弟の来た側）でしっぽを見ていた＝寝姿のしっぽは体の奥側が多く、斜め後ろ姿ばかり。
    private mutating func watchSpot(tail: CGPoint, elder e: CGPoint, action: CatAction, heading: CGFloat, from p: CGPoint,
                                    tuning wt: CatTuning, screens: [CGRect]) -> (spot: CGPoint, via: [CGPoint])? {
        let tilt = wt.floorTilt, gap = wt.friendGap
        let span = Self.sleepSpan(action, heading: heading)
        let mid = CGPoint(x: e.x + (span.left + span.right) / 2, y: e.y)
        let half = (span.right - span.left) / 2
        func onScreen(_ q: CGPoint) -> Bool { screens.contains(where: { $0.insetBy(dx: 30, dy: 20).contains(q) }) }
        var picks: [(spot: CGPoint, via: [CGPoint], weight: Double, face: Bool, angle: CGFloat)] = []
        for k in 0..<32 {
            let a = CGFloat(k) / 32 * 2 * .pi
            for r in Self.watchReach {
                let q = CGPoint(x: tail.x + cos(a) * r * gap, y: tail.y + sin(a) * r * gap * tilt)
                // しっぽの先を見る向き（画面の上）＝下を向くほど顔が見える
                let s = sin(atan2(tail.y - q.y, tail.x - q.x))
                guard s <= Self.watchBackSin, onScreen(q), floor(q, mid) >= half + Self.watchClear else { continue }
                // （寝姿の体と画面の上で横に重なる所は、奥へ離れた所だけ＝手前に立つと背中が見え、体の上に重なる）
                if abs(q.x - mid.x) < half + Self.watchClear * 0.5, q.y < e.y + Self.watchBehind { continue }
                // （起こした後など、もう体のすぐそばにいる時は、今いる所より体に寄らなければよい）
                guard let way = Self.around(from: p, to: q, center: mid, cross: min(half + Self.watchClear * 0.6, floor(p, mid) * 0.9),
                                            round: half + Self.watchClear, tilt: tilt, screens: screens) else { continue }
                let face = s < Self.watchFaceSin
                let angle = atan2((q.y - mid.y) / tilt, q.x - mid.x)
                var w = 1.0
                if let last = lastWatch, abs(angleDifference(angle, last)) < Self.watchRepeat { w *= Self.watchRepeatWeight }
                picks.append((q, way.via, w, face, angle))
            }
        }
        // （顔・横顔の所の数に寄らず、顔の方を多めに＝それぞれの重みを所の数で割る）
        let faces = picks.filter(\.face).count, sides = picks.count - faces
        for k in picks.indices {
            picks[k].weight *= picks[k].face ? Self.watchFaceWeight / Double(faces) : Self.watchSideWeight / Double(sides)
        }
        guard !picks.isEmpty else { return nil }
        var u = Double.random(in: 0..<picks.reduce(0) { $0 + $1.weight }, using: &rng)
        let pick = picks.first { u -= $0.weight; return u < 0 } ?? picks[picks.count - 1]
        lastWatch = pick.angle
        if pick.face { watchFaces += 1 } else { watchSides += 1 }
        return (pick.spot, pick.via)
    }

    /// しっぽの先（tip＝真下の床）をチョンチョンする時に弟が立つ所＝そこからしっぽの先が使う前足の前（tapReach 先・横へ tapLane）に来て、
    /// 奥を向かない（前足が見える）・兄の足元から friendGap の teaseApart 倍より離れている・画面の上で横に teaseSide 倍より離れている
    /// （兄の真上・真下に立たない）・画面の内側。兄の体の外側から手を出す（兄の足元→しっぽの先の向きに立つ）・近い所を選ぶ。無ければ nil。
    /// via＝そこへ行く途中の所（今いる所から兄を突っ切らずに行けない時は、兄のまわりを friendGap の teaseRound 倍で回り込む）。
    /// apart・side＝兄から離す倍（寝ている兄は低い＝近くに立っても重なって見えない＝`nudgeApart`・`nudgeSide`）。
    /// back＝兄の足元より奥へ立ってよい分（画面の上・pt・nil＝どこでも）＝寝ている兄の奥に立つと、前足が兄の体の陰になる。
    private func teaseSpot(tip: CGPoint, elder e: CGPoint, from p: CGPoint, tuning wt: CatTuning, screens: [CGRect],
                           apart: CGFloat = teaseApart, side sideBy: CGFloat = teaseSide, back: CGFloat? = nil) -> (spot: CGPoint, via: [CGPoint])? {
        let tilt = wt.floorTilt, gap = wt.friendGap
        func onScreen(_ q: CGPoint) -> Bool { screens.contains(where: { $0.insetBy(dx: 30, dy: 20).contains(q) }) }
        func route(to q: CGPoint) -> (via: [CGPoint], length: CGFloat)? {
            Self.around(from: p, to: q, center: e, cross: gap * Self.teaseCross, round: gap * Self.teaseRound, tilt: tilt, screens: screens)
        }
        let outward = atan2((tip.y - e.y) / tilt, tip.x - e.x)
        var best: (spot: CGPoint, via: [CGPoint], score: CGFloat)?
        for k in 0..<36 {
            let a = CGFloat(k) / 36 * 2 * .pi
            let h = atan2(sin(a) * tilt, cos(a))
            guard sin(h) <= sin(wt.maxUpTilt) else { continue }
            for side: CGFloat in [1, -1] {
                let q = tip - floorOffset(screenHeading: h, forward: wt.tapReach, right: side * wt.tapLane, tilt: tilt)
                // （画面の上で兄の真上・真下に立つと、床の上で離れていても体が重なって見える＝横に離れた所だけ）
                guard floor(q, e) >= gap * apart, abs(q.x - e.x) >= gap * sideBy, back.map({ q.y <= e.y + $0 }) ?? true,
                      onScreen(q), let way = route(to: q) else { continue }
                let from = atan2((q.y - tip.y) / tilt, q.x - tip.x)
                let score = way.length * 0.5 + 60 * abs(angleDifference(from, outward))
                if score < best?.score ?? .infinity { best = (q, way.via, score) }
            }
        }
        return best.map { ($0.spot, $0.via) }
    }

    /// p から q への道（途中の所・床の上の長さ）。まっすぐ行くと c のそば（床の上で cross）を通るなら、c のまわりを床の上で round の輪に沿って
    /// 回る（近い向き・だめなら遠い向き＝途中の所はどれかの画面の内側）。どちらも行けなければ nil。
    private static func around(from p: CGPoint, to q: CGPoint, center c: CGPoint, cross: CGFloat, round r: CGFloat, tilt: CGFloat,
                               screens: [CGRect]) -> (via: [CGPoint], length: CGFloat)? {
        func onScreen(_ q: CGPoint) -> Bool { screens.contains(where: { $0.insetBy(dx: 30, dy: 20).contains(q) }) }
        func crosses(_ a: CGPoint, _ q: CGPoint) -> Bool {
            let ax = q.x - a.x, ay = (q.y - a.y) / tilt, bx = c.x - a.x, by = (c.y - a.y) / tilt
            let u = min(1, max(0, (ax * bx + ay * by) / max(ax * ax + ay * ay, 1e-6)))
            return hypot(bx - ax * u, by - ay * u) < cross
        }
        func angle(_ q: CGPoint) -> CGFloat { atan2((q.y - c.y) / tilt, q.x - c.x) }
        func floor(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, (b.y - a.y) / tilt) }
        if !crosses(p, q) { return ([], floor(p, q)) }
        let a0 = angle(p), d0 = angleDifference(angle(q), a0)
        for d in [d0, d0 - (d0 > 0 ? 2 : -2) * .pi] {
            let n = max(1, Int((abs(d) / (.pi / 4)).rounded(.up)))
            let via = (1...n).map { k -> CGPoint in
                let a = a0 + d * CGFloat(k) / CGFloat(n)
                return CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r * tilt)
            }
            let legs = zip([p] + via, via + [q])
            guard via.allSatisfy(onScreen), !legs.contains(where: { crosses($0.0, $0.1) }) else { continue }
            return (via, legs.reduce(0) { $0 + floor($1.0, $1.1) })
        }
        return nil
    }

    /// 兄（e）のそばの休む所＝床の上で gap 離れた所のうち、弟が今いる側（p の方）で、画面の上で横に並ぶ向きに寄せた所
    /// （真後ろ・真ん前は画面の上で重なって見える＝奥行きは floorTilt に縮む＝画面の上で横に side 以上離れた所だけ）。
    /// どれかの画面の内側で、弟が兄を突っ切らずに行ける所だけ（⚠️ 画面の隅で、弟の側に取れずに兄の向こう側を選び、兄に重なって歩いた）。無ければ今いる所。
    private func loungeSpot(near e: CGPoint, from p: CGPoint, gap: CGFloat, side: CGFloat, screens: [CGRect]) -> CGPoint {
        let tilt = cats[0].tuning.floorTilt
        let a0 = atan2((p.y - e.y) / tilt, p.x - e.x)
        // （p から q へまっすぐ歩くと、兄の足元のそば（床の上で gap の crossBy 倍）を通る）
        func crosses(_ q: CGPoint) -> Bool {
            let ax = q.x - p.x, ay = (q.y - p.y) / tilt, bx = e.x - p.x, by = (e.y - p.y) / tilt
            let u = min(1, max(0, (ax * bx + ay * by) / max(ax * ax + ay * ay, 1e-6)))
            return hypot(bx - ax * u, by - ay * u) < gap * Self.loungeCross
        }
        var best: (spot: CGPoint, score: CGFloat)?
        for k in 0..<24 {
            let a = CGFloat(k) / 24 * 2 * .pi
            let q = CGPoint(x: e.x + cos(a) * gap, y: e.y + sin(a) * gap * tilt)
            guard abs(q.x - e.x) >= side, screens.contains(where: { $0.insetBy(dx: 30, dy: 20).contains(q) }), !crosses(q) else { continue }
            let score = abs(angleDifference(a, a0)) + abs(sin(a))
            if score < best?.score ?? .infinity { best = (q, score) }
        }
        return best?.spot ?? p
    }

    /// 追う途中ですれ違う相手を回り込む点（猫ごと・よけない猫は nil）。2匹とも、頭脳が前の tick に向かっていた所（`chaseGoal`）と
    /// 2匹の今の速さから、まっすぐ行くと相手のそばを通るかを見る（止まっている相手も・動いている相手も）。床の上で見る（画面の上下は縮んでいる）。
    private mutating func dodgePlan(now: Double, screens: [CGRect], event: inout String?) -> [CGPoint?] {
        let places = cats.map(\.pose.position)
        let before = seen
        seen = (places, now)
        var out = [CGPoint?](repeating: nil, count: cats.count)
        guard cats.count == 2 else { return out }
        // 覗く所へ行く間はよけない＝2匹は縁の上に隣り合って並ぶ（間が friendGap より狭い）ので、よけると毎 tick よける点が横へ跳んで、
        // 1匹が縁に着かずにウロウロした。並ぶ側は今いる側なので道は交わらない。
        if peek != nil {
            dodgeSide = dodgeSide.map { _ in nil }
            return out
        }
        let tilt = cats[0].tuning.floorTilt
        let dt = before.map { CGFloat(now - $0.time) } ?? 0
        // 床の上の速さ（pt/秒）
        func velocity(_ k: Int) -> (x: CGFloat, y: CGFloat) {
            guard let b = before, dt > 0 else { return (0, 0) }
            return ((places[k].x - b.at[k].x) / dt, (places[k].y - b.at[k].y) / tilt / dt)
        }
        for i in 0..<2 {
            let j = 1 - i
            guard cats[i].mode == .chase, let goal = cats[i].chaseGoal else {
                dodgeSide[i] = nil
                continue
            }
            let wt = cats[i].tuning
            let clear = wt.friendGap * (dodgeSide[i] == nil ? Self.dodgeClear : Self.dodgeKeep)
            let gx = goal.x - places[i].x, gy = (goal.y - places[i].y) / tilt
            let toGoal = hypot(gx, gy)
            // 相手への向き（床の上）・進む向き d・その左 n
            let rx = places[j].x - places[i].x, ry = (places[j].y - places[i].y) / tilt
            guard toGoal > 20 else { dodgeSide[i] = nil; continue }
            let dx = gx / toGoal, dy = gy / toGoal
            let nx = -dy, ny = dx
            let along = rx * dx + ry * dy
            // 相手が後ろ（回り込み終えた）・行き先より先（行き先のそばの相手から離す立ち方は spaced の役）は、よけない。
            guard along > 0, along < toGoal - 10 else { dodgeSide[i] = nil; continue }
            // この先いちばん近づく時（相手は今の速さのまま・自分は向かう所へ今の速さで＝歩き出しは歩く速さ）
            let vi = velocity(i), vj = velocity(j)
            let speed = max(hypot(vi.x, vi.y), wt.walkSpeed * 0.8)
            let vx = vj.x - dx * speed, vy = vj.y - dy * speed
            let horizon = min(CGFloat(Self.dodgeLook), toGoal / speed)
            let vv = vx * vx + vy * vy
            let tc = vv > 1e-6 ? min(horizon, max(0, -(rx * vx + ry * vy) / vv)) : 0
            let cx = rx + vx * tc, cy = ry + vy * tc
            guard hypot(cx, cy) < clear else { dodgeSide[i] = nil; continue }
            // よける側＝その時に相手のいない側（ほぼ真ん前なら右）・画面の外になる側は反対へ（どちらも外なら、よけない）。
            let ox = places[j].x + vj.x * tc, oy = places[j].y / tilt + vj.y * tc
            func point(_ side: CGFloat) -> CGPoint {
                CGPoint(x: ox + (nx * side + dx * Self.dodgeLead) * clear, y: (oy + (ny * side + dy * Self.dodgeLead) * clear) * tilt)
            }
            func onScreen(_ q: CGPoint) -> Bool { screens.contains(where: { $0.insetBy(dx: 30, dy: 20).contains(q) }) }
            let lateral = cx * nx + cy * ny
            var side = dodgeSide[i] ?? (lateral > 5 ? -1 : (lateral < -5 ? 1 : -1))
            if !onScreen(point(side)) { side = -side }
            guard onScreen(point(side)) else { dodgeSide[i] = nil; continue }
            if dodgeSide[i] == nil {
                dodges += 1
                if event == nil { event = "すれ違う相手をよける（\(i == elder ? "兄" : "弟")・\(side > 0 ? "左" : "右")へ）" }
            }
            dodgeSide[i] = side
            out[i] = point(side)
        }
        return out
    }

    /// 触る猫を替える（横取り・譲る）。外れた方は次の tick に触る状態から出て（頭脳が chase へ戻る）、カーソルが動くまで触らずにそばで見る。
    private mutating func handOver(from j: Int, to i: Int, now: Double) {
        holder = i
        leader = i
        claim = (i, now + Self.claimTime, cats[i].lastUserMove)
        watchedAt[i] = nil
        watchedAt[j] = now
        touchedAt = now
        stint = Stint(cat: i, planned: true)
    }

    /// くわえて運ぶ猫（porter）の後ろをついて行く所・速さ・待つか（もう1匹に渡す）。
    private mutating func follow(porter h: Int, now: Double, pointer: CGPoint, screens: [CGRect]) -> (steer: CGPoint, pace: CGFloat, wait: Bool, look: CGPoint) {
        // カーソルは口の高さ＝向きはその真下の床で見る。
        let look = CGPoint(x: pointer.x, y: pointer.y - cats[h].tuning.carryTip.up)
        let r = trailPlan(trail, leader: h, now: now, back: Self.trailBack, aside: Self.trailAside, look: look,
                          hurry: cats[h].carryTrotting, screens: screens)
        trail = r.trail
        return (r.steer, r.pace, r.wait, look)
    }

    /// 前を行く猫（leader）の通った道の少し後ろについて行く所（steer＝そこから少し先）・速さ・待つか（もう1匹に渡す）。
    /// 運ぶ猫について行く（follow）と、自由行動の間に弟が兄について歩く（strollPlan）が使う。behind＝離された分（床の上）。
    private func trailPlan(_ state: Trail?, leader h: Int, now: Double, back backBy: CGFloat, aside asideBy: CGFloat, look: CGPoint,
                           hurry: Bool, screens: [CGRect]) -> (trail: Trail, steer: CGPoint, pace: CGFloat, wait: Bool, behind: CGFloat) {
        let tilt = cats[0].tuning.floorTilt
        func floor(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, (a.y - b.y) / tilt) }
        let c = cats[h].pose, w = cats[1 - h].pose, wt = cats[1 - h].tuning
        var t = state ?? {
            let yaw = floorYaw(screenHeading: c.heading, tilt: tilt)
            let rx = w.position.x - c.position.x, ry = (w.position.y - c.position.y) / tilt
            return Trail(side: rx * sin(yaw) - ry * cos(yaw) >= 0 ? 1 : -1, crumbs: [c.position], startHeading: c.heading,
                         last: (c.position, now))
        }()
        let gap = wt.friendGap
        let back = gap * backBy, lead = gap * Self.trailLead
        // 運ぶ猫の速さ（ならす＝足の運びの一瞬の緩みで、ついて行く方が止まらない）
        let dt = now - t.last.time
        if dt > 0 {
            let v = c.position.distance(to: t.last.at) / CGFloat(dt)
            t.pace += (v - t.pace) * CGFloat(1 - exp(-dt / 0.25))
        }
        t.last = (c.position, now)
        // 通った道
        if floor(c.position, t.crumbs[t.crumbs.count - 1]) >= Self.trailCrumb { t.crumbs.append(c.position) }
        var length: CGFloat = floor(c.position, t.crumbs[t.crumbs.count - 1])
        var keep = t.crumbs.count - 1
        while keep > 0 && length < back + 60 {
            length += floor(t.crumbs[keep], t.crumbs[keep - 1])
            keep -= 1
        }
        if keep > 0 { t.crumbs.removeFirst(keep) }
        // 道を床の上で L だけ戻った所（道が足りなければ、運び始めた向きの後ろへ延ばす）。
        func along(_ L: CGFloat) -> CGPoint {
            var rest = L, a = c.position
            for b in t.crumbs.reversed() {
                let d = floor(a, b)
                if d >= rest, d > 0 { return a.lerp(to: b, rest / d) }
                rest -= d
                a = b
            }
            return a + floorOffset(screenHeading: t.startHeading, forward: -rest, right: 0, tilt: tilt)
        }
        // 道の向き（前後 20pt の弦＝3pt ごとの点の向きのばらつきを拾わない）で横へずらす。
        func aside(_ L: CGFloat) -> CGPoint {
            let p = along(L), ahead = along(max(0, L - 20)), behind = along(L + 20)
            return p + floorOffset(screenHeading: heading(from: behind, to: ahead), forward: 0, right: t.side * gap * asideBy, tilt: tilt)
        }
        let area = (screens.first { $0.contains(c.position) } ?? screens.first ?? .zero).insetBy(dx: 20, dy: 20)
        let spot = area.clamp(aside(back))
        let steer = area.clamp(aside(back - lead))
        // 速さ＝運ぶ猫の速さ＋離された分（運ぶ猫との間が、ついて行く所と運ぶ猫の間より長い分）。
        let behindBy = floor(w.position, c.position) - floor(spot, c.position)
        var pace = max(0, t.pace + Self.trailGain * behindBy)
        // 急がない時は、離されていなければ速足に入らない（歩き⇄速足を行ったり来たりしない）。
        if !hurry, behindBy < 60 { pace = min(pace, wt.trotAbove * 0.95) }
        // 待つ⇄歩く（はっきり外れるまで入れ替えない）。
        let toSteer = atan2((steer.y - w.position.y) / tilt, steer.x - w.position.x)
        let toCursor = atan2((look.y - w.position.y) / tilt, look.x - w.position.x)
        let off = abs(angleDifference(toSteer, toCursor)), near = floor(w.position, steer)
        let close = floor(w.position, c.position)
        if t.waiting {
            if pace > Self.trailGo, off < Self.trailTurnBack - 0.3 || near > Self.trailNear + 40, close > back * (Self.trailClose + 0.15) {
                t.waiting = false
            }
        } else if pace < Self.trailStop || (off > Self.trailTurnBack && near < Self.trailNear) || close < back * Self.trailClose {
            t.waiting = true
        }
        return (t, steer, pace, t.waiting, behindBy)
    }

    /// 渡される方（w）が待つ所＝カーソルから friendWatch（床の上）・触っている方（h）の向きから passFace まで開いた所のうち、
    /// 今いる向きにいちばん近い所（奥へは渡さない＝カーソルから見て maxUpTilt より上でない・画面の内側・h から friendGap 以上）。無ければ nil。
    private func receiveSpot(for w: Int, from h: Int, pointer: CGPoint, screens: [CGRect]) -> CGPoint? {
        let tilt = cats[0].tuning.floorTilt, wt = cats[w].tuning
        func floor(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, (a.y - b.y) / tilt) }
        let p = cats[w].pose.position, e = cats[h].pose
        let yaw = floorYaw(screenHeading: e.heading, tilt: tilt)
        let now = angleDifference(atan2((p.y - pointer.y) / tilt, p.x - pointer.x), yaw)
        let area = (screens.first { $0.contains(pointer) } ?? screens.first ?? .zero).insetBy(dx: 30, dy: 30)
        // 兄の前足で今のカーソルに届く側だけ（右前足は兄の左＝a > 0 へ払う・左前足は右へ）。
        let paws = cats[h].tapPaws(pointer: pointer)
        var best: (spot: CGPoint, off: CGFloat)?
        for k in -13...13 where k > 0 ? paws.right : (k < 0 ? paws.left : false) {
            let a = CGFloat(k) / 13 * Self.passFace
            let s = atan2(sin(yaw + a) * tilt, cos(yaw + a))
            // （渡す先は弟の前足の前＝待つ所から少しずれる分、奥への向きは少し控える）
            guard sin(s) <= sin(cats[h].tuning.maxUpTilt - 0.15) else { continue }
            let spot = pointer + floorStep(screenHeading: s, length: wt.friendWatch, tilt: tilt)
            guard area.contains(spot), floor(spot, e.position) >= wt.friendGap else { continue }
            let off = abs(angleDifference(a, now))
            if off < best?.off ?? .infinity { best = (spot, off) }
        }
        return best?.spot
    }

    /// 渡す先＝もう1匹（w）がカーソルの方を向いた時の、前足の届く所の手前（tapReach・手前を向くほど縮む分を引く）。
    /// 横は使う前足の前（tapLane）＝兄のいる側へ（叩く前足の側に寄せる＝真ん中では届かない）。
    private func passSpot(to w: Int, pointer: CGPoint) -> CGPoint {
        let tilt = cats[0].tuning.floorTilt, wt = cats[w].tuning
        let p = cats[w].pose.position, e = cats[1 - w].pose.position
        let h = heading(from: p, to: pointer)
        let yaw = floorYaw(screenHeading: h, tilt: tilt)
        let forward = wt.tapReach - wt.pawFollowDown * max(0, -sin(yaw))
        let right = (e.x - p.x) * sin(yaw) - (e.y - p.y) / tilt * cos(yaw)
        return p + floorOffset(screenHeading: h, forward: forward, right: (right >= 0 ? 1 : -1) * wt.tapLane, tilt: tilt)
    }

    private func nearestOther(_ i: Int) -> CGPoint? {
        let p = cats[i].pose.position
        return cats.indices.filter { $0 != i }.map { cats[$0].pose.position }.min { $0.distance(to: p) < $1.distance(to: p) }
    }
}

// MARK: - 兄弟の性格（friend の時だけ＝`tuned(for:)` の後に上書きする）

extension CatTuning {
    /// 兄（子猫）＝せっかち・やんちゃ・すぐ飽きる。
    public mutating func asElder() {
        // 先に飛び出す
        noticeTime = 0.2...0.45
        // せっかち＝チョンの合間が短い
        tapGap = 0.2...0.45
        tapPause = 0.5...1.2
        pauseChance = 0.12
        // やんちゃ＝飛びつく・跳びかかる・足踏みして溜めるのが多め
        grabChance = min(1, grabChance * 1.4)
        pounceChance = min(1, pounceChance * 1.3)
        windUpChance = min(1, windUpChance * 1.3)
        // すぐ飽きる
        watchPatience = 0.8...1.8
        boredTime = 2...4.5
        // 散歩は弟より速い（弟は兄の速さより遅く歩く＝`CatFriends.strollPlan`）
        wanderSpeed = (wanderSpeed.lowerBound * 1.2)...(wanderSpeed.upperBound * 1.1)
    }

    /// 弟（マンチカン）＝おっとり・しつこい。
    public mutating func asYounger() {
        // 遅れて来る
        noticeTime = 0.6...1.1
        // おっとり＝合間が長く、強く弾くのは少なめ
        tapPause = 1.0...2.0
        swatChance *= 0.5
        // しつこい＝小さく何度もつつく（端までが長い）・触れない時も長く見ている
        dabLength = (dabLength.lowerBound * 0.75)...(dabLength.upperBound * 0.75)
        swatLength = (swatLength.lowerBound * 0.75)...(swatLength.upperBound * 0.75)
        watchPatience = 3...6
        boredTime = 5...9
        // 寝ている所から起きて動き出すまでに時間がかかる
        wakeDelay = 1.2...2.5
        // 眠くなるのは兄が先＝弟はふだん兄が寝てから、兄のそばで寝る（`CatFriends.bedPlan`）。
        // 自分の sleepAfter は、兄が寝なかった時だけの打ち切り。
        sleepAfter += 120
    }
}
