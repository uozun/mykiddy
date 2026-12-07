"""動きの中身（時刻 t∈[0,1) → 姿勢）。名前は頭脳の CatAction と同じにする。

各動きは CLIPS に (名前, フレーム数, ループするか, 関数) で並べる。
- ループする動きは t=0 と t=1 が同じ姿勢になるように書く
- walk・run は1周期＝歩幅 STRIDE だけ進む（アプリは頭脳の gaitPhase でこの区間をこする。子猫は1区間に cycles() 周期並べる＝toddled）
- paw・swipe はループしない＝アプリは pawExtension（0〜1）でこする
"""
import math

from anim import Pose

TAU = 2 * math.pi

def _stance(fx, fy, hx, hy):
    return {"FL": (fx, fy, 0), "FR": (-fx, fy, 0), "HL": (hx, hy, 0), "HR": (-hx, hy, 0)}


# 猫ごとの体の数値（骨組みの座標）。build.py が use() で選ぶ（ほかの道具は blend の arm["body"] を読んで選ぶ）。
# stance＝立った時の足先（指の付け根の真下の床・左右は対称にそろえる）／toe＝指の骨の長さ（だいたい）／
# hip＝座る・寝る・しがみつく時に腰を下ろす量の倍率（腰の高さ÷黒猫の腰の高さ＝コメントの「黒猫」は最初に作った猫・今は無い）／lie・sleep・flat_tail＝寝姿の猫ごとの直し（マンチカンの所に説明）／low＝身を低くする量の倍率／
# run＝走りで足が着く所 {足: (左右, 前後)}／run_steady＝走りで鼻先の高さを保つ首の打ち消し（headfit.py run の出力）／
# paw_reach＝チョンで前足を立った位置からどれだけ前へ出すか／dribble_y＝ドリブルで叩く所の前後／cling＝しがみつきの両前足の先の前後／
# run_lift＝走りで足を持ち上げる高さ {"F","H"}／run_dz＝走りで体を沈める量／
# sit＝座った時の足先／sit_body＝座った時の腰の上下・腰の起こし（度）・胸の起こし（度・Spine_1 と 2 に）／
# scale＝画面の大きさ（pt/骨組みの単位）＝build が cat-clips.json の pointsPerUnit に書き、アプリはこれで描く
# step_lift＝歩き・速足・忍び足で足を持ち上げる高さの倍率／hop_lift＝ぴょんこで跳ぶ高さの倍率（無ければ 1）／
# speed＝足の運びの速さ（pt/秒・頭脳の CatTuning の同じ名前を入れ替える＝build が cat-clips.json の speed に書く・無ければ頭脳の既定＝子猫）
# （どの猫も前足と後ろ足の間は 0.465 にそろえてある＝同じ scale なら胴の長さが同じに見える）
BODIES = {
    "kitten": {  # Meshy の子猫（kitten.py）。肩の関節 約 0.32・腰 約 0.31・手首は床から約 0.035（足先が平たく短い）。
        # 肩の関節が足先より 0.06 後ろ（黒猫は 0.03 前）＝前へ伸ばせる分が少ない。足先は左右で少しずれていた（左右の平均にそろえた）
        "stance": _stance(0.111, -0.216, 0.158, 0.263), "toe": {"F": 0.05, "H": 0.09}, "hip": 0.65, "low": 0.8,
        "scale": 119.048,  # 体長 約105pt（前足の届く所 0.336 が頭脳の pawReach 40pt＝前の決め方と同じ大きさ）
        "run": {"HL": (0.145, 0.10), "HR": (-0.145, 0.08), "FR": (-0.06, -0.26), "FL": (0.06, -0.29)},
        # 腰が低い＝黒猫と同じだけ体を沈めて後ろ足を持ち上げると、振り出しで後ろ足が畳まれきって、ひざが逆に折れた
        "run_lift": {"F": 0.08, "H": 0.06}, "run_dz": -0.035,
        "run_steady": (-3.43, -30.96, 36.71, -1.85, -5.29),  # headfit.py run
        "paw_reach": 0.12, "dribble_y": -0.30, "cling": 0.36,
        "sit": _stance(0.08, -0.13, 0.13, 0.12),
        # 黒猫と同じだけ腰を起こすと、胸が上がりすぎて前足が床に届かない（伸び具合 1.2）＝起こすのを控えめにして低く座る
        "sit_body": (-0.245, -24, -4),
        # ヨタヨタ（子猫だけ）＝足の運びの区間に cycles 周期を並べ、その中で頭が重く遅れて揺れる・体がふらつく・
        # 最後の周期でつんのめる・1歩ごとに足を置く幅がばらつく。gain＝足の運びごとの強さ（toddle() を見る）
        "toddle": {"cycles": 3, "gain": {"walk": 1.0, "trot": 0.8, "stalk": 0.5, "run": 0.5, "hop": 0.0, "carry": 0.0, "carryTrot": 0.0},  # ぴょんこは hop() が自分でよろける・くわえている間は頭を揺らさない（口先がカーソルから外れる）
                   # 歩きはつんのめらない＝毎区間（6歩）同じ所で頭がガクッと落ちて「ループみたい」（散歩の歩き）
                   "lurch_gain": {"walk": 0.0},
                   "jitter": {"FL": (0.008, -0.006, 0.002), "FR": (-0.004, 0.009, -0.007),
                              "HL": (0.006, -0.008, 0.0), "HR": (-0.006, 0.004, 0.008)}},
    },
    "munchkin": None,  # 下で子猫から写して、違う所だけ書き換える
}
BODIES["munchkin"] = dict(BODIES["kitten"], **{  # Meshy のマンチカンの子猫（kitten.py）。肩の関節 約 0.39・腰 約 0.38・手首は床から約 0.06。
    # 前足と後ろ足の間をそろえると、子猫の約 1.2 倍の体に見える（体に対して足の間が狭い）＝ scale で子猫と同じくらいの体に戻す
    "stance": _stance(0.085, -0.205, 0.12, 0.27), "toe": {"F": 0.085, "H": 0.095}, "hip": 0.55, "low": 0.95,
    "scale": 97.5,
    "sit": _stance(0.08, -0.15, 0.12, 0.14), "sit_body": (-0.21, -24, -4),
    # 子猫との差＝足の運びの細かさ。
    # 歩幅は骨組みの単位で子猫と同じ＝画面では scale の分（0.82 倍）短い＝同じ速さだと足の回りが 1.22 倍（走りが「早送り」に見えた）。
    # ＝速さを落として、横へ進む時の足の回りを子猫とほぼ同じにする（どの速さも子猫の 0.8 倍・下の speed）。足は低く上げ、低く跳ぶ。
    # ⚠️ 約1.1 倍では足が速すぎて見え、0.7 倍では横向きの歩きが遅すぎる。
    # 早すぎて見えたのは上下へ動く時の足の回り（画面の上で同じ速さだと 2.5 倍）だった＝depthEase で上下だけ抑える
    "run_steady": (-4.82, -31.4, 36.89, -1.77, -8.08),  # headfit.py run
    "step_lift": 0.8, "hop_lift": 0.65,
    # 下手そうに：
    # 歩き・速足・忍び足は子猫より大きくよれて、つんのめる（toddle の gain・jitter が子猫より大きい）。
    # 走りは整ったギャロップを崩す＝run_style（後ろ足がほぼそろって蹴る・前足を高く上げて外へばたつかせる・体が大きく弾む）
    # ＋1歩ごとに着く所がばらつき、2周期目で左前足が内へ寄って手前に着く（もつれる＝toddle の run_jitter）
    "toddle": {"cycles": 3, "gain": {"walk": 1.6, "trot": 1.4, "stalk": 0.8, "run": 0.8, "hop": 0.0, "carry": 0.0, "carryTrot": 0.0},
               # 速足は足が速く回る（急ぐ間は1秒に約3周期）＝うなずきを1周期に2回にすると1秒に約6回・鼻先が 17pt 上下してガクガクした
               # ＝1周期に1回・つんのめりはゆっくり、速足では小さく（2コマで鼻先が 12pt 落ちていた＝周期が短くて、ゆっくりにするだけでは足りない）
               "nod": {"trot": 1}, "lurch": (0.05, 1.5), "lurch_gain": {"trot": 0.35, "walk": 0.0},
               "jitter": {"FL": (0.012, -0.009, 0.003), "FR": (-0.006, 0.013, -0.010),
                          "HL": (0.009, -0.012, 0.0), "HR": (-0.009, 0.006, 0.012)},
               # 走り：足ごとに周期ごとの (左右・前後) のずれ（左右は＋で外へ）
               "run_jitter": {"FL": ((0.0, 0.0), (-0.035, 0.03), (0.01, -0.015)),
                              "FR": ((0.012, 0.015), (0.0, -0.01), (-0.008, 0.0)),
                              "HL": ((0.0, 0.0), (0.012, -0.015), (-0.01, 0.01)),
                              "HR": ((0.015, 0.01), (-0.01, 0.0), (0.0, -0.015))}},
    "run_style": {"offsets": {"HL": 0.00, "HR": 0.02, "FR": 0.42, "FL": 0.50}, "bounce": 1.9, "paddle": 0.03},
    "run_lift": {"F": 0.11, "H": 0.06},
    # 長いしっぽ＝への字に固めない。
    # tail_flow＝節ごとの仰角（度・後ろ水平 0・上＋）を決めて、付け根から先へ遅れて伝わる上下の波を重ねる（tail_flow() を見る）
    # 描く側のしっぽ（cat-clips.json の tailMotion・CatRenderer.sway）＝歩く間、先の「?」を歩調と関係なくゆっくり不規則に曲げ伸ばし（curl・ラジアン）、
    # 速いほど低く後ろへ流す（drop・ラジアン＝床の上の速さ dropFrom〜dropTo（モデルの単位/秒）で 0→drop）
    "tail_motion": {"curl": 0.35, "drop": 0.3, "dropFrom": 1.4, "dropTo": 2.1},
    "tail_flow": {
        # side＝左右の揺れ（3歩くらいで1往復・腰の振れに遅れて付いて来る）＝走れない分、しっぽはよく動かす
        "walk": {"shape": (50, 46, 50, 46, 40, 40), "amp": (1, 2, 4, 6, 8, 10), "at": 0.1, "lag": 0.6, "freq": 2,
                 "side": (4, 6, 8, 10, 12, 14), "side_at": 0.1},
        "run": {"shape": (10, 4, 0, -2, -1, 3), "amp": (6, 8, 11, 14, 17, 20), "at": 0.45, "lag": 0.55},
        "trot": {"shape": (30, 24, 18, 14, 13, 16), "amp": (2, 3, 5, 7, 9, 11), "at": 0.04, "lag": 0.5, "freq": 2,
                 "side": (3, 5, 7, 9, 11, 13), "side_at": 0.1},
        "stalk": {"shape": (12, 4, -2, -4, -4, 0), "amp": (0, 1, 2, 3, 4, 5), "at": 0.0, "lag": 0.6,
                  "side": (1, 2, 3, 4, 5, 6), "side_at": 0.1},
    },
    # 走らない＝遠くのカーソルへも速足で急ぐ（speed の run＝その速さ）。
    # 跳びかかり・勢い余っての追い越し・足踏みからのダッシュも無し（走ってきた勢いで出る動き）。build が cat-clips.json の runs に書く。
    # ⚠️ run の動き（run_style・tail_flow の run）は残してある＝今は使われない（走らせる時に使う）
    "runs": False,
    # 横と上下の見え方をそろえる（depthEase・頭脳の CatTuning の同じ名前）＝上下へは画面の上で約 0.58 倍の速さ・足の回りは横の約 1.4 倍（前は 2.5 倍）。
    # その分、横の速さを子猫の 0.8 倍に戻した（0.7 倍では。「早すぎる」は上下へ動く時の足の回りだった）
    # 寝姿。
    # lie＝寝る時に腰を下ろす量の倍率（無ければ hip）＝hip 0.55 のままだと胴の皮が床から 0.13 浮いて、足が畳めずはみ出した。
    #   下げすぎると（0.95）足が床に深く潜る（アプリには床が無い＝潜った足がそのまま見える）
    # sleep＝丸まる寝姿の形（SLEEP を上書き）：長いしっぽは子猫の値だと後ろへ伸びてから先が「?」に巻き上がり、胴の上に山のように乗った
    #   ＝付け根で下ろす量を減らして床に沿わせ、付け根から先まで均して頭の方へ巻く
    # flat_tail＝棒寝のしっぽの上下（子猫の値だと先が床に潜った）
    "lie": 0.8,
    "lie_bulge": 0.3,  # 立つ→寝るで前足の先をふくらませる量（上腕が長い＝子猫の 0.15 だと途中で肩に近づきすぎて畳みきれず、前足が狙いから外れた）
    #   上腕が長く（子猫の 1.35 倍）手の甲が急な角度で付いている＝前足の先は肩の正面に寄せ、手首を深く寝かせる（でないと、ひじが床の下へ押し下げられた）
    "sleep": {"tail": (-30, 15, 20, 5, 3, 5), "wrap": (-35, -35, -30, -25, -20, -15), "head": (22, 12, 38, 8, -18),
              "feet": {"FL": (0.27, 0.11), "FR": (0.25, -0.08), "HL": (0.15, 0.19), "HR": (-0.02, 0.16)},
              "pitch": {"F": -62, "H": -75}, "toe": {"F": 62, "H": 75}, "spin": (-170, 0.10, 0.19)},
    "flat_tail": (-40, 10, 18, 15, 14, 10),
    # 拾う形（CARRY を上書き）＝首が短い・肩が高い＝子猫の首の量だと口先が床から約 9pt 上で止まった
    "carry": {"lean": (14, 4), "neck": (62, -30, -10),
              "trot_steady": (4.04, 0.28, 0.53, 0, 0), "trot_level": (-1.42, 0, 0, -2.15, -1.10)},
    "speed": {"walk": 136, "stalk": 56, "follow": 84, "hop": 84, "run": 190, "wander": 40, "wanderMax": 68, "carry": 72,
              "trotAbove": 92, "runAbove": 240, "depthEase": 0.6},
})
BODY = "kitten"
B = BODIES[BODY]
STANCE = B["stance"]
TOE_LEN = B["toe"]  # {"F": 前足, "H": 後ろ足}


def use(name):
    """体の数値を切り替える（動きの関数は呼ばれた時にここで選んだ値を読む）。"""
    global BODY, B, STANCE, TOE_LEN
    BODY, B = name, BODIES[name]
    STANCE, TOE_LEN = B["stance"], B["toe"]
    _make_clips()


# ---- ヨタヨタ（子猫だけ・BODIES の toddle） ----
GAITS = ("walk", "trot", "stalk", "run", "hop", "carry", "carryTrot")
TODDLE = True  # headfit.py は False にして、ヨタヨタを除いた走りの体で首の打ち消しを解く
_CYCLE = (0, 1, 0.0)  # 今つくっている姿勢の (区間の中の何周期目, 周期の数, 強さ)＝gait() が足を置く幅のばらつきに使う


def cycles():
    """足の運びの1区間に並べる周期の数（アプリはこの区間を1周期として gaitPhase でこする＝stride はこの倍で書き出す）。"""
    return B["toddle"]["cycles"] if TODDLE and B.get("toddle") else 1


def clip_stride():
    """cat-clips.json に書く歩幅＝1区間で進む距離。"""
    only = B.get("clips")
    return {k: round(v * (cycles() if k in GAITS else 1), 4) for k, v in STRIDE.items() if not only or k in only}


def toddled(name, base):
    """足の運び base（1周期の関数）を cycles 周期並べ、子猫ならヨタヨタを重ねる。"""
    def fn(t):
        global _CYCLE
        n = cycles()
        k = min(int(t * n), n - 1)
        u = t * n - k
        g = B["toddle"]["gain"][name] if n > 1 else 0.0
        _CYCLE = (k, n, g)
        try:
            p = base(u)
        finally:
            _CYCLE = (0, 1, 0.0)
        if g:
            toddle(p, name, u, k, n, g)
        return p
    fn.__name__ = name
    fn.__doc__ = base.__doc__
    return fn


def toddle(p, name, u, k, n, g):
    """子猫のヨタヨタ（足の運びの上に足す）。u＝周期の中の位置・k＝何周期目・g＝強さ。
    ①頭が重い＝足が着いて体が沈んだ少し後に、首と頭が遅れて下がる（うなずく）・左右にも遅れて傾く
    ②ふらつく＝体重の左右の移りが大きく、区間全体（cycles 周期）でゆっくり左右へよれる
    ③つんのめる＝最後の周期で、前足が着いた所で胸から前へ落ち、頭がかくんと下がってから跳ね戻る（走りではやらない）
    ⚠️ 足先の道（着く所・離れる所）は変えない＝描く側の plantFeet が動きの足の道から着いている間を拾っている。"""
    T = (k + u) / n
    tw = B["toddle"]
    # 走りは1周期に1回大きく受ける・ほかは1周期に2回足が着く（nod＝猫ごとに足の運びで変える）
    f = tw.get("nod", {}).get(name, 1 if name == "run" else 2)
    nod = math.cos(TAU * f * (u - 0.08))  # ＋＝頭が下がる（体が沈んだ少し後）
    weight = math.sin(TAU * (u - 0.06))
    roll = math.sin(TAU * (u - 0.16))  # 頭の傾きは体重の移りより遅れる
    p.r("Spine_3", x=3 * g * nod, z=-1.5 * g * math.sin(TAU * T + 1.0))
    p.r("Head_0", x=1.5 * g * nod, y=-3.5 * g * roll, z=2.5 * g * math.sin(TAU * (u - 0.2)))
    p.l("Hips", dx=0.004 * g * weight + 0.004 * g * math.sin(TAU * T))
    p.r("Hips", y=-2.5 * g * weight, z=2.2 * g * math.sin(TAU * T + 1.0))
    if name != "run" and k == n - 1:
        s0, w = tw.get("lurch", (0.18, 1.0))  # つんのめりの始まり（周期の中）と長さの倍率＝最後の周期の中で終わる（s0 + 0.6w < 1）
        g *= tw.get("lurch_gain", {}).get(name, 1.0)  # つんのめりの強さ（足の運びごと）
        e = smooth((u - s0) / (0.1 * w)) * (1 - smooth((u - s0 - 0.14 * w) / (0.28 * w)))
        back = bump(u, s0 + 0.24 * w, s0 + 0.6 * w)
        p.r("Hips", x=3 * g * e)
        p.l("Hips", dz=-0.006 * g * e)
        p.r("Spine_2", x=2 * g * e)
        p.r("Spine_3", x=6 * g * e - 2 * g * back)
        p.r("Head_0", x=3 * g * e - 3 * g * back)
    return p


TAIL = ["TailBase", "Tail_0", "Tail_1", "Tail_2", "Tail_3", "Tail_4"]
SPINE = ["Spine_0", "Spine_1", "Spine_2"]
STRIDE = {"walk": 0.40, "trot": 0.60, "run": 0.85, "dribble": 0.60, "hop": 0.32, "carry": 0.40, "carryTrot": 0.60}


def smooth(x):
    x = min(max(x, 0.0), 1.0)
    return x * x * (3 - 2 * x)


def bump(x, a, b):
    """a〜b の間だけ 0→1→0 になる山。"""
    if x <= a or x >= b:
        return 0.0
    return math.sin(math.pi * (x - a) / (b - a))


def swing_toe(p, leg, pt, s, pitch_end, curl):
    """振り出し中の指。着地の終わりは指を床に平らに残していた（−pitch_end）ので、そこから丸めへつなぐ。
    返り値＝垂れた指先が床に潜らないための、指の付け根の高さ。"""
    toe = -pitch_end * (1 - smooth(s / 0.3)) + curl * math.sin(math.pi * s)
    p.r(leg_toe(leg), x=toe)
    return TOE_LEN[leg[0]] * math.sin(math.radians(max(pt + toe, 0))) + 0.004 * math.sin(math.pi * s)


def stand_feet(p):
    for leg, v in STANCE.items():
        p.feet[leg] = v
    return p


def gait(p, t, stride, duty, offsets, lift, pitch, track=1.0):
    """足を周期で動かす。offsets＝足ごとの接地の位相、duty＝接地している割合。
    track＝足を置く左右の幅（1＝立った時のまま。猫は歩く時、足を体の中心線の近くに置く）。"""
    excursion = stride * duty
    lift = {k: v * B.get("step_lift", 1.0) for k, v in lift.items()}
    for leg, off in offsets.items():
        x, y0, _ = STANCE[leg]
        x *= track
        ph = (t - off) % 1.0
        cyc, n, g = _CYCLE
        if g:  # ヨタヨタ＝1歩ごとに足を置く幅がばらつく（振り出しの間に次の幅へ移る＝着いている間は動かない）
            j = B["toddle"]["jitter"][leg]
            step = math.floor(t + cyc - off)
            now, nxt = j[step % n], j[(step + 1) % n]
            s_ = (ph - duty) / (1 - duty) if ph >= duty else 0.0
            x += math.copysign(g * (now + (nxt - now) * smooth(s_)), x)
        if ph < duty:
            y = y0 - excursion / 2 + excursion * (ph / duty)
            z = 0.0
            pt = pitch * smooth((ph / duty - 0.7) / 0.3)  # 蹴り出す前にかかとが上がる
            p.r(leg_toe(leg), x=-pt)  # 指は床に平らに残す（一緒に回すと指先が床に潜る）
        else:
            s = (ph - duty) / (1 - duty)
            y = y0 + excursion / 2 - excursion * smooth(s)
            z = lift[leg[0]] * math.sin(math.pi * s) ** 0.8
            if leg[0] == "F":
                # 前足は振り出しの前半で手首を大きく丸めて（指が後ろへ垂れる）手首を体の下へ運び、着く前に伸ばす。
                # ⚠️ 手首を丸めないと、後ろに残った足先へ向けてひじが後ろ上へ跳ね上がる（「骨折」に見えた）
                pt = pitch + (75 - pitch) * smooth(s / 0.3) - 75 * smooth((s - 0.45) / 0.45)
            else:
                pt = pitch * (1 - smooth(s / 0.6))  # 振り出しで足首を戻す
            z = max(z, swing_toe(p, leg, pt, s, pitch, 35))
        p.feet[leg] = (x, y, z)
        p.foot_pitch[leg] = pt
    return p


def tail_sway(p, t, amp, base=None, speed=1):
    for i, b in enumerate(TAIL):
        p.r(b, z=amp * (0.4 + 0.15 * i) * math.sin(TAU * speed * t - 0.6 * i))
        if base:
            p.r(b, x=base[i])
    return p


# ---- 動き ----

def stand(t):
    """立ってじっとしている。息で体がわずかに上下し、しっぽがゆっくり揺れる。"""
    p = stand_feet(Pose())
    breath = math.sin(TAU * 2 * t)
    p.l("Hips", dz=0.002 * breath)
    p.r("Spine_1", x=-0.6 * breath)
    p.r("Spine_2", x=0.4 * breath)
    # 体重をゆっくり左右へ移す（じっと立っていても、4本に均等には乗っていない）
    lean = math.sin(TAU * t)
    p.l("Hips", dx=0.004 * lean)
    p.r("Hips", y=-0.8 * lean)
    p.r("Spine_2", y=0.8 * lean)
    p.r("Head_0", x=1.0 * math.sin(TAU * t + 0.5), y=-0.6 * lean)
    tail_sway(p, t, 5)
    # 耳のぴくっ・しっぽの先の動きは描く側で不規則に足す（毎回同じ時刻に動くと機械に見える）
    return p


def walk(t):
    """歩く（後ろ左→前左→後ろ右→前右の順に着く）。腰と肩が互い違いに振れて背骨が左右にうねり、
    足が着くたびに腰・肩が沈む。頭は体の揺れを打ち消して、ほぼ動かさない。"""
    p = Pose()
    gait(p, t, STRIDE["walk"], 0.62, {"HL": 0.0, "FL": 0.25, "HR": 0.5, "FR": 0.75}, {"F": 0.045, "H": 0.04}, 30,
         track=0.8)
    s1, c1 = math.sin(TAU * t), math.cos(TAU * t)
    c2 = math.cos(TAU * 2 * t)
    # 立ち姿の前足はほぼ伸びきり＝歩く時は体を少し低くして、前に出した足に届く余裕を作る。
    # 腰は後ろ足が着く時（t=0・0.5）に沈み、肩は前足が着く時（t=0.25・0.75）に沈む＝胴が前後に小さくシーソーする
    p.l("Hips", dz=-0.014 - 0.006 * c2)
    seesaw = -1.5 * c2  # ＋＝前下がり。t=0（腰が低い）で前上がり
    p.r("Hips", x=seesaw)
    # 腰：着いている後ろ足の側へ寄り、振り出す足の側が下がり、前へ出した足の側の腰が前へ出る
    hip_yaw = -5.0 * c1     # t=0＝左後ろ足が前に着く＝腰は右を向く
    chest_yaw = -3.5 * s1   # t=0.25＝左前足が前に着く＝肩は右を向く（腰から 1/4 周期遅れ＝背骨のうねりが後ろから前へ伝わる）
    weight = math.sin(TAU * (t - 0.06))
    p.l("Hips", dx=0.007 * weight)
    p.r("Hips", y=-3.0 * weight, z=hip_yaw)
    bend = chest_yaw - hip_yaw
    p.r("Spine_0", z=0.4 * bend, y=1.2 * weight)
    p.r("Spine_1", z=0.35 * bend, y=1.2 * weight, x=2)
    p.r("Spine_2", z=0.25 * bend, y=1.6 * weight)
    # 首と頭で、胴の揺れ（左右の向き・前後のシーソー・傾き）を打ち消す。足が着くたびに、ほんの少しだけうなずく
    p.r("Spine_3", z=-0.5 * chest_yaw, x=-0.5 * seesaw)
    p.r("Head_0", z=-0.4 * chest_yaw, x=-0.5 * seesaw + 1.2 * c2, y=-1.0 * weight)
    # しっぽ：腰の振れが、付け根から先へ遅れて伝わる
    for i, b in enumerate(TAIL):
        p.r(b, z=(2.0 + 1.6 * i) * math.sin(TAU * t - 1.2 - 0.55 * i))
    if B.get("tail_flow"):  # 長いしっぽ＝立てたまま、足が着くたびの弾みが先へ遅れて伝わる
        tail_flow(p, t, **B["tail_flow"]["walk"])
    else:
        p.r("Tail_1", x=-2.0 * c2)
        p.r("Tail_3", x=2.5 * math.cos(TAU * 2 * t - 1.0))
    return p


def stalk(t, stride=None):
    """忍び足（身を低くしたまま歩く）。獲物のそばで、チョンの合間に寄る・向き直る時。歩幅は歩きと同じ。
    頭は低く前へ出して獲物から目を離さず、しっぽは低く後ろへ流して先だけ動かす。
    ⚠️ ふつうの歩きでチョンの合間を寄ると、数歩ごとに体が「構え⇄ふつうの高さ」、しっぽが「低く⇄高く巻く」を往復して、せかせかして見えた。"""
    p = Pose()
    gait(p, t, STRIDE["walk"] if stride is None else stride, 0.66, {"HL": 0.0, "FL": 0.25, "HR": 0.5, "FR": 0.75},
         {"F": 0.035, "H": 0.03}, 24, track=0.85)
    c1, c2 = math.cos(TAU * t), math.cos(TAU * 2 * t)
    crouch_body(p, 0.45)
    p.l("Hips", dz=-0.006 - 0.004 * c2)
    weight = math.sin(TAU * (t - 0.06))
    p.l("Hips", dx=0.006 * weight)
    p.r("Hips", y=-2.0 * weight, z=-4.0 * c1)
    p.r("Spine_0", z=1.5 * c1)
    p.r("Spine_1", z=1.2 * c1)
    # 頭は体の揺れを打ち消して動かさない
    p.r("Spine_3", z=1.0 * c1)
    p.r("Head_0", z=1.2 * c1)
    if B.get("tail_flow"):
        tail_flow(p, t, **B["tail_flow"]["stalk"])
    else:
        tail_pose(p, 0.2, 0.5)
    p.r("Tail_3", z=8 * math.sin(TAU * t - 1.0))
    p.r("Tail_4", z=12 * math.sin(TAU * t - 1.6))
    ears(p, back=-6)
    return p


def trot(t, held=False):
    """速足（斜めの足が一緒に着く）。歩きより歩幅が長く、足が着くたびに体が弾む。頭は低めに前へ、しっぽは後ろへ流す。
    held＝くわえて速足で運ぶ（carry_trot）＝頭は carry_head に任せる（低く前へ出さない・うなずかない）。"""
    p = Pose()
    gait(p, t, STRIDE["trot"], 0.46, {"HL": 0.0, "FR": 0.03, "HR": 0.5, "FL": 0.53}, {"F": 0.06, "H": 0.05}, 32,
         track=0.75)
    s1 = math.sin(TAU * t)
    c2 = math.cos(TAU * 2 * (t - 0.04))
    crouch_body(p, 0.18, head=not held)
    # 着くたびに沈み、踏み切って浮く（くわえている時は弾みを抑える＝頭の上下を首で打ち消しきれず、頭が1コマ 1.3pt 動いた）
    p.l("Hips", dz=-0.022 - (0.005 if held else 0.009) * c2)
    p.r("Hips", y=-1.5 * s1, z=-3.0 * math.cos(TAU * t))
    p.r("Spine_0", z=2.0 * math.cos(TAU * t))
    p.r("Spine_1", z=1.5 * math.cos(TAU * t), x=1.0 * c2)
    p.r("Spine_2", y=1.5 * s1)
    if not held:
        p.r("Head_0", x=4 - 1.5 * c2, y=-1.0 * s1)
    for i, b in enumerate(TAIL):
        p.r(b, z=(1.5 + 1.2 * i) * math.sin(TAU * t - 1.0 - 0.5 * i))
    if B.get("tail_flow"):
        tail_flow(p, t, **B["tail_flow"]["trot"])
    else:
        tail_pose(p, 0.3, 0.45)
        p.r("Tail_0", x=3.0 * c2)
        p.r("Tail_2", x=-4.0 * math.cos(TAU * 2 * (t - 0.04) - 0.9))
        p.r("Tail_4", x=-5.0 * math.cos(TAU * 2 * (t - 0.04) - 1.8))
    ears(p, back=-4)
    return p


def tail_pose(p, lift, curl=1.0):
    """しっぽの高さ。lift 1＝立てる（モデルのまま）・0＝後ろへ水平・−1＝垂らす。curl 1＝先が前へ丸まる（モデルのまま）・0＝まっすぐ。"""
    drop = 1 - lift
    for b, k in zip(TAIL, (-38, -12, -10, -12, -6, -4)):
        p.r(b, x=k * drop)
    p.r("Tail_3", x=-30 * (1 - curl))
    p.r("Tail_4", x=-30 * (1 - curl))
    return p


def tail_wrap(p, yaws, tilt=0.0):
    """しっぽを、付け根から順に世界の縦軸のまわりに曲げる（＋で猫の右へ・−で左へ巻く）。上下の角度（x）を全部置いた後に呼ぶ。
    tilt＝腰（Hips）の前後の傾き（x）。
    ⚠️ 下げたしっぽを z で曲げると、親の傾いた軸のまわり＝しっぽ自身のねじれになる。だから親までの傾きを戻した軸で回す。"""
    for b, yaw in zip(TAIL, yaws):
        if yaw:
            p.turn(b, yaw, tilt)
        tilt += p.rot.get(b, (0, 0, 0))[0]
    return p


# 立ち姿（姿勢を何も置かない時）のしっぽの節の仰角（度・後ろ水平 0・上＋）。子猫・マンチカンとも同じ（kitten.py の tail_rest でそろえてある）
TAIL_REST = (54, 54, 68, 70, 68, 75)


def tail_flow(p, u, shape, amp, at=0.0, lag=0.5, freq=1, side=None, side_at=0.0, side_lag=0.6):
    """長いしっぽ（マンチカン・BODIES の tail_flow）。節ごとの仰角（度・後ろ水平 0・上＋）を shape にして、
    上下の波（amp＝節ごとの振れ幅・at＝付け根が上がる時刻・lag＝1節ごとの遅れ（ラジアン））を付け根から先へ遅れて伝える。
    腰（Hips）の前後の傾きは打ち消す＝体が弾んでも形は shape のまま、波だけが遅れて動く。
    回転は骨組みの軸のまわり＝親の X の回りがそのまま足し算になる（＋x で上がる）。
    side＝左右の揺れ（節ごとの振れ幅・度）＝足の運びの1区間（cycles 周期＝3歩くらい）で1往復、付け根から先へ side_lag ずつ遅れる
    （1歩ごとに振るとせかせかする）。節の向き（立っている・寝ている）に合わせた軸で振る＝立てたしっぽを縦の軸で回すと、ねじれるだけで横へ振れない。
    side があれば、それまでに置いた左右（y・z）は置き換える。"""
    cyc, n, _ = _CYCLE
    T = (cyc + u) / n  # 区間の中の位置
    prev = p.rot.get("Hips", (0, 0, 0))[0]
    for i, b in enumerate(TAIL):
        e = shape[i] + amp[i] * math.cos(TAU * freq * (u - at) - lag * i) - TAIL_REST[i]
        x = e - prev
        if side:
            # 親までの傾きを除いた、この節の向き（仰角）＝その向きに直交する縦の面の軸で振る（Euler XYZ＝x の後に y・z）
            f = math.radians(e + TAIL_REST[i] - prev)
            a = side[i] * math.sin(TAU * (T - side_at) - side_lag * i)
            p.rot[b] = (x, -a * math.sin(f), a * math.cos(f))
        else:
            p.r(b, x=x - p.rot.get(b, (0, 0, 0))[0])
        prev = e
    return p


def ears(p, back=0.0, out=0.0):
    """耳。back＞0 で後ろへ寝かせる（イカ耳）、out＞0 で横へ開く。"""
    p.r("Ear_L", x=-back, y=-out)
    p.r("Ear_R_0", x=-back, y=out)
    return p


def crouch_body(p, a, head=True):
    """身を低くする。a＝0〜1。頭は低く前へ、顔は前を向いたまま（head＝False で体だけ＝くわえて速足で運ぶ）。"""
    p.l("Hips", dy=0.015 * a, dz=-0.13 * a * B["low"])
    if not head:
        return p
    p.r("Spine_3", x=30 * a)
    p.r("Head_0", x=-16 * a)
    p.r("Head_1", x=-8 * a)
    return p


def crouch(t):
    """カーソルに気づいて身を低くし、じっと見る。しっぽの先だけがぴくぴく動く。"""
    p = stand_feet(Pose())
    crouch_body(p, 1)
    p.l("Hips", dz=0.002 * math.sin(TAU * 2 * t))
    tail_pose(p, -0.2, 0.3)
    p.r("Tail_3", z=14 * math.sin(TAU * 3 * t))
    p.r("Tail_4", z=20 * math.sin(TAU * 3 * t - 0.8))
    ears(p, back=-8)
    return p


def wind_up(t):
    """ドリブル前の溜め。身を低くして後ろ足で交互に足踏みし、お尻を左右に振る。頭は獲物を見たまま動かさない。"""
    p = stand_feet(Pose())
    crouch_body(p, 1.15)
    sway = math.sin(TAU * t)
    p.l("Hips", dx=0.012 * sway, dz=0.004 * abs(sway))
    p.r("Hips", z=5 * sway, y=-3 * sway)
    p.r("Spine_1", z=-3 * sway)
    p.r("Spine_2", z=-2 * sway)
    p.r("Spine_3", z=-1.5 * sway)
    for leg, off in (("HL", 0.0), ("HR", 0.5)):
        x, y, _ = STANCE[leg]
        lift = bump((t - off) % 1.0, 0.0, 0.35)
        p.feet[leg] = (x + 0.012 * sway, y + 0.01, 0.018 * lift)
        p.foot_pitch[leg] = 15 * lift
    tail_pose(p, -0.1, 0.2)
    p.r("Tail_2", z=10 * sway)
    p.r("Tail_4", z=25 * math.sin(TAU * 2 * t))
    ears(p, back=-10)
    return p


PAW_IN = 0.02     # 伸ばしきった時に、前足を体の中心へどれだけ寄せるか


def paw_side(t, side):
    """前足でつつく。side＝"R"（右）／"L"（左）。t＝前足の伸び具合（頭脳の pawExtension）。0＝構え、1＝伸ばして地面のカーソルに触れた所。
    前半（〜0.35）で、前足を体の近くで持ち上げる（ひじを曲げ、手首を丸めて指を下へ垂らす＝獲物の上で構える）。
    後半で、前下へ振り下ろして指の腹で触れる（触れる時に手首を平らに伸ばす）。頭脳は 0.3〜0.8 で構えて止まることがある。
    猫の叩き方＝持ち上げてから上から押さえる順にする（持ち上げと前へ出すのを同時に進めない）。
    ⚠️ 手首を反らす（foot_pitch を負）と指が上を向いて「骨折」に見えた。"""
    s = 1 if side == "R" else -1  # 右＝1。猫の右は −X
    leg = "F" + side
    p = stand_feet(Pose())
    crouch_body(p, 0.45)
    lift = smooth(t / 0.3) * (1 - smooth((t - 0.7) / 0.28))  # 持ち上がり（触れる時に 0 へ）
    e = smooth((t - 0.3) / 0.7)  # 前へ出す（持ち上げ終わってから）
    back = 0.025 * bump(t, 0.0, 0.6)  # 持ち上げる間は少し手前へ引く（溜め）
    lean = smooth(t / 0.4)
    p.l("Hips", dx=0.012 * s * lean, dy=-0.012 * e)  # 体重を反対の足へ逃がし、振り下ろす時に少し前へ乗り出す
    p.r("Spine_2", y=4 * s * lean)
    x, y, _ = STANCE[leg]
    pt, toe = 75 * lift, 30 * lift
    # 丸めて垂らした指先が床に潜らない高さ（歩きの振り出しと同じ）
    clear = TOE_LEN[leg[0]] * math.sin(math.radians(min(pt + toe, 90))) + 0.003 * lift
    p.feet[leg] = (x + s * PAW_IN * e, y + back - B["paw_reach"] * e, max(0.06 * lift, clear))
    p.foot_pitch[leg] = pt
    p.r(leg_toe(leg), x=toe)
    p.r("Head_0", x=4 + 8 * e, z=-6 * s * t)
    tail_pose(p, 0.2, 0.5)
    ears(p, back=-6)
    return p


def leg_toe(leg):
    return {"FL": "FrontLeg_L_3", "FR": "FrontLeg_R_3", "HL": "HindLeg_L_3", "HR": "HindLeg_R_3"}[leg]


def paw(t):
    """右の前足でつつく。"""
    return paw_side(t, "R")


def paw_left(t):
    """左の前足でつつく（右の鏡写し）。"""
    return paw_side(t, "L")


# 肉球のチョン（横払い paw swipe）。子猫のチョンの主役（つま先でつつく paw は1種類として残す）。
SWIPE_HIT = 0.35    # ここまでで振りかぶり（外・上へ）、残りで横へ払う＝頭脳の構え（Tap の hover）と同じ値
SWIPE_OUT = 0.065   # 振りかぶる時に、前足を立った所から外へ出す量
SWIPE_IN = 0.05     # 払い終わり（カーソルに触れる所）で、立った所から内へ寄せる量＝頭脳の tapLane 前後
SWIPE_LIFT = 0.095  # 振りかぶった時の指の付け根の高さ
SWIPE_ROLL = (60, 35)   # 肉球を内へ向けるひねり（振りかぶった所・触れる所＝度）
SWIPE_PITCH = (55, 20)  # 手首の丸め（同）


def swipe_side(t, side):
    """肉球で横から払う。side＝"R"／"L"。t＝前足の伸び具合（頭脳の pawExtension）。0＝構え（paw_side(0) と同じ姿勢）、1＝カーソルに触れた所。
    〜SWIPE_HIT：前足を持ち上げながら外・少し前へ振りかぶる（手首を丸め、肉球を内へ向ける）。
    残り：外へふくらむ弧で、前へ出しながら内へ払い、床すれすれでカーソルの外側から触れる（ボクシングのフック）。
    触れた後に内へ振り抜く分は、頭脳がカーソルを内寄りへ弾き、描く側の IK が前足を付いて行かせる。"""
    s = 1 if side == "R" else -1  # 右＝1。猫の右は −X
    leg = "F" + side
    p = stand_feet(Pose())
    crouch_body(p, 0.45)
    x0, y0, _ = STANCE[leg]
    a = smooth(t / SWIPE_HIT)                          # 振りかぶり
    e = smooth((t - SWIPE_HIT) / (1 - SWIPE_HIT))      # 払い
    reach = B["paw_reach"]
    xa, ya = x0 - s * SWIPE_OUT, y0 - 0.25 * reach     # 振りかぶった所
    xc, yc = x0 + s * SWIPE_IN, y0 - 0.65 * reach      # 触れる所
    q = math.pi / 2 * e  # 外へふくらむ弧＝前へは早く、内へは遅れて
    x = x0 + (xa - x0) * a + (xc - xa) * (1 - math.cos(q))
    y = y0 + (ya - y0) * a + (yc - ya) * math.sin(q)
    roll = SWIPE_ROLL[0] * a + (SWIPE_ROLL[1] - SWIPE_ROLL[0]) * e
    pt = SWIPE_PITCH[0] * a + (SWIPE_PITCH[1] - SWIPE_PITCH[0]) * e
    toe = 30 * a - 20 * e
    # 丸めた指先・ひねった肉球の縁が床に潜らない高さ
    clear = (TOE_LEN[leg[0]] * math.sin(math.radians(min(pt + toe, 90))) * math.cos(math.radians(roll))
             + 0.012 * math.sin(math.radians(roll)) + 0.003 * a)
    z = SWIPE_LIFT * a * (1 - smooth((e - 0.25) / 0.75))
    p.feet[leg] = (x, y, max(z, clear))
    p.foot_pitch[leg] = pt
    p.foot_turn[leg] = (-s * roll, s * (20 * a - 10 * e))  # 肉球を内へ（右前足は +X へ向ける）・指先を少し内へ
    p.r(leg_toe(leg), x=toe)
    lean = smooth(t / 0.4)
    p.l("Hips", dx=0.012 * s * lean, dy=-0.010 * e)  # 体重を反対の足へ逃がし、払う時に少し前へ乗り出す
    p.r("Spine_2", y=4 * s * lean, z=s * (-5 * a + 10 * e))  # 振りかぶる側へ胸をひねってから、払う側へ
    p.r("Head_0", x=4 + 8 * e, z=-6 * s * t)
    tail_pose(p, 0.2, 0.5)
    ears(p, back=-6)
    return p


def swipe(t):
    """右の前足で横から払う（内＝左へ）。"""
    return swipe_side(t, "R")


def swipe_left(t):
    """左の前足で横から払う（右の鏡写し）。"""
    return swipe_side(t, "L")


def jump(t):
    """ビクッ。一瞬沈んで、背中を丸めて跳ね上がり、着地して戻る。"""
    p = stand_feet(Pose())
    sink = bump(t, 0.0, 0.25)
    air = bump(t, 0.12, 0.62)
    p.l("Root", dz=0.11 * air ** 0.8)
    p.l("Hips", dz=-0.035 * sink - 0.02 * bump(t, 0.55, 0.8))
    arch = smooth(t / 0.2) * (1 - smooth((t - 0.55) / 0.4))
    # 背中の真ん中だけを山にして、肩の高さは保つ（胸ごと持ち上げると、床に着いた前足が突っ張る）
    p.r("Spine_0", x=-14 * arch)
    p.r("Spine_1", x=5 * arch)
    p.r("Spine_2", x=18 * arch)
    p.r("Spine_3", x=-18 * arch)
    p.r("Head_0", x=6 * arch)
    # 空中では足先を少し寄せて引き上げる（背中を丸めて体が上がる分、足を伸ばしきらない）
    for leg in STANCE:
        x, y, _ = STANCE[leg]
        p.feet[leg] = (x * (1 - 0.15 * air), y * (1 - 0.1 * air), (0.09 if leg[0] == "F" else 0.05) * air)
        p.foot_pitch[leg] = 25 * air
    tail_pose(p, 1.0 + 0.15 * arch, 1 - arch)
    ears(p, back=35 * arch)
    return p


def look_around(t):
    """見失ってキョロキョロ。左を見て止まり、右を見て止まり、正面に戻る。"""
    p = stand_feet(Pose())
    k = [(0.0, 0), (0.12, 0), (0.28, 38), (0.45, 38), (0.62, -38), (0.8, -38), (0.95, 0), (1.0, 0)]
    yaw = 0.0
    for (t0, a0), (t1, a1) in zip(k, k[1:]):
        if t0 <= t <= t1:
            yaw = a0 + (a1 - a0) * smooth((t - t0) / (t1 - t0))
    p.r("Spine_3", z=yaw * 0.35)
    p.r("Head_0", z=yaw * 0.4, y=-yaw * 0.12)
    p.r("Head_1", z=yaw * 0.25)
    p.r("Spine_2", z=yaw * 0.1)
    tail_pose(p, 0.7, 0.8)
    p.r("Tail_3", z=-yaw * 0.4)
    ears(p, out=abs(yaw) * 0.2)
    return p


def sit_body(p):
    """座る：お尻を床につけ、胸を起こす。後ろ足はかかとまで床に寝かせ、前足はまっすぐ立てる。"""
    for leg, v in B["sit"].items():
        p.feet[leg] = v
    p.foot_pitch["HL"] = p.foot_pitch["HR"] = -72
    dz, tilt, chest = B["sit_body"]
    p.l("Hips", dy=0.03, dz=dz)
    p.r("Hips", x=tilt)
    p.r("Spine_1", x=chest)
    p.r("Spine_2", x=chest)
    p.r("Spine_3", x=30)
    p.r("Head_0", x=15)
    p.r("Head_1", x=10)
    sit_tail(p)
    return p


def sit_tail(p, tail=(0, 0, 44, -13, 8, 2), wrap=(0, 45, 45, 35, 20, 10)):
    """座った時のしっぽ：床に下ろして、体の右へ回して前へ巻く。"""
    tail_pose(p, 0.0, 0.0)
    for b, x in zip(TAIL, tail):
        p.r(b, x=x)
    tail_wrap(p, wrap, tilt=p.rot["Hips"][0])
    return p


def sit(t):
    p = sit_body(Pose())
    breath = math.sin(TAU * 2 * t)
    p.r("Spine_1", x=-0.8 * breath)
    p.r("Head_0", z=5 * math.sin(TAU * t))
    p.r("Tail_4", z=10 * bump(t, 0.3, 0.5))
    return p


def groom(t):
    """座って右の前足を口元へ上げ、なめる。"""
    p = sit_body(Pose())
    lick = math.sin(TAU * 3 * t)
    p.feet["FR"] = (-0.03, -0.27, 0.27 + 0.01 * lick)
    p.foot_pitch["FR"] = -80
    p.r("Spine_3", x=8)
    p.r("Head_0", x=18 + 6 * lick, z=-12)
    p.r("Head_1", x=5)
    p.r("Jaw", x=6 * max(lick, 0))
    ears(p, back=5)
    return p


def yawn(t):
    """座ったまま、あくび。頭を上げて口を開け、耳を寝かせ、戻る。"""
    p = sit_body(Pose())
    o = smooth(t / 0.3) * (1 - smooth((t - 0.6) / 0.3))
    p.r("Head_0", x=-18 * o)
    p.r("Spine_3", x=-6 * o)
    p.r("Jaw", x=28 * o)
    ears(p, back=25 * o, out=10 * o)
    p.r("Spine_1", x=-3 * o)
    return p


MEOW_LIFT = (0.0, 0.22, 0.78, 1.0)   # 頭を上げ始める・上げきる・下ろし始める・戻りきる（区間の割合）
MEOW_HEAD = (-5, -12, -4)            # 上げた頭（Spine_3・Head_0・Head_1 の x・度）＝あごを少し上げて相手へ首を伸ばす
MEOW_JAW = (0.20, 0.34, 0.58, 0.74)  # 口を開け始める・開けきる（「にゃ」）・閉じ始める・閉じきる（「ー」は少しすぼめながら）
MEOW_JAW_OPEN = 12                   # 口の開き（度）＝あくび 28 の半分より小さく（口の中は無い＝開けすぎると「ω」の下の皮が伸びる）


def meow(t):
    """立ったまま「にゃー」（しっぽをチョンチョンされた兄が振り向いて鳴く）。頭を少し上げて首を伸ばし、
    口を少しだけ開けて「にゃ」・少しすぼめて「ー」・閉じて頭を戻す。振り向くのは体の向き（頭脳）と見る先（描く側）＝ここでは頭を左右へ回さない。"""
    p = stand(0.15 * t)
    a0, a1, a2, a3 = MEOW_LIFT
    up = smooth((t - a0) / (a1 - a0)) * (1 - smooth((t - a2) / (a3 - a2)))
    for b, x in zip(("Spine_3", "Head_0", "Head_1"), MEOW_HEAD):
        p.r(b, x=x * up)
    p.r("Spine_2", x=-2 * up)
    j0, j1, j2, j3 = MEOW_JAW
    o = smooth((t - j0) / (j1 - j0)) * (1 - 0.35 * smooth((t - j1) / (j2 - j1))) * (1 - smooth((t - j2) / (j3 - j2)))
    p.r("Jaw", x=MEOW_JAW_OPEN * o)
    ears(p, back=-6 * up, out=4 * o)  # 耳は少し前へ（相手に向けて）・鳴く間だけ少し開く
    return p


# 伸び（stretch・自由時間に寝て、しばらくして自分で起きた時）。
# 立った所から、前伸び（前足を1本ずつ前へ踏み出して胸を床へ下ろす・お尻は高いまま・しっぽを立て・首を起こしてあくび）→
# 前足を戻して立つ→後ろ伸び（体を前へ移して、片方の後ろ足を後ろへまっすぐ伸ばす）→戻して立つ。ループしない（頭脳が actionTime ÷ 長さでこする）。
#   reach＝前足を前へ出す量・bow＝胸を下げる（Hips の x・＋で前が下がる）・drop＝腰の下げ・sway＝背中を反らす（Spine_1・2 の x）
#   neck＝首・頭を起こす（Spine_3・Head_0）・jaw＝あくびの口（度・あくび 28）・hind＝後ろ足を後ろへ（y）・持ち上げ（z）・fwd＝後ろ伸びで体を前へ
STRETCH = {"reach": 0.20, "bow": 36, "drop": 0.04, "sway": -6, "neck": (-24, -14), "jaw": 28,
           "hind": (0.045, 0.025), "fwd": 0.025}
STRETCH_MOUTH = (0.17, 0.25, 0.40, 0.48)  # 口を開け始める・開けきる・閉じ始める・閉じきる（区間の割合）


def stretch(t):
    """伸び（前伸び→後ろ伸び）。足は step_foot で1本ずつ踏み出す・体は遅れて下りる（一斉に動かすと機械に見える）。"""
    c = dict(STRETCH, **B.get("stretch", {}))
    p = stand(0.2 * t)
    # ---- 前伸び（0.02〜0.56）：右→左の順に前足を前へ・胸を下ろして止まり（少し震える）・左→右の順に戻す
    for leg, t0, t1 in (("FR", 0.06, 0.18), ("FL", 0.14, 0.25)):
        x, y, _ = STANCE[leg]
        fwd = (x * 0.9, y - c["reach"], 0)
        back = 0.46 if leg == "FL" else 0.50
        step_foot(p, leg, t, [(t0, t1, fwd, 0.03, 0.0), (back, back + 0.08, STANCE[leg], 0.03, 0.0)], STANCE[leg])
    bow = smooth((t - 0.03) / 0.24) * (1 - smooth((t - 0.44) / 0.14))
    bow *= 1 + 0.03 * math.sin(TAU * 7 * t) * bump(t, 0.28, 0.44)  # 伸びきった所で小さく震える
    for leg in ("FL", "FR"):  # 胸が下りるにつれて前腕を床に寝かせる
        p.foot_pitch[leg] -= 65 * bow
    p.r("Hips", x=c["bow"] * bow)
    p.l("Hips", dz=-c["drop"] * bow)
    p.r("Spine_1", x=c["sway"] * bow)
    p.r("Spine_2", x=c["sway"] * bow)
    p.r("Spine_3", x=c["neck"][0] * bow)
    p.r("Head_0", x=c["neck"][1] * bow)
    # 伸びきった所で口を大きく開けて（あくびと同じ 28°）少し開けたまま・閉じる＝STRETCH_MOUTH
    # （耳は描く側のイカ耳＝CatRenderer.stretchEars）
    m0, m1, m2, m3 = STRETCH_MOUTH
    yawn_ = smooth((t - m0) / (m1 - m0)) * (1 - smooth((t - m2) / (m3 - m2)))
    p.r("Jaw", x=c["jaw"] * yawn_)
    p.r("Head_0", x=-6 * yawn_)
    # ---- 後ろ伸び（0.58〜0.96）：体を前へ移し、左の後ろ足を後ろへまっすぐ伸ばして少し浮かせ・戻す
    hb = smooth((t - 0.58) / 0.12) * (1 - smooth((t - 0.86) / 0.1))
    p.l("Hips", dy=-c["fwd"] * hb, dx=-0.006 * hb, dz=-0.014 * hb)  # 体重を前と右へ（伸ばす左の反対）・腰を少し落とす（伸ばした足が突っ張らない）
    p.r("Spine_2", x=-3 * hb)
    x, y, _ = STANCE["HL"]
    step_foot(p, "HL", t, [(0.64, 0.74, (x * 0.9, y + c["hind"][0], c["hind"][1]), 0.02, -35),
                                (0.84, 0.95, STANCE["HL"], 0.02, 0.0)], STANCE["HL"])
    p.r("Hips", y=-3 * hb)
    p.r("Head_0", x=4 * hb)
    tail_pose(p, 1.0 - 0.2 * bow - 0.3 * hb, 1.0 - 0.4 * max(bow, hb))  # しっぽは立てたまま（伸ばす間は先を少し伸ばす）
    return p


# 丸まる寝姿の形（子猫）。猫ごとに違う所は BODIES の sleep に書く（同じ名前で上書き）
# 足は C の字の内側へたたむ（胸は左へ約 90° 回っている＝足先も胸・腰の向きへ yaw で回す）。手首・かかとを床に寝かせて、指は平らに（toe）。
# ⚠️ 前は足先を立った時の前の方へ置いていた＝前足が胸の右横から背中の側へ突き出て、腹側から見ると体の作りが分からなかった
SLEEP = {"tail": (-59, 6, 30, 12, 10, 8), "wrap": (0, -12, -34, -48, -52, -50), "head": (26, 14, 38, 8, -18),
         "feet": {"FL": (0.27, 0.17), "FR": (0.28, -0.02), "HL": (0.15, 0.19), "HR": (-0.02, 0.16)},
         "yaw": {"FL": 90, "FR": 90, "HL": 45, "HR": 45},
         "pitch": {"F": -30, "H": -60}, "toe": {"F": 30, "H": 60},
         # 体ごと回す（度・回す中心の床の x, y）＝この形のままだと頭が真後ろ（171°）を向く＝手前を向いて寝ると背中しか見えない。
         # 回して頭を前に＝手前を向いたまま寝ても顔が前に来る。
         # 中心＝丸まった体の真ん中（回しても寝姿の場所が変わらない）。
         "spin": (-170, 0.06, 0.17)}


def sleep_pose(breath=0.0, tail=None, wrap=None, head=None):
    """丸くなって寝る。おなかを下にして足を畳み、体を C の字にきつく曲げて、あごを床に下ろして鼻先をお尻の方へ寄せ、
    しっぽを体に沿わせて鼻先まで巻く。"""
    s = dict(SLEEP, **B.get("sleep", {}))
    tail, wrap, head = tail or s["tail"], wrap or s["wrap"], head or s["head"]
    p = Pose()
    p.l("Hips", dx=-0.035, dz=-0.30 * B.get("lie", B["hip"]) + 0.003 * breath)
    deg, cx, cy = s.get("spin", (0.0, 0.0, 0.0))
    a = math.radians(deg)
    for leg, xy in s["feet"].items():
        dx, dy = xy[0] - cx, xy[1] - cy  # 足先も体と一緒に回した所へ
        p.feet[leg] = (cx + dx * math.cos(a) - dy * math.sin(a), cy + dx * math.sin(a) + dy * math.cos(a), 0)
        p.foot_pitch[leg] = s["pitch"][leg[0]]
        p.foot_turn[leg] = (0.0, s.get("yaw", {}).get(leg, 0.0) + deg)
        if s.get("toe"):
            p.r(leg_toe(leg), x=s["toe"][leg[0]])
    for b, k in (("Spine_0", 26), ("Spine_1", 28), ("Spine_2", 28), ("Spine_3", 30)):
        p.r(b, z=k)
    p.r("Hips", y=6)
    p.r("Spine_1", x=1.0 * breath, y=4)
    p.r("Spine_2", x=0.6 * breath)
    p.r("Spine_3", x=head[0])
    p.r("Head_0", x=head[1], z=head[2])
    p.r("Head_1", x=head[3], y=head[4])
    # しっぽ：まずまっすぐ水平にしてから、床へ下ろし、頭のある側へ巻く
    tail_pose(p, 0.0, 0.0)
    for b, x in zip(TAIL, tail):
        p.r(b, x=x)
    tail_wrap(p, wrap)
    ears(p, back=10, out=8)
    p.spin = (deg, cx, cy)
    return p


def sleep(t):
    """寝息でゆっくり上下する（吸うのは速く、吐くのはゆっくり）。"""
    u = (3 * t) % 1.0
    breath = smooth(u / 0.4) if u < 0.4 else 1 - smooth((u - 0.4) / 0.6)
    return sleep_pose(2 * breath - 1)


def cycle_leg(p, leg, ph, duty, y_land, exc, lift, pitch, x, trail=0.0, curl=35):
    """足1本の1周期（ph＝着いた瞬間からの位相）。着いている間は y_land から後ろへ exc 流れる（体が進む分）。
    trail＝蹴り終わった足が、前へ戻る前に後ろへ流れる量（走りの後ろ足）。"""
    if ph < duty:
        k = ph / duty
        y, z = y_land + exc * k, 0.0
        pt = pitch * smooth((k - 0.6) / 0.4)  # 蹴り出す前にかかとが上がる
        p.r(leg_toe(leg), x=-pt)  # 指は床に平らに残す
    else:
        k = (ph - duty) / (1 - duty)
        y = y_land + exc * (1 - smooth(k)) + trail * math.sin(math.pi * k) * (1 - k) ** 1.5 * 2.2
        z = lift * math.sin(math.pi * k) ** 0.8
        if leg[0] == "F":
            # 振り出しの前半で手首を大きく丸めて体の下へ運び、着く前に伸ばす（丸めないと、ひじが後ろ上へ跳ねる）
            pt = pitch + (80 - pitch) * smooth(k / 0.3) - 80 * smooth((k - 0.5) / 0.42)
        else:
            pt = pitch + 25 * bump(k, 0.0, 0.5) - (pitch + 6) * smooth((k - 0.3) / 0.6)
        z = max(z, swing_toe(p, leg, pt, k, pitch, curl))
    p.feet[leg] = (x, y, z)
    p.foot_pitch[leg] = pt


def run(t):
    """走る（猫のギャロップ）。後ろ足2本で蹴る → 体をいっぱいに伸ばして宙を飛ぶ → 前足2本で受ける →
    背中を丸めて、後ろ足を前足の着いた所の近くまで引き付ける（また宙に浮く）。
    足の着く順は 後ろ左 → 後ろ右 → 前右 → 前左（回る順＝猫・犬。前を 左→右 にすると馬の走り方になる）。
    背中は大きく曲げ伸ばしし、体は低く、頭は水平のまま前を見る。
    ⚠️ 背中が硬く体が高いまま、足だけが下で回ると馬のように見える。"""
    p = Pose()
    stride = STRIDE["run"]
    duty = {"H": 0.24, "F": 0.22}
    style = B.get("run_style", {})  # マンチカンは整ったギャロップを崩す（BODIES の run_style）
    offs = style.get("offsets", {"HL": 0.00, "HR": 0.06, "FR": 0.44, "FL": 0.52})
    plan = {leg: (offs[leg],) + B["run"][leg] for leg in ("HL", "HR", "FR", "FL")}  # 足: (着く位相, 左右の位置, 着く所の前後)
    cyc, n, g = _CYCLE
    jit = B["toddle"].get("run_jitter") if g and B.get("toddle") else None
    for leg, (off, x, y_land) in plan.items():
        d = duty[leg[0]]
        ph = (t - off) % 1.0
        cycle_leg(p, leg, ph, d, y_land, stride * d,
                  B["run_lift"][leg[0]], 38, x, trail=0.10 if leg[0] == "H" else 0.03)
        fx, fy, fz = p.feet[leg]
        s_ = (ph - d) / (1 - d) if ph >= d else 0.0
        if jit:  # 1歩ごとに着く所がばらつく（振り出しの間に次の所へ移る＝着いている間は動かない）
            step = math.floor(t + cyc - off)
            now, nxt = jit[leg][step % n], jit[leg][(step + 1) % n]
            w = smooth(s_)
            fx += math.copysign(now[0] + (nxt[0] - now[0]) * w, x)
            fy += now[1] + (nxt[1] - now[1]) * w
        if leg[0] == "F" and style.get("paddle"):  # 前足を振り出す間、外へばたつかせる
            fx += math.copysign(style["paddle"] * bump(s_, 0.1, 0.85), x)
        p.feet[leg] = (fx, fy, fz)
    flex = math.cos(TAU * (t - 0.95))   # ＋＝丸まる（後ろ足を前へ引き付けた所）・−＝伸びる
    f2 = math.cos(TAU * (t - 0.80))     # 胸の側は少し先に動く
    # 腰（骨盤）は丸まる時に下へ巻き込み、伸びる時に起きる。背骨はその逆へ曲げて、背中の真ん中を山・谷にする
    p.r("Hips", x=-24 * flex)
    p.r("Spine_0", x=22 * flex)
    p.r("Spine_1", x=15 * flex)
    p.r("Spine_2", x=9 * f2)
    # 上下：宙にいる間（t≈0.36 と 0.9 の手前）に高く、足で受ける時に沈む。⚠️ 上下は Hips で付ける＝Root を動かすと足先ごと浮く
    p.l("Hips", dy=-0.04 * flex,
        dz=B["run_dz"] + style.get("bounce", 1.0) * (0.016 * math.cos(TAU * (t - 0.36)) + 0.008 * math.cos(TAU * 2 * (t - 0.36))))
    # 頭は胴の前後の傾きを打ち消して水平に保ち、低く前へ出して前を見る
    pitch = -24 * flex + 22 * flex + 15 * flex + 9 * f2
    p.r("Spine_3", x=10 - 0.6 * pitch)
    p.r("Head_0", x=-6 - 0.35 * pitch)
    # 頭（鼻先）の高さを保つ＝背中の曲げ伸ばしで肩が上下する分を、首で打ち消す（頭の向きは逆に回して水平のまま）。
    # 本物の猫は走っても頭をほとんど動かさない（獲物から目を離さない）。打ち消さないと鼻先が1歩ごとに約 16pt 上下した。
    # 係数は headfit.py で解いた値＝走りの体の動きを変えたら解き直す（headcheck.py で確かめる）。
    c1, s1, c2, s2 = math.cos(TAU * t), math.sin(TAU * t), math.cos(TAU * 2 * t), math.sin(TAU * 2 * t)
    k = B["run_steady"]
    steady = HEAD_STEADY_GAIN * (k[0] + k[1] * c1 + k[2] * s1 + k[3] * c2 + k[4] * s2)
    p.r("Spine_3", x=steady)
    p.r("Head_0", x=-steady)
    # しっぽは低めに後ろへ流し、先を少し上へ反らせる。腰の動きを遅れて打ち消す（釣り合いを取る）
    for i, b in enumerate(TAIL[2:], 2):
        p.r(b, z=(2 + 2 * i) * math.sin(TAU * t - 0.6 * i))
    if B.get("tail_flow"):  # 長いしっぽ＝根元から後ろへ流して、体の弾みに遅れて波打つ
        tail_flow(p, t, **B["tail_flow"]["run"])
    else:
        tail_pose(p, -0.25, 0.35)
        p.r("TailBase", x=14 * flex)
        p.r("Tail_0", x=8 * math.cos(TAU * (t - 1.05)))
        p.r("Tail_1", x=-8 * math.cos(TAU * (t - 1.15)))
        p.r("Tail_2", x=-10 * math.cos(TAU * (t - 1.25)) - 6)
        p.r("Tail_3", x=-10 * math.cos(TAU * (t - 1.35)) - 8)
        p.r("Tail_4", x=-9 * math.cos(TAU * (t - 1.45)) - 8)
    # 耳は前へ（獲物を追っている）。⚠️ 後ろへ寝かせるのは怖がって逃げる時の顔
    ears(p, back=-5)
    return p


# 走りで鼻先の高さを保つ首の打ち消し（度）＝BODIES の run_steady（平均・cos 1倍・sin 1倍・cos 2倍・sin 2倍＝headfit.py run の出力）
HEAD_STEADY_GAIN = 1.0


# ---- 姿勢のつなぎ（立つ⇄座る・立つ⇄寝る）。アプリは前から後ろへ（座る・寝る）、逆向きに（立ち上がる）再生する ----

def blend(a, b, t, windows, lift=0.0):
    """姿勢 a → b を、部位ごとにずらして移す（全部が一斉に動くと機械に見える）。
    windows＝{骨の名前・"foot:FL" など: (始め, 終わり)}。無い部位は windows["*"]。lift＝足を置き直す時に持ち上げる高さ。"""
    def w(key):
        t0, t1 = windows.get(key, windows["*"])
        return smooth((t - t0) / (t1 - t0))

    p = Pose()
    for name, pa, pb in (("rot", a.rot, b.rot), ("loc", a.loc, b.loc)):
        out = getattr(p, name)
        for k in set(pa) | set(pb):
            va, vb, k_w = pa.get(k, (0, 0, 0)), pb.get(k, (0, 0, 0)), w(k)
            out[k] = tuple(x + (y - x) * k_w for x, y in zip(va, vb))
    for leg in STANCE:
        k_w = w("foot:" + leg)
        fa, fb = a.feet[leg], b.feet[leg]
        moved = math.hypot(fb[0] - fa[0], fb[1] - fa[1])
        up = lift * math.sin(math.pi * k_w) if moved > 0.02 else 0.0
        p.feet[leg] = (fa[0] + (fb[0] - fa[0]) * k_w, fa[1] + (fb[1] - fa[1]) * k_w, fa[2] + (fb[2] - fa[2]) * k_w + up)
        pa, pb = a.foot_pitch.get(leg, 0.0), b.foot_pitch.get(leg, 0.0)
        p.foot_pitch[leg] = pa + (pb - pa) * k_w + (25 * math.sin(math.pi * k_w) if up else 0.0)
        if leg in a.foot_turn or leg in b.foot_turn:  # 足先の向き（寝姿は胸・腰の向きへ回す）も足と一緒に移す
            ta, tb = a.foot_turn.get(leg, (0.0, 0.0)), b.foot_turn.get(leg, (0.0, 0.0))
            p.foot_turn[leg] = tuple(x + (y - x) * k_w for x, y in zip(ta, tb))
    for k, turns in b.axis.items():
        p.axis[k] = [(deg * w(k), tilt) for deg, tilt in turns]
    if b.spin:  # 体ごと回す（丸まる寝姿）＝足先は上で回した所へまっすぐ運ぶ
        p.spin = (b.spin[0] * w("spin"), b.spin[1], b.spin[2])
    return p


def sit_down(t):
    """立つ → 座る。後ろ足を1本ずつ前へ踏み替えながらお尻を下ろし、胸を起こして、前足を1本ずつ手前へ引く。しっぽは最後に床へ。"""
    win = {"*": (0.0, 0.8), "Hips": (0.0, 0.72), "foot:HL": (0.05, 0.32), "foot:HR": (0.22, 0.5),
           "foot:FL": (0.45, 0.7), "foot:FR": (0.66, 0.92), "Spine_3": (0.2, 0.9), "Head_0": (0.25, 0.95), "Head_1": (0.3, 1.0)}
    for i, b in enumerate(TAIL):
        win[b] = (0.25 + 0.06 * i, 0.7 + 0.06 * i)
    p = blend(stand_feet(Pose()), sit_body(Pose()), t, win, lift=0.022)
    # 下ろす途中は頭を少し前へ出して釣り合いを取り、座りきる時に小さく沈んで戻る
    p.r("Spine_3", x=7 * bump(t, 0.05, 0.75))
    p.l("Hips", dz=-0.012 * bump(t, 0.6, 0.95))
    return p


LIE_BULGE = 0.15  # 立つ→寝るで前足の先をふくらませる量


LIE_SPIN_WIN = (0.25, 0.85)  # 体ごと回す（SLEEP の spin）間＝足の窓をみな含む
LIE_STEPS = 4                # 回る間に足1本が踏み替える回数
LIE_STEP_LIFT = 0.03         # 踏み替えで足を上げる高さ（0.02 だと、上げた間に丸めた後ろ足の指先が床に潜った）
LIE_STEP_ORDER = {"FL": 0.0, "HR": 0.25, "FR": 0.5, "HL": 0.75}  # 斜めの足を交互に（区間の中のずらし）


def lie_feet(p, t, win):
    """立つ → 丸まる間の足先。体は回す中心のまわりに回る（SLEEP の spin）＝足先は体について数歩で踏み替える
    （着いている間は床の同じ所・上げた間に、体が次の一歩の時に来る所へ移す）。
    ⚠️ 立った所から寝る所へまっすぐ運ぶと、回る体から外れて伸びきった（右前足 1.38・ひざが逆に折れた）。
    ⚠️ 体と一緒に弧を描かせると、着いている足が床を滑る。"""
    s = dict(SLEEP, **B.get("sleep", {}))
    deg, cx, cy = s.get("spin", (0.0, 0.0, 0.0))
    t0, t1 = win["spin"]
    span = (t1 - t0) / LIE_STEPS
    bulge = B.get("lie_bulge", LIE_BULGE)

    def at(leg, u):
        """u の時の足先（床の上）と向き（度）。体に対する所を立った所 → 寝る所へ移し、そこから体と一緒に回す。"""
        a0, a1 = win["foot:" + leg]
        k = smooth((u - a0) / (a1 - a0))
        sx, sy, _ = STANCE[leg]
        ex, ey = s["feet"][leg]
        x, y = sx + (ex - sx) * k, sy + (ey - sy) * k
        if leg[0] == "F":  # 前足の先は、胸が回る途中の向き（右前）へふくらませて運ぶ（まっすぐ運ぶと肩の真下を通り、ひじが横へ振れた）
            d = bulge * math.sin(math.pi * k)
            x, y = x + 0.7 * d, y - 0.7 * d
        a = math.radians(deg * smooth((u - t0) / (t1 - t0)))
        dx, dy = x - cx, y - cy
        return (cx + dx * math.cos(a) - dy * math.sin(a), cy + dx * math.sin(a) + dy * math.cos(a)), \
            s.get("yaw", {}).get(leg, 0.0) * k + math.degrees(a)

    for leg in STANCE:
        # 踏み替えの始まり（区間の中を足ごとにずらす）。一歩の行き先＝次の一歩の始まりの時の所（最後は寝る所）。
        starts = [t0 + (j + LIE_STEP_ORDER[leg]) * span for j in range(LIE_STEPS)]
        swing = 0.75 * span
        ref_from, ref_to, ks = 0.0, 0.0, None
        for j, st in enumerate(starts):
            land = 1.0 if j == LIE_STEPS - 1 else starts[j + 1]
            if t < st:
                ref_to = ref_from
                break
            if t < st + swing:
                ref_to, ks = land, (t - st) / swing
                break
            ref_from = ref_to = land
        (x0, y0), w0 = at(leg, ref_from)
        (x1, y1), w1 = at(leg, ref_to)
        k = smooth(ks) if ks is not None else 0.0
        # 腰・胸を下ろした後の足は、畳みきっていて上げる余地が無い＝低くすり足で
        # （上げると、後ろ足はひざが逆に折れ・前足は手首を深く寝かせたマンチカンで指先が床に潜った）
        low = smooth(t / win["Hips"][1]) if leg[0] == "H" else smooth((t - win["Spine_0"][0]) / (win["Spine_0"][1] - win["Spine_0"][0]))
        room = 1 - 0.85 * low
        up = LIE_STEP_LIFT * room * math.sin(math.pi * ks) if ks is not None else 0.0
        p.feet[leg] = (x0 + (x1 - x0) * k, y0 + (y1 - y0) * k, up)  # 立った所も寝る所も床の上
        a0, a1 = win["foot:" + leg]
        kp = smooth((t - a0) / (a1 - a0))
        p.foot_pitch[leg] = s["pitch"][leg[0]] * kp + (25 * room * math.sin(math.pi * ks) if ks is not None else 0.0)
        p.foot_turn[leg] = (0.0, w0 + (w1 - w0) * k)


def lie_down(t):
    """立つ → 丸くなって寝る。前を下げて胸を床に着け、腰を下ろして横へ崩し、体を巻いて、頭を下ろし、最後にしっぽを巻き付ける。"""
    # 前足の先は胸が回るのと一緒に内側へ運ぶ（先に運ぶと、回る前の肩から届かず伸びきった）
    win = {"*": (0.3, 0.85), "Hips": (0.0, 0.62), "foot:FL": (0.4, 0.8), "foot:FR": (0.45, 0.85),
           "foot:HL": (0.3, 0.52), "foot:HR": (0.38, 0.6), "Spine_0": (0.35, 0.8), "Spine_1": (0.35, 0.82),
           "Spine_2": (0.38, 0.85), "Spine_3": (0.45, 0.9), "Head_0": (0.55, 0.95), "Head_1": (0.6, 1.0),
           "Ear_L": (0.7, 1.0), "Ear_R_0": (0.7, 1.0)}
    # しっぽは広い窓で（狭いと、逆にたどる起き上がりで、巻いたしっぽの先が1コマ 30pt 跳ねてほどけた）
    for i, b in enumerate(TAIL):
        win[b] = (0.4 + 0.05 * i, 0.85 + 0.03 * i)
    for leg in STANCE:  # 指は足先と一緒に寝かせる（ずれると指先が床に潜った）
        win[leg_toe(leg)] = win["foot:" + leg]
    win["spin"] = LIE_SPIN_WIN
    p = blend(stand_feet(Pose()), sleep_pose(), t, win, lift=0.02)
    lie_feet(p, t, win)
    # 腰を下ろす間は、頭を下げて足元を見る
    p.r("Head_0", x=14 * bump(t, 0.05, 0.6))
    return p


# ドリブル：小走り（対角の足が一緒に着く）で進みながら、前足を交互に体の前の真ん中へ叩きつけて転がす。
# 前足が着く瞬間＝叩く瞬間。右は t=0、左は t=0.5。叩く所は DRIBBLE_TAPS（build.py が cat-clips.json に書く）。
DRIBBLE_DUTY = {"F": 0.40, "H": 0.45}
DRIBBLE_LANE = 0.05      # 前足は体の中心寄りに着く（獲物の左右を交互に叩く）


def dribble(t):
    p = Pose()
    stride = STRIDE["dribble"]
    plan = {  # 足: (着く位相, 左右の位置, 着地の前端)
        "FR": (0.0, -DRIBBLE_LANE, B["dribble_y"]),
        "FL": (0.5, DRIBBLE_LANE, B["dribble_y"]),
        "HL": (0.0, STANCE["HL"][0], STANCE["HL"][1] - stride * DRIBBLE_DUTY["H"] / 2),
        "HR": (0.5, STANCE["HR"][0], STANCE["HR"][1] - stride * DRIBBLE_DUTY["H"] / 2),
    }
    for leg, (off, x, y_land) in plan.items():
        duty = DRIBBLE_DUTY[leg[0]]
        exc = stride * duty
        ph = (t - off) % 1.0
        if ph < duty:  # 着いている＝体が進む分だけ後ろへ流れる
            k = ph / duty
            y, z = y_land + exc * k, 0.0
            pitch = 30 * smooth((k - 0.7) / 0.3)
            p.r(leg_toe(leg), x=-pitch)  # 指は床に平らに残す
        else:  # 振り出し
            k = (ph - duty) / (1 - duty)
            y = y_land + exc - exc * smooth(k)
            if leg[0] == "F":
                # 高く持ち上げて手首を丸め、最後に前下へ振り下ろして平らに叩く
                z = 0.10 * math.sin(math.pi * min(k / 0.9, 1)) ** 0.6
                pitch = 30 + 40 * smooth(k / 0.3) - 70 * smooth((k - 0.5) / 0.4)
            else:
                z = 0.06 * math.sin(math.pi * k) ** 0.8
                pitch = 30 * (1 - smooth(k / 0.6))
            z = max(z, swing_toe(p, leg, pitch, k, 30, 30))
        p.feet[leg] = (x, y, z)
        p.foot_pitch[leg] = pitch
    crouch_body(p, 0.35)
    p.l("Hips", dz=-0.015 - 0.008 * math.cos(TAU * 2 * t))  # 着くたびに沈む
    sway = math.sin(TAU * t)  # 叩く側へ肩が入る
    p.r("Spine_2", y=-3 * sway, z=-3 * sway)
    p.r("Hips", y=2 * sway)
    # 獲物を見下ろす。肩が入る分を首で打ち消して、頭は獲物に向けたまま（頭まで振ると落ち着きなく見えた）
    p.r("Spine_3", z=2.5 * sway)
    p.r("Head_0", x=14, z=0.5 * sway)
    tail_pose(p, 0.1, 0.4)
    p.r("Tail_2", z=8 * math.sin(TAU * t - 1))
    ears(p, back=-8)
    return p


def dribble_taps():
    """叩く瞬間の前足の指の付け根（足元の中心から前・右）。"""
    out = []
    for side, t in (("R", 0.0), ("L", 0.5)):
        x, y, _ = dribble(t).feet["F" + side]
        out.append({"paw": side, "t": t, "forward": round(-y, 4), "right": round(-x, 4)})
    return out


# しがみつき：腹ばいで両前足をカーソルに掛けたまま、引きずられる。後ろ足は交互に床を掻いて踏ん張る。
# t＝引きずられた距離の周期（頭脳の gaitPhase）。両前足の先＝カーソル（CLING_TIP・build.py が cat-clips.json に書く）。
CLING_PAW = 0.04     # 両前足の左右の間（カーソルを左右から挟む）


def cling_pose(t=0.0, low=None, chest=5.0, neck=-10.0, head=22.0, reach=None):
    low = 0.23 * B["hip"] if low is None else low
    reach = B["cling"] if reach is None else reach
    p = Pose()
    # 体を床へ下ろし、胸を前へ伸ばして、前足を床に沿わせて前へ出す
    p.l("Hips", dy=-0.03, dz=-low)
    p.r("Hips", x=chest)
    p.r("Spine_1", x=-3)
    p.r("Spine_2", x=-4)
    p.r("Spine_3", x=neck)
    p.r("Head_0", x=head)
    p.r("Head_1", x=4)
    for leg, side in (("FL", 1), ("FR", -1)):
        p.feet[leg] = (side * CLING_PAW, -reach, 0)
        p.foot_pitch[leg] = 0
        p.r(leg_toe(leg), x=12)  # 指を丸めてカーソルを押さえる
    # 後ろ足：しゃがんだまま、交互に床を掻いて踏ん張る（引かれる分だけ後ろへ流れて、浮かせて前へ戻す）
    for leg, off in (("HL", 0.0), ("HR", 0.5)):
        x, y0, _ = STANCE[leg]
        ph = (t - off) % 1.0
        if ph < 0.6:
            k = ph / 0.6
            y, z = y0 - 0.06 + 0.12 * k, 0.0
        else:
            k = (ph - 0.6) / 0.4
            y, z = y0 + 0.06 - 0.12 * smooth(k), 0.03 * math.sin(math.pi * k)
        p.feet[leg] = (x * 1.1, y, z)
        p.foot_pitch[leg] = -35 + 20 * (z / 0.03)
    # 腰は掻く足の側へ少し揺れる
    sway = math.sin(TAU * t)
    p.r("Hips", z=3 * sway, y=-2 * sway)
    p.r("Spine_1", z=-2 * sway)
    # しっぽは床に沿わせて、左右に大きく振る（興奮）
    tail_pose(p, -0.15, 0.0)
    for i, b in enumerate(TAIL[1:], 1):
        p.r(b, z=(3 + 3 * i) * math.sin(TAU * t - 0.7 * i))
    ears(p, back=-6)
    return p


def cling(t):
    return cling_pose(t)


def lerp_pose(a, b, w):
    """2つの姿勢の間（w＝0 で a・1 で b）。足先が無い方は立った所・角度が無い方は 0 とみなす。turn（世界の縦軸の曲げ）は扱わない。"""
    p = Pose()
    for name in ("rot", "loc"):
        da, db, out = getattr(a, name), getattr(b, name), getattr(p, name)
        for k in set(da) | set(db):
            va, vb = da.get(k, (0, 0, 0)), db.get(k, (0, 0, 0))
            out[k] = tuple(x + (y - x) * w for x, y in zip(va, vb))
    for k in set(a.feet) | set(b.feet):
        va, vb = a.feet.get(k, STANCE[k]), b.feet.get(k, STANCE[k])
        p.feet[k] = tuple(x + (y - x) * w for x, y in zip(va, vb))
    for k in set(a.foot_pitch) | set(b.foot_pitch):
        p.foot_pitch[k] = a.foot_pitch.get(k, 0.0) + (b.foot_pitch.get(k, 0.0) - a.foot_pitch.get(k, 0.0)) * w
    return p


# 跳びかかり（子猫）：走ってきた勢いのまま一瞬沈んで跳び、両前足を前へ伸ばして、
# しがみつきの始まりの姿勢（cling_pose(0)＝両前足でカーソルを押さえた腹ばい）で着地する。そのまましがみつきへつなぐ。
# 体（足元の真ん中）の前への進みは頭脳が付ける＝ここでは足先を体に対して動かす。頭脳の進み方 pounceTravel と時刻を合わせる：
# 沈む〜蹴る（〜POUNCE_OFF）は後ろ足が床・宙（POUNCE_OFF〜POUNCE_LAND）・前足が着いてからは体は進まない。
POUNCE_OFF, POUNCE_LAND = 0.18, 0.62


def pounce(t):
    land = cling_pose(0)
    gather = stand_feet(Pose())
    crouch_body(gather, 1.0)
    gather.l("Hips", dz=-0.02 * B["low"])
    tail_pose(gather, -0.1, 0.2)
    ears(gather, back=-10)
    # 体は、宙にいる間に沈んだ構えから押さえ込みの腹ばいへ移る
    p = lerp_pose(gather, land, smooth((t - POUNCE_OFF) / (1.0 - POUNCE_OFF)))
    air = (t - POUNCE_OFF) / (POUNCE_LAND - POUNCE_OFF)
    if 0 < air < 1:
        p.l("Root", dz=0.10 * 4 * air * (1 - air))  # 跳ぶ時だけ Root を上げる（足先ごと上がる）
    # 宙では体を前へ伸ばす（蹴った勢いで背中が伸び、頭は獲物を見下ろす）
    stretch = bump(t, POUNCE_OFF - 0.06, POUNCE_LAND + 0.08)
    p.r("Spine_1", x=-6 * stretch)
    p.r("Spine_2", x=-6 * stretch)
    p.r("Head_0", x=8 * stretch)
    # 前足：蹴るまで床・宙で前へ振り出して、POUNCE_LAND で押さえる所へ着く
    reach = B["cling"]
    s = smooth((t - (POUNCE_OFF - 0.06)) / (POUNCE_LAND - POUNCE_OFF + 0.06))
    for leg, side in (("FL", 1), ("FR", -1)):
        x, y, _ = STANCE[leg]
        up = bump(t, POUNCE_OFF - 0.06, POUNCE_LAND)
        p.feet[leg] = (x + (side * CLING_PAW - x) * s, y + (-reach - y) * s, 0.06 * up)
        p.foot_pitch[leg] = 40 * up  # 宙では手首を丸めて、着く所で平らに
        p.r(leg_toe(leg), x=-p.rot.get(leg_toe(leg), (0, 0, 0))[0] * up)
    # 後ろ足：沈む間に体の下へ寄せ、蹴って後ろへ伸ばし、宙で畳んで、前足の後から着く
    for leg in ("HL", "HR"):
        x, y0, _ = STANCE[leg]
        lx, ly, _ = land.feet[leg]
        under = smooth(t / POUNCE_OFF)
        if t < POUNCE_OFF:
            y = y0 - 0.03 * under + 0.12 * smooth((t - 0.12) / (POUNCE_OFF - 0.12))  # 蹴る間は床に着いたまま、体が進む分だけ後ろへ流れる
            p.feet[leg] = (x, y, 0.0)
            p.foot_pitch[leg] = 45 * smooth((t - 0.12) / (POUNCE_OFF - 0.12))  # かかとを上げて蹴る
            p.r(leg_toe(leg), x=-p.foot_pitch[leg])  # 指は床に平らに残す（一緒に回すと床に潜る）
        else:
            k = smooth((t - POUNCE_OFF) / (0.78 - POUNCE_OFF))
            ys = y0 - 0.03 + 0.12
            p.feet[leg] = (x + (lx - x) * k, ys + (ly - ys) * k, 0.05 * bump(t, POUNCE_OFF, 0.78))
            p.foot_pitch[leg] = 45 + (land.foot_pitch[leg] - 45) * k
            p.r(leg_toe(leg), x=-45 * (1 - smooth((t - POUNCE_OFF) / 0.12)))  # 床を離れてから指を戻す
    p.r("Tail_0", x=10 * stretch)  # しっぽは宙で後ろへ流す
    return p


# ふみふみ（子猫・自由行動の時だけ）：立ったまま、前足を交互に持ち上げて床を押す。
# 1区間に2回ずつ（右が前半の頭・左が後半の頭）。押す側へ少し体重を移し、頭は少し下げて、しっぽは立てる。
KNEAD_LIFT = 0.45  # 1回の中で前足が浮いている割合（残りは床を押している）


def knead(t):
    p = stand_feet(Pose())
    p.l("Hips", dy=0.006, dz=-0.025 * B["low"])
    p.r("Spine_3", x=12)
    p.r("Head_0", x=-2)
    p.r("Head_1", x=4)
    u = (2 * t) % 1.0
    for leg, off in (("FR", 0.0), ("FL", 0.5)):
        x, y, _ = STANCE[leg]
        ph = (u - off) % 1.0
        up = bump(ph, 0.0, KNEAD_LIFT)
        push = bump(ph, KNEAD_LIFT, 1.0)
        pt = 60 * up
        # 浮かせる時は手首を丸め、指先が床に潜らない高さまで上げる・押す間は少し手前へ引き寄せる
        p.feet[leg] = (x, y - 0.008 * up + 0.006 * push, max(0.04 * up, swing_toe(p, leg, pt, ph / KNEAD_LIFT if up else 0.0, 0, 20 * up) * up))
        p.foot_pitch[leg] = pt
    lean = math.sin(TAU * u)  # 右を上げている間（前半）は左へ体重を逃がす（猫の左は +X）
    p.l("Hips", dx=0.008 * lean)
    p.r("Spine_2", y=4 * lean, x=2 * math.cos(TAU * 2 * u))
    p.r("Head_0", z=-2 * lean)
    tail_pose(p, 0.75, 0.6)
    tail_sway(p, t, 3)
    ears(p, back=-4)
    return p


# 棒寝（子猫）：うつ伏せで腹を床に付け、前足は前へ・後ろ足は後ろへまっすぐ伸ばす。
# 寝る前は lie_flat（立つ → 棒寝）でつなぐ（丸まる寝姿の lie_down とは別のつなぎ）。
def sleep_flat_pose(breath=0.0):
    p = Pose()
    low = 0.30 * B.get("lie", B["hip"])
    p.l("Hips", dy=-0.01, dz=-low + 0.003 * breath)
    p.r("Spine_1", x=-2 + 1.0 * breath)
    p.r("Spine_2", x=-2 + 0.6 * breath)
    # 前足：まっすぐ前へ伸ばして床に置き、あごを前足の間に下ろす
    for leg, side in (("FL", 1), ("FR", -1)):
        x, y, _ = STANCE[leg]
        p.feet[leg] = (x * 0.8, y - FLAT_REACH["F"], 0)
        p.foot_pitch[leg] = -70
    # 後ろ足：まっすぐ後ろへ伸ばし、足の甲を床に付ける（足の裏が上を向く）
    for leg in ("HL", "HR"):
        x, y, _ = STANCE[leg]
        p.feet[leg] = (x * 0.85, y + FLAT_REACH["H"], 0)
        p.foot_pitch[leg] = -80
    p.r("Spine_3", x=FLAT_HEAD[0])
    p.r("Head_0", x=FLAT_HEAD[1])
    p.r("Head_1", x=FLAT_HEAD[2], y=6)
    # しっぽは床に下ろして後ろへまっすぐ置き、先だけ少し横へ（寝姿と同じく、まっすぐにしてから付け根で下ろす）
    tail_pose(p, 0.0, 0.0)
    for b, x in zip(TAIL, B.get("flat_tail", (-52, 10, 22, 10, 6, 4))):
        p.r(b, x=x)
    tail_wrap(p, (0, 0, 0, 8, 12, 14))
    ears(p, back=10, out=6)
    return p


FLAT_REACH = {"F": 0.16, "H": 0.11}  # 前足を前へ・後ろ足を後ろへ伸ばす量（立った所から）
FLAT_HEAD = (44, 10, 4)              # 首・頭の下げ方（Spine_3・Head_0・Head_1）＝あごを前足の間の床に（鼻先が床から約 0.01）


def sleep_flat(t):
    u = (3 * t) % 1.0
    breath = smooth(u / 0.4) if u < 0.4 else 1 - smooth((u - 0.4) / 0.6)
    return sleep_flat_pose(2 * breath - 1)


# ---- 寝姿へのつなぎの部品（棒寝・うつ伏せ寝）。⚠️ 全部を滑らかな補間で一斉に動かすと「ウィーンって言いそう」な機械の動き
# （前の lie_flat）＝足は1本ずつ持ち上げて踏み出す・体は最後に重さで落ちて小さく弾む・
# 途中で止まる所を作る・踏み出す時は体重を反対へ逃がす。アプリは逆にたどって起き上がる（wakeTime）。

def step_foot(p, leg, t, steps, start, pitch0=0.0):
    """足1本を、steps＝[(始め, 終わり, (x, y, z), 上げる高さ, 終わりの foot_pitch), …] の順に踏み出す。
    踏み出す間だけ持ち上げて手首／かかとを丸め（＋）、それ以外は床に置いたまま。体重は踏み出す足の反対へ（戻り値＝その足が浮いている割合）。"""
    x, y, z = start
    pt = pitch0
    up = 0.0
    for t0, t1, to, lift, pitch in steps:
        if t <= t0:
            break
        k = min((t - t0) / (t1 - t0), 1.0)
        m = smooth(k)
        x, y, z = x + (to[0] - x) * m, y + (to[1] - y) * m, z + (to[2] - z) * m
        arc = math.sin(math.pi * k) ** 0.7 if k < 1 else 0.0  # 早めに上げて、そっと下ろす
        z += lift * arc
        pt = pt + (pitch - pt) * m + 35 * arc
        up = max(up, arc)
        if k < 1:
            break
        x, y, z, pt = to[0], to[1], to[2], pitch
    p.feet[leg] = (x, y, z)
    p.foot_pitch[leg] = pt
    return up


def plop(t, t0, t1, bounce=0.06):
    """体を下ろす割合（0→1）。終わりへ向けて速くなり（重さで落ちる）、着いた所で bounce だけ沈みすぎて戻る。"""
    if t <= t0:
        return 0.0
    k = (t - t0) / (t1 - t0)
    if k < 1:
        return k * k * (1.6 - 0.6 * k)  # 始めはゆっくり・終わりは速く
    u = (k - 1) / 0.35
    return 1.0 + (bounce * math.sin(math.pi * u) * (1 - u) if u < 1 else 0.0)


def settle_head(p, b, t, at, pause=0.55):
    """頭（Spine_3・Head_0・Head_1）を b の形へ、2回に分けて下ろす（途中でいったん止まる＝眠くてゆっくり）。"""
    w = 0.6 * smooth((t - at[0]) / (at[1] - at[0])) + 0.4 * smooth((t - at[1] - 0.04) / (at[1] - at[0]) / pause)
    for n in ("Spine_3", "Head_0", "Head_1"):
        v = b.rot.get(n, (0, 0, 0))
        p.rot[n] = tuple(c * w for c in v)
    return w


def lie_flat(t):
    """立つ → 棒寝。足元を見下ろし、前足を1本ずつ前へ踏み出して胸を下げ（お尻は高いまま＝伸び）、
    腰をストンと落とし、後ろ足を1本ずつ後ろへ蹴り出して（そのたびに腰が揺れる）、最後に頭を前足の間へ下ろす。"""
    b = sleep_flat_pose()
    win = {"*": (0.3, 0.7), "Spine_1": (0.1, 0.5), "Spine_2": (0.1, 0.5), "Hips": (0.4, 0.62),
           "Ear_L": (0.85, 1.0), "Ear_R_0": (0.85, 1.0)}
    for i, n in enumerate(TAIL):
        win[n] = (0.55 + 0.04 * i, 0.82 + 0.03 * i)
    p = blend(stand_feet(Pose()), b, t, win)
    # 前足：右→左の順に1歩ずつ（胸を下げる前に出す＝伸びの形）
    fr, fl = b.feet["FR"], b.feet["FL"]
    pf = b.foot_pitch["FR"]
    upr = step_foot(p, "FR", t, [(0.08, 0.22, fr, 0.035, 0.0)], STANCE["FR"])
    upl = step_foot(p, "FL", t, [(0.2, 0.34, fl, 0.035, 0.0)], STANCE["FL"])
    for leg in ("FL", "FR"):  # 胸が下りるにつれて前腕を床に寝かせる
        p.foot_pitch[leg] += pf * smooth((t - 0.32) / 0.3)
    # 腰：ストンと落ちる（それまでは前だけ下げて、お尻を高く残す＝伸び）
    drop = plop(t, 0.42, 0.6)
    hz = b.loc["Hips"][2]
    p.loc["Hips"] = (0.0, b.loc["Hips"][1] * smooth((t - 0.4) / 0.2), hz * drop)
    bow = bump(t, 0.12, 0.62) * (1 - drop) if t < 0.62 else 0.0
    p.r("Hips", x=14 * bow)  # ＋で前が下がる
    # 後ろ足：腰が落ちる間はたたんだまま（かかとを寝かせる）→ 左・右の順に後ろへ蹴り出す
    hb = b.foot_pitch["HL"]
    sit_pt = -55 * min(drop, 1.0)
    for leg, t0 in (("HL", 0.62), ("HR", 0.74)):
        k = step_foot(p, leg, t, [(t0, t0 + 0.1, b.feet[leg], 0.012, hb)], STANCE[leg])
        if t <= t0:
            p.foot_pitch[leg] = sit_pt
        elif t < t0 + 0.1:
            m = smooth((t - t0) / 0.1)
            p.foot_pitch[leg] = sit_pt + (hb - sit_pt) * m
    kick = bump(t, 0.6, 0.74) - bump(t, 0.72, 0.86)  # 蹴り出す側へ腰がよじれる（左が先）
    p.r("Hips", y=5 * kick)
    p.l("Hips", dx=0.008 * kick)
    # 体重は浮いている前足の反対へ・頭は足元を見下ろしてから、最後に2回に分けて下ろす
    lean = upr - upl
    p.l("Hips", dx=0.006 * lean)
    p.r("Spine_2", y=4 * lean)
    hw = settle_head(p, b, t, (0.68, 0.84))
    p.r("Spine_3", x=-10 * bow)  # 伸びの間は首を起こして、頭は床を見たまま（体と一緒に下げすぎない）
    p.r("Head_0", x=16 * bump(t, 0.0, 0.5) * (1 - hw))
    return p


# うつ伏せ寝（子猫の写真＝キジトラ）：腹ばいで、両前足を顔の前で重ね、顔を前足に埋めて
# （鼻先を前足の上へ伏せて）寝る。後ろ足は体の下にたたみ、しっぽは体に沿わせる。
# 前足は右を下・左を上に重ねる（左の前足が右の手首の上に乗る）。
PRONE = {"low": 0.30, "hips_dy": 0.0,
         # 前足：右（-X）を左側へ・左を右側へ交差させて、鼻の下で重ねる（左が上）。指先は内へ向ける（yaw）。
         # ⚠️ 前足の付け根は鼻より後ろ＝鼻より前（y −0.42）へ置くと伸びきった（1.1）＝頭を前足の上へ伏せて鼻を前足に付ける
         "front": {"FR": (0.045, -0.35, 0.0), "FL": (-0.05, -0.36, 0.035)}, "front_pitch": -40, "front_yaw": {"FR": 40, "FL": -40},
         "hind": {"HL": (0.10, 0.17, 0.0), "HR": (-0.10, 0.17, 0.0)}, "hind_pitch": -72,
         "spine": (-2, -2), "head": (18, 34, 4),
         # しっぽ：子猫のしっぽは短い＝体の横を前まで沿わせるほどの長さが無い＝お尻の右へ巻き付ける
         "tail": (-59, 6, 30, 12, 10, 8), "wrap": (0, 25, 50, 60, 60, 55)}


def sleep_prone_pose(breath=0.0, **kw):
    s = dict(PRONE, **B.get("prone", {}), **kw)
    p = Pose()
    p.l("Hips", dy=s["hips_dy"], dz=-s["low"] * B.get("lie", B["hip"]) + 0.003 * breath)
    p.r("Spine_1", x=s["spine"][0] + 1.0 * breath)
    p.r("Spine_2", x=s["spine"][1] + 0.6 * breath)
    for leg, v in s["front"].items():
        p.feet[leg] = v
        p.foot_pitch[leg] = s["front_pitch"]
        p.foot_turn[leg] = (0.0, s["front_yaw"][leg])
    for leg, v in s["hind"].items():
        p.feet[leg] = v
        p.foot_pitch[leg] = s["hind_pitch"]
    p.r("Spine_3", x=s["head"][0])
    p.r("Head_0", x=s["head"][1])
    p.r("Head_1", x=s["head"][2])
    tail_pose(p, 0.0, 0.0)
    for b, x in zip(TAIL, s["tail"]):
        p.r(b, x=x)
    tail_wrap(p, s["wrap"])
    ears(p, back=10, out=6)
    return p


def sleep_prone(t):
    u = (3 * t) % 1.0
    breath = smooth(u / 0.4) if u < 0.4 else 1 - smooth((u - 0.4) / 0.6)
    return sleep_prone_pose(2 * breath - 1)


def lie_prone(t):
    """立つ → うつ伏せ寝。足元を見下ろし、後ろ足を1本ずつ体の下へ踏み込みながらお尻を沈め（座りかけ）、
    右の前足を鼻の下へ寄せてから胸をストンと落とし、体をもぞっと揺すって、左の前足を右の上へ重ね、
    最後に頭を前足の上へ2回に分けて伏せる。"""
    b = sleep_prone_pose()
    win = {"*": (0.3, 0.7), "Spine_1": (0.45, 0.65), "Spine_2": (0.45, 0.65), "Ear_L": (0.85, 1.0), "Ear_R_0": (0.85, 1.0)}
    for i, n in enumerate(TAIL):
        win[n] = (0.5 + 0.05 * i, 0.8 + 0.03 * i)
    p = blend(stand_feet(Pose()), b, t, win)
    # 後ろ足：左・右の順に体の下へ踏み込む（かかとを床に寝かせていく）
    hb = b.foot_pitch["HL"]
    uph = step_foot(p, "HL", t, [(0.06, 0.2, b.feet["HL"], 0.032, 0.0)], STANCE["HL"])
    uph -= step_foot(p, "HR", t, [(0.16, 0.3, b.feet["HR"], 0.032, 0.0)], STANCE["HR"])
    sink = smooth((t - 0.08) / 0.34)  # お尻が沈む（座りかけ）
    for leg in ("HL", "HR"):
        p.foot_pitch[leg] += hb * sink
    # 前足：右を鼻の下へ寄せながら胸を落とす → 左を右の上へ重ねる
    # ⚠️ 胸が高いうちに右を鼻の下（前・内）へ置ききると伸びきった（1.12）＝寄せ終わるのは胸が落ちる間
    pf = b.foot_pitch["FR"]
    upr = step_foot(p, "FR", t, [(0.42, 0.6, b.feet["FR"], 0.03, 0.0)], STANCE["FR"])
    upl = step_foot(p, "FL", t, [(0.64, 0.78, b.feet["FL"], 0.03, 0.0)], STANCE["FL"])
    fold = smooth((t - 0.46) / 0.16)  # 胸が下りるにつれて前腕を床に寝かせる
    p.foot_pitch["FR"] += pf * fold
    p.foot_pitch["FL"] += pf * smooth((t - 0.66) / 0.12)
    for leg in ("FL", "FR"):
        p.foot_turn[leg] = (0.0, b.foot_turn[leg][1] * smooth((t - (0.42 if leg == "FR" else 0.64)) / 0.16))
    # 体：お尻を先に沈めて（前は立ったまま＝後ろが低い）、胸はストンと落ちて小さく弾む
    hz = b.loc["Hips"][2]
    chest = plop(t, 0.48, 0.62)
    p.loc["Hips"] = (0.0, 0.0, hz * (0.55 * sink + 0.45 * chest))
    p.r("Hips", x=-12 * sink * (1 - min(chest, 1.0)))  # −で前が上がる＝お尻だけ沈んだ傾き
    # もぞっと揺する（落ちた後に、収まりのいい所へ）
    wig = bump(t, 0.6, 0.7) - 0.6 * bump(t, 0.68, 0.78)
    p.r("Hips", y=4 * wig)
    p.l("Hips", dx=0.006 * wig)
    p.r("Spine_2", y=-3 * wig)
    # 体重は浮いている足の反対へ
    lean = upr - upl + 0.6 * uph
    p.l("Hips", dx=0.005 * lean)
    p.r("Spine_2", y=3 * lean)
    # 頭：足元を見下ろしてから起こし、最後に前足の上へ伏せる
    hw = settle_head(p, b, t, (0.74, 0.86))
    p.r("Head_0", x=14 * bump(t, 0.0, 0.45) * (1 - hw))
    return p


# ぴょんこ（子猫・寄って行く途中にたまに）：前足2本・後ろ足2本をそろえて跳ねながら進む。足の運びの1つ
# （アプリは gaitPhase でこする＝体は一定の速さで進み、着いている足は体が進む分だけ後ろへ流れる）。
# 1周期＝1回跳ぶ：周期の頭は4本とも床（沈んだ所）→ 前足が離れ、後ろ足で蹴って宙へ → 前足から着いて、後ろ足が続く。
# 1区間に cycles 回跳び、最後の跳びの前の着地でよろける（体が横へ傾いて揺れ、頭が重くうなずき、片方の前足が外へ開く）。
# 頭脳は区間の頭（4本とも床）で跳び始め・跳び終える＝区間の頭の姿勢は立ち姿に近く。
HOP_LAND = {"FL": 0.80, "FR": 0.82, "HL": 0.90, "HR": 0.91}  # 足が着く位相
HOP_DUTY = {"F": 0.40, "H": 0.47}                             # 着いている割合（前足は 0.2 で離れ、後ろ足は 0.37 で蹴り終わる）
HOP_AIR = (0.375, 0.80)                                       # 4本とも床を離れている間（Root を上げる）
HOP_HEIGHT = 0.14   # 宙にいる約 0.15 秒で跳べる高さ（子猫の体の大きさで約 3cm）
HOP_TUCK = 0.7         # 前足を前へ運び終える振り出しの割合
HOP_FRONT_LIFT = 0.09  # 前足を持ち上げる高さ
HOP_PITCH = (5, 8)     # 蹴る時に頭が上がる・宙で前へ傾く（度）
HOP_WIDE = {"FL": 0.0, "FR": -0.022, "HL": 0.006, "HR": 0.0}  # よろける着地で足を置く幅のずれ（猫の左は +X）


def hop_ground(u, k, n, leg):
    """足 leg の、今の「着いている続き」の番号（区間の中の何回目の着地か）と、振り出しの進み（着いている間は None）。"""
    land, duty = HOP_LAND[leg], HOP_DUTY[leg[0]]
    if u >= land:
        return k + 1, None
    if u < land + duty - 1:
        return k, None
    return k, (u - (land + duty - 1)) / (1 - duty)  # 着地 k → k+1 の振り出し


def hop(t):
    p = Pose()
    k, n, _ = _CYCLE
    u = t
    stride = STRIDE["hop"]
    for leg in ("FL", "FR", "HL", "HR"):
        x, y0, _ = STANCE[leg]
        d = HOP_DUTY[leg[0]]
        exc = stride * d
        ph = (u - HOP_LAND[leg]) % 1.0
        y_land = y0 - exc / 2 - (0.01 if leg[0] == "H" else 0.0)
        cycle_leg(p, leg, ph, d, y_land, exc, 0.05 if leg[0] == "F" else 0.045, 30 if leg[0] == "F" else 42, x)
        if leg[0] == "F" and ph >= d:
            # 前足は離れたらすぐ胸の下へたたんで前へ運ぶ（後ろに残すと、蹴って胸が上がる間に伸びきった）
            ks = (ph - d) / (1 - d)
            fx, fy, fz = p.feet[leg]
            p.feet[leg] = (fx, y_land + exc * (1 - smooth(ks / HOP_TUCK)), max(fz, HOP_FRONT_LIFT * math.sin(math.pi * ks) ** 0.6))
        # よろける着地（区間の最後の跳びの前＝n-1 回目の着地）だけ、足を置く幅がずれる（振り出しの間に移る＝着いている間は動かない）
        g, s = hop_ground(u, k, n, leg)
        wide = lambda i: HOP_WIDE[leg] if i % n == n - 1 else 0.0
        dx = wide(g) if s is None else wide(g) + (wide(g + 1) - wide(g)) * smooth(s)
        fx, fy, fz = p.feet[leg]
        p.feet[leg] = (fx + dx, fy, fz)
    a0, a1 = HOP_AIR
    if a0 < u < a1:
        a = (u - a0) / (a1 - a0)
        p.l("Root", dz=HOP_HEIGHT * B.get("hop_lift", 1.0) * 4 * a * (1 - a))  # 跳ぶ時だけ Root を上げる（足先ごと上がる）
    # 体：着いて沈み、蹴って伸び上がる。蹴る時に頭が上がり、宙で前へ傾いて前足から着く
    p.l("Hips", dz=(-0.016 - 0.016 * math.cos(TAU * (u - 0.04))) * B["low"])
    p.r("Hips", x=-HOP_PITCH[0] * bump(u, 0.2, 0.55) + HOP_PITCH[1] * bump(u, 0.55, 0.97))
    push = bump(u, 0.12, 0.5)
    land = bump((u - 0.8) % 1.0, 0.0, 0.35)
    p.r("Spine_0", x=-5 * push + 6 * land)
    p.r("Spine_1", x=-4 * push + 4 * land)
    p.r("Spine_2", x=3 * land)
    # 頭は体の傾きを半分ほど打ち消し、着地で少し遅れてうなずく
    nod = bump((u - 0.85) % 1.0, 0.0, 0.4)
    p.r("Spine_3", x=0.5 * HOP_PITCH[0] * bump(u, 0.2, 0.55) - 0.4 * HOP_PITCH[1] * bump(u, 0.55, 0.97) + 4 * nod)
    p.r("Head_0", x=2 * nod)
    # よろける：n-1 回目の着地の後、体が横へ傾いて揺れ戻り、頭が重く下がる
    s = (u - 0.8) if u >= 0.8 else (u + 0.2)
    g = k + 1 if u >= 0.8 else k
    if g % n == n - 1:
        e = smooth(s / 0.08) * (1 - smooth((s - 0.12) / 0.45))
        wob = math.cos(TAU * s / 0.42)
        p.l("Hips", dx=-0.010 * e)
        p.r("Hips", y=9 * e * wob, z=-4 * e)
        p.r("Spine_1", y=-3 * e * wob)
        p.r("Spine_2", y=-3 * e * wob, z=3 * e)
        p.r("Spine_3", x=7 * e, z=-3 * e * wob)
        p.r("Head_0", x=4 * e, y=-6 * e * wob)
    # しっぽ：立て気味で、蹴ると後ろへ流れ、着くと跳ね上がる
    tail_pose(p, 0.55, 0.5)
    p.r("TailBase", x=8 * bump(u, 0.25, 0.75) - 6 * land)
    p.r("Tail_1", x=-5 * bump((u - 0.85) % 1.0, 0.0, 0.5))
    p.r("Tail_3", x=6 * math.cos(TAU * (u - 0.3)))
    ears(p, back=-6 + 8 * bump((u - 0.8) % 1.0, 0.0, 0.3))
    return p


# 威嚇（子猫）：横向きで背中を山にして足を突っ張り、しっぽを下げて膨らませ、その場で口を開けてシャーッ。
# 跳ねない＝HISS_HOPS は空。
# 跳ねを戻すなら、体が横へ動くのは頭脳（宙にいる間だけ横へずらす）＝⚠️ HISS_HOPS（蹴る・着く時刻＝区間の割合）は頭脳の CatTuning.hissHops とそろえる。
# 耳（イカ耳）は描く側で重ねる（CatPose.earsBack・威嚇の間は 1）＝ここでは触らない。
HISS_RISE = 0.10                                          # 背中を山にし終える
HISS_HOPS = ()                                            # 宙にいる間（蹴る・着く）＝跳ねない
HISS_HOP_H = 0.045                                        # 跳ぶ高さ（Root を上げる）
HISS_PUFF = 1.6                                           # しっぽの膨らみ（TailBase の太さ＝子の骨も一緒に太る）
HISS_JAW = 0.25                                           # 口を開けてシャーッ（前は跳び終えた 0.72 から）


def hiss_body(p, a, spine=(-26, 34, 0, 0), hips=(12, 0.03)):
    """威嚇の構え。a＝0〜1。背中の真ん中を山にして頭を下げ、前足を前へ突っ張り、しっぽは付け根で少し上げて先を垂らす。"""
    for b, x in zip(SPINE + ["Spine_3"], spine):
        p.r(b, x=x * a)
    p.r("Head_0", x=10 * a)
    p.r("Head_1", x=6 * a)
    p.r("Hips", x=hips[0] * a)  # 前を下げて後ろを上げる（前足は立ち姿で伸びきり寸前＝前へ突っ張る分、胸を下ろす）
    p.l("Hips", dz=hips[1] * a)  # 腰は高く（後ろ足には余裕がある）
    for leg in STANCE:
        x, y, z = STANCE[leg]
        if leg[0] == "F":
            p.feet[leg] = (x * (1 + 0.3 * a), y - 0.018 * a, z)  # 前へ・外へ突っ張る（猫は -Y を向く）
        else:
            p.feet[leg] = (x * (1 + 0.15 * a), y - 0.01 * a, z)
    tail_pose(p, 1 - 0.75 * a, 1 - a)
    p.r("Tail_0", x=-14 * a)
    p.r("Tail_1", x=-22 * a)
    p.r("Tail_2", x=-16 * a)
    p.scale["TailBase"] = (1 + (HISS_PUFF - 1) * a, 1.0, 1 + (HISS_PUFF - 1) * a)
    return p


def hiss(t):
    p = stand_feet(Pose())
    a = smooth(t / HISS_RISE)
    hiss_body(p, a)
    for off, land in HISS_HOPS:
        air = (t - off) / (land - off)
        if 0 < air < 1:
            p.l("Root", dz=HISS_HOP_H * 4 * air * (1 - air))  # 跳ぶ時だけ Root を上げる（足先ごと上がる）
            for leg in STANCE:
                p.foot_pitch[leg] = p.foot_pitch.get(leg, 0) + 18 * math.sin(math.pi * air)  # 宙では足先が垂れる
        # 蹴る前・着いた後に少し沈む（突っ張った足のまま弾む）
        p.l("Hips", dz=-0.010 * (bump(t, off - 0.06, off + 0.02) + bump(t, land - 0.02, land + 0.07)))
    # 構え終えたら口を少し開けてシャーッ（口の中は無い＝開けすぎると「ω」の下の皮が伸びる）
    p.r("Jaw", x=10 * smooth((t - HISS_JAW) / 0.06))
    p.r("Tail_3", x=4 * math.sin(TAU * 3 * t))  # しっぽの先が小刻みに震える
    return p


CARRY_HOLD = (-4, -6, 0)      # くわえて運ぶ間の首・頭（Spine_3・Head_0・Head_1 の x・度）＝少しあごを上げて、くわえた物を前へ掲げる
CARRY_STEADY = (3.7, 3.2, 2.4)  # 歩きの体の左右の揺れが口先を左右へ振る分を打ち消す首の z（一定・cos・sin・度）＝口先の左右を測って合わせた（1度で約 0.005）
CARRY_JAW = 8                # くわえて口を少し開ける（開けすぎると「ω」の下の皮が伸びる）＝拾う・運ぶ・置く間ずっと同じ（口先の所を鼻の骨から出している）
# 拾う（carryPick・u＝0 頭を上げてくわえた形 → 1 体ごと沈めて口先を床へ）の形。猫ごとに BODIES の "carry" で上書き。
# 体が先に沈み（前足を曲げて胸を下げる・お尻は高いまま少し後ろへ＝重心を後ろに残す）、頭は遅れて前下へ伸び、首をかしげてくわえる。
#   level＝立ち姿の腰の下げ（歩きは Hips を約 0.02 下げている＝拾う所・運ぶ所の口先の高さをそろえる）
#   drop＝腰の下げ・back＝腰を後ろへ（お尻を残す）・lean＝前へ傾ける（Hips の x・Spine_2 の x＝胸が下がって前足が曲がる）
#   neck＝首・頭を下げる量（Spine_3・Head_0・Head_1 の x）・tilt＝くわえる時に首をかしげる（Head_1 の y）
#   trot_steady・trot_level＝くわえて速足で運ぶ（carryTrot）の口先の打ち消し（首 Spine_3 の z＝左右・x＝上下・度）＝
#   (一定・cos1・sin1・cos2・sin2)。速足は体が弾んで（1周期に2回）左右へ振れる＝首で口先を止める。
#   測り方＝口先を1周期24コマで出して、合わせる首の角度を二分法で解いて cos・sin に直す（体・頭の形を変えたら測り直す）。
#   打ち消す前 子猫 左右 0.76pt・上下 3.1pt（体の弾み・くわえる時は速足の弾みを抑えてある）→ 0.05・0.01pt。一定分＝口先を carry の最初のフレームの口先（carryTip）にそろえる
#   ＝頭脳は歩きでも速足でも同じ carryTip を使う（拾う→運ぶ・運ぶ→置くの口先が跳ばない・build.py が差を出す）
CARRY = {"level": 0.02, "drop": 0.02, "back": 0.02, "lean": (15, 4), "neck": (55, -28, -10), "tilt": 16,
         "trot_steady": (3.87, 0.34, 0.55, 0, 0), "trot_level": (-1.72, 0, 0, -2.35, -1.21)}
# 拾う形を build.py が書き出す点の数（carryPath）
CARRY_PATH = 11


def carry_head(p, low):
    """くわえる頭。low＝0 頭を上げて運ぶ形・1 体ごと沈めて口先を床へ（口先＝鼻先とあご先の真ん中が床の少し上・前足の先より前）。
    体が先に沈み、頭は遅れて下りる（戻る時は頭が先に上がり、体は後から起きる＝頭脳が low を 0→1→0 とこする）。"""
    c = dict(CARRY, **B.get("carry", {}))
    body = smooth(low / 0.6)
    head = smooth((low - 0.25) / 0.75)
    p.l("Hips", dy=c["back"] * body, dz=-c["drop"] * body)
    p.r("Hips", x=c["lean"][0] * body)
    p.r("Spine_2", x=c["lean"][1] * body)
    for b, hold, x in zip(("Spine_3", "Head_0", "Head_1"), CARRY_HOLD, c["neck"]):
        p.r(b, x=hold * (1 - head) + x * head)
    p.r("Head_1", y=c["tilt"] * smooth((low - 0.5) / 0.5))
    p.r("Jaw", x=CARRY_JAW)
    return p


def carry(t):
    """くわえて運ぶ（子猫）＝頭を上げてカーソルをくわえたまま、ふつうの歩き（歩幅も歩きと同じ）。
    口先の位置は build.py が cat-clips.json の carryTip に書く＝頭脳はそこにカーソルを置き、描く側は首で口先をそこへ合わせる。
    （頭を床すれすれに下げた忍び足の小股だと、頭で押しているように見える）"""
    p = carry_head(walk(t), 0)
    # 歩きの体の左右の揺れが、頭の先では口先を左右へ振る＝首で打ち消す（口先がカーソルから外れないように）。
    p.r("Spine_3", z=CARRY_STEADY[0] + CARRY_STEADY[1] * math.cos(TAU * t) + CARRY_STEADY[2] * math.sin(TAU * t))
    return p


def _harm(c, t):
    return c[0] + c[1] * math.cos(TAU * t) + c[2] * math.sin(TAU * t) + c[3] * math.cos(TAU * 2 * t) + c[4] * math.sin(TAU * 2 * t)


def carry_trot(t):
    """くわえて速足（小走り）で運ぶ。
    速足の足の運び・体の弾みのまま、頭は carry と同じくわえた形。速足は体が大きく弾み・左右へ振れる＝口先が揺れる分を首で打ち消す。
    口先の所は build.py が cat-clips.json の carryTrotTip に書く（carry の carryTip とは別＝頭脳が運ぶ足の運びで選ぶ）。"""
    c = dict(CARRY, **B.get("carry", {}))
    p = carry_head(trot(t, held=True), 0)
    p.r("Spine_3", x=_harm(c["trot_level"], t), z=_harm(c["trot_steady"], t))
    return p


def carry_pick(u):
    """拾う（u＝0 頭を上げてくわえた形 → 1 体ごと沈めて口先を床へ）。頭脳が u をこする＝0→1→0（下ろした所でくわえる）。
    置く時はこれを使わない（頭を上げたまま口を放してポッと落とす＝u＝0 の形のまま）。足は立ち姿のまま。u は時間でなく形の割合。"""
    p = carry_head(stand(0), u)
    p.l("Hips", dz=-dict(CARRY, **B.get("carry", {}))["level"])
    # 立ち姿の頭は体の真ん中から少し右＝歩きと同じだけ首で真ん中へ（拾う所・運ぶ所の口先の左右をそろえる）
    p.r("Spine_3", z=CARRY_STEADY[0])
    return p


# (名前, フレーム数, ループ, 関数)＝足の運びは use() で cycles 周期に並べ直す（_make_clips）
_CLIPS = [
    ("stand", 90, True, stand),
    ("walk", 30, True, walk),
    ("run", 18, True, run),
    ("crouch", 60, True, crouch),
    ("windUp", 20, True, wind_up),
    ("paw", 20, False, paw),
    ("pawLeft", 20, False, paw_left),
    ("jump", 18, False, jump),
    ("lookAround", 72, True, look_around),
    ("sit", 90, True, sit),
    ("groom", 60, True, groom),
    ("yawn", 60, False, yawn),
    ("sleep", 120, True, sleep),
    ("dribble", 16, True, dribble),
    ("trot", 24, True, trot),
    ("cling", 20, True, cling),
    ("pounce", 20, False, pounce),
    ("stalk", 30, True, stalk),
    ("knead", 48, True, knead),
    ("sleepFlat", 120, True, sleep_flat),
    ("hop", 12, True, hop),
    ("swipe", 20, False, swipe),
    ("swipeLeft", 20, False, swipe_left),
    ("hiss", 72, False, hiss),
    ("meow", 36, False, meow),
    ("stretch", 120, False, stretch),
    ("carry", 30, True, carry),
    ("carryTrot", 24, True, carry_trot),
    ("carryPick", 30, False, carry_pick),
    # つなぎ（CatAction には無い＝アプリは名前で読む）
    ("sitDown", 27, False, sit_down),
    ("lieDown", 42, False, lie_down),
    ("lieFlat", 72, False, lie_flat),
    ("sleepProne", 120, True, sleep_prone),
    ("lieProne", 78, False, lie_prone),
]


def _make_clips():
    global CLIPS
    n = cycles()
    CLIPS = [(name, frames * n, loop, toddled(name, fn)) if name in GAITS else (name, frames, loop, fn)
             for name, frames, loop, fn in _CLIPS]


_make_clips()
