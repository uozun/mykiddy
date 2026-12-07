"""Meshy の子猫（骨入れ済み GLB）を、黒猫（最初に作った猫・`ding` の rig.py の後）と同じ骨の形に揃える（Blender の中で動かす）。

  import kitten; arm, mesh = kitten.build("assets/models/kitten-meshy-rigged.glb", "kitten")
  （2つ目＝どの猫か＝CATS の名前。Meshy の四足の骨入れなら同じ道具で揃える＝kitten・munchkin）

やること（順番どおり）：
- 余計な球 Icosphere・見本の動き（Running・Walking）を捨てる。元の GLB（Meshy の識別情報）は書き換えない
- 大きさと置き場所を黒猫に合わせる：床＝z 0・4本の足の真ん中＝原点・前足と後ろ足の間＝黒猫と同じ（STANCE の 0.465）
- 骨を黒猫の名前・親子・向きで作り直す（Meshy の GLB には骨の向きが無い＝読み込むと全部 +Z 向き）
- 重み：足（肩甲骨〜指）は Meshy のを生かす（体と足の境目）。背骨・首・頭・しっぽは位置から作り直す
  （Meshy のは肩の重みが頬まで届く・耳の骨が頬を掴む・首の骨が後頭部を掴む、で乱れていた）
- 頭をまっすぐ前へ向け直す（Meshy の子猫は頭が左へ約 20° 向いたまま骨が入っていた）＝姿勢で回して、それを休みの姿勢にする
- 耳・あご・鼻先の骨と重みを足す（Meshy にはあごが無い）

座標：猫は -Y を向き、上 +Z・左 +X（黒猫と同じ）。下の「元の座標」は Meshy の GLB を読み込んだままの座標（norm() で直す）。
⚠️ 骨の置き場所（rest）を変えても肉は動かない（Blender の皮は rest からの差で動く）。
"""
import math

import bpy
import numpy as np
from mathutils import Matrix, Vector

LEGNAME = {"FR": "FrontLeg_R", "FL": "FrontLeg_L", "HR": "HindLeg_R", "HL": "HindLeg_L"}
TAIL = ["TailBase", "Tail_0", "Tail_1", "Tail_2", "Tail_3", "Tail_4"]
CHAIN = ["Hips", "Spine_0", "Spine_1", "Spine_2", "Spine_3", "Head_0"]  # 背骨〜首（頭の手前まで）

# 猫ごとの値（Meshy の GLB を読み込んだままの「元の座標」＝猫ごとに大きさ・置き場所が違う）。build(glb, cat) が C に選ぶ。
# spine＝背骨〜頭の関節 (y, z)（x は体の真ん中＝足4本の真ん中に置き直す）。肩・ひじ・手首・ひざ・かかとは Meshy の位置のまま。
#   背骨は背中寄り（黒猫は背中から体の厚みの約3割の所）
# skull_n＝頭と首の境の面（Head_1＝頭の付け根を通る・うなじ〜のどを結ぶ）の向き (y, z)／throat_n＝Spine_3 の付け根を通る面＝下側（胸）は Spine_2・上側（首）は首の骨
# head_c, head_r＝頭の球（y, z の中心・内側と外側の半径）＝ここに届く肩の重みは外す
# ⚠️ Meshy の骨の名前・並びは骨入れのたびに違う（子猫とマンチカンで別物だった）＝下の meshy に猫ごとに書く：
#   leg＝Meshy の骨 → 黒猫の骨（足だけ。足先は paw にまとめてから _2/_3 に分け直す）
#   paw＝足先（手首／かかとから先）の重み＝合わせてから、指の付け根の前後で _2 と _3 に分ける
#   chain＝足の関節（前足＝肩甲骨の上・肩・ひじ・手首／後ろ足＝股・ひざ・かかと）の Meshy の骨（頭の位置を使う）
#   tail＝しっぽの重みの骨（付け根から）・tail_pts＝しっぽの芯を取る骨（頭の位置のまわりの肉の真ん中）
# shoulder_top＝肩甲骨の上の端を、肩の関節から（内へ, 後ろへ, 上へ）の所に置き直す（揃えた後の座標）＝無ければ Meshy の位置のまま
# hind_joints＝後ろ足のひざ・かかと／front_joints＝前足のひじを（前後, 高さ）に置き直す（揃えた後の座標・左右は Meshy のまま）＝無ければ Meshy の位置のまま
# tail_rest＝休みの姿勢のしっぽの骨の向き（付け根から・揃えた後の座標）に起こす＝無ければ Meshy の形のまま
#   （しっぽの動きは子猫の「まっすぐ上へ立てたしっぽ」からの曲げ方で書いてある＝垂れたしっぽのままだと座る・寝るで床へ潜った）
# fur＝毛の色の画像の直し（contrast＝明るさの差の倍率・saturation＝色の鮮やかさの倍率・specular＝つや）＝無ければそのまま
#   Meshy の茶トラの色の画像はくすんだ薄茶（Meshy の画面がオレンジに見えるのは画面側の仕上げ）＝アプリでは白っぽく「たわし」に見えた。
#   ⚠️ 「たわし」「粘土」に見えた本当の原因は等倍の画面で描いていたこと（CatRenderer.makeLayer で 2 倍に描いて縮める）。
#   明るさの差を広げると毛の筋が立って、もっとたわしになる（2.2 倍で）。
#   凹凸の画像（normal）は RealityKit ではほとんど効かない（6 倍に強めても絵の違いは平均 1.4%）
# eyes＝目が色の画像のどこに描いてあるか（元の画像の画素・上から下：中心 x, y・横の半径・縦の半径・傾き 度）＝寝ている間の閉じた目を描く（eyelids.py）。
#   Meshy の子猫は2か所（顔の島に左目・別の島に右目）。マンチカンは島が回っている＝傾きが大きい（6つ目＝頬を傾きの下から取る）。無ければ閉じた目を作らない（アプリは開いたまま）
# tail_tip＝しっぽの先の見つけ方（up＝いちばん高い点・far＝付け根からいちばん遠い点＝垂れたしっぽ）
# 以下は揃えた後の座標（黒猫の大きさ）：ear＝耳の先から付け根の真ん中へ (内へ, 後ろへ, 下へ)・ear_r＝耳の太さ／
# mouth＝鼻先から口の線までの高さ／hinge・chin＝鼻先からあごのちょうつがい・あご先 (後ろへ, 下へ)／jaw_w＝あごの幅（内側・外側）
CATS = {
    "kitten": {  # アメショーの子猫。頭が左へ 20.6° 向いたまま骨が入っていた（straighten_head で直す）
        "eyes": [(2870, 585, 60, 46, -8), (970, 855, 60, 50, -6)],
        "spine": {"Spine_0": (0.40, 0.08), "Spine_1": (0.18, 0.12), "Spine_2": (-0.03, 0.14),
                  "Spine_3": (-0.22, 0.15), "Head_0": (-0.29, 0.20), "Head_1": (-0.36, 0.25), "Head_2": (-0.44, 0.30)},
        "skull_n": (-0.87, 0.5), "throat_n": (-0.6, 0.8),
        "head_c": (-0.55, 0.33), "head_r": (0.27, 0.33),
        "ear": (0.06, 0.013, 0.113), "ear_r": 0.065,
        "mouth": 0.038, "hinge": (0.105, 0.025), "chin": (0.04, 0.055), "jaw_w": (0.06, 0.10),
        "tail_tip": "up",
        "meshy": {
            "leg": {"clavicle.R": "Shoulder_R", "frontUpr.R": "FrontLeg_R_0", "frontLwr.R": "FrontLeg_R_1",
                    "clavicle.L": "Shoulder_L", "frontLeg.L_02": "FrontLeg_L_0", "frontLwr.L": "FrontLeg_L_1",
                    "rearUpr.R": "HindLeg_R_0", "rearLwr.R": "HindLeg_R_1",
                    "rearUpr.L": "HindLeg_L_0", "rearLwr.L": "HindLeg_L_1"},
            "paw": {"FR": ["frontHorselink.R", "frontFoot.R", "frontToe.R"],
                    "FL": ["frontHorselink.L", "frontFoot.L", "frontToe.L"],
                    "HR": ["rearHorselink.R", "rearLeg.R_04", "rearFoot.R", "rearToe.R"],
                    "HL": ["rearHorselink.L", "rearLeg.L_04", "rearFoot.L", "rearToe.L"]},
            "chain": {"FR": ["clavicle.R", "frontUpr.R", "frontLwr.R", "frontHorselink.R"],
                      "FL": ["clavicle.L", "frontLeg.L_02", "frontLwr.L", "frontHorselink.L"],
                      "HR": ["rearUpr.R", "rearLwr.R", "rearHorselink.R"],
                      "HL": ["rearUpr.L", "rearLwr.L", "rearHorselink.L"]},
            "tail": ["tail1", "tail2", "tail3", "tail_04", "tail4"],
            "tail_pts": ["tail1", "tail2", "tail3", "tail_04"],
        },
    },
    "munchkin": {  # 茶トラのマンチカンの子猫。しっぽは垂れている。Meshy の肩甲骨は真横へ短い骨＝上の端を置き直す
        # 目＝色の画像（毛の色を直した 2048）の島が回っている＝傾きは顔の上の向き（骨入れ前の形の 3D から測った）
        "eyes": [(962, 738, 28, 23, -83.5, True), (1563, 1037, 27, 23, 134.9, True)],
        # 背骨・頭は子猫の並びを、股〜肩の間と首の付け根（背中の線が頭へ立ち上がる所）に合わせて置いた（体の上下の線は CLAUDE.md の手順で測る）
        "spine": {"Spine_0": (0.19, 0.02), "Spine_1": (0.0, 0.08), "Spine_2": (-0.19, 0.13),
                  "Spine_3": (-0.36, 0.16), "Head_0": (-0.43, 0.21), "Head_1": (-0.50, 0.26), "Head_2": (-0.57, 0.31)},
        "skull_n": (-0.87, 0.5), "throat_n": (-0.6, 0.8),
        "head_c": (-0.67, 0.33), "head_r": (0.27, 0.33),
        "ear": (0.06, 0.013, 0.113), "ear_r": 0.065,
        "mouth": 0.038, "hinge": (0.105, 0.025), "chin": (0.04, 0.055), "jaw_w": (0.06, 0.10),
        "shoulder_top": (0.05, 0.073, 0.13),  # 子猫の肩甲骨と同じ向き・体の大きさの分（約 1.2 倍）長く
        # Meshy はひざとかかとを同じ高さ（0.18）に置き、すねが太ももの 6 割だった＝座る・身を低くすると後ろ足が畳みきれない（届かない）。
        # かかとを見えている短い足の付け根（お腹の線の高さ）へ下げ、ひざを上げて太ももとすねをほぼ同じ長さに（違うと棒寝で畳みきれない）
        "hind_joints": {"knee": (0.21, 0.24), "hock": (0.30, 0.11)},
        # Meshy のひじは肩と手首を結ぶ線のすぐ前＝立った姿勢で前足がまっすぐ（肩〜手首が骨2本の 0.97・子猫は 0.93）＝跳ぶ・走るで伸びきった。
        # ひじを後ろへ出して曲げ伸ばしの余裕を作る
        "front_joints": {"elbow": (-0.12, 0.177)},
        "tail_tip": "far",
        "fur": {"contrast": 1.15, "saturation": 1.4, "specular": 0.6},
        "tail_rest": [(0, 0.59, 0.81), (0, 0.59, 0.81), (0, 0.38, 0.93), (0, 0.35, 0.94), (0, 0.38, 0.92), (0, 0.26, 0.96)],  # 子猫と同じ
        "meshy": {
            "leg": {"frontLeg.R_01": "Shoulder_R", "frontUpr.R": "FrontLeg_R_0", "frontLwr.R": "FrontLeg_R_1",
                    "frontLeg.L_01": "Shoulder_L", "frontUpr.L": "FrontLeg_L_0", "frontLwr.L": "FrontLeg_L_1",
                    "rearLwr.R": "HindLeg_R_0", "rearLeg.R_02": "HindLeg_R_1",
                    "rearLwr.L": "HindLeg_L_0", "rearLeg.L_02": "HindLeg_L_1"},
            "paw": {"FR": ["frontHorselink.R", "frontToe.R"],
                    "FL": ["frontHorselink.L", "frontToe.L"],
                    "HR": ["rearHorselink.R", "rearFoot.R", "rearToe.R"],
                    "HL": ["rearHorselink.L", "rearFoot.L", "rearToe.L"]},
            "chain": {"FR": ["frontLeg.R_01", "frontUpr.R", "frontLwr.R", "frontHorselink.R"],
                      "FL": ["frontLeg.L_01", "frontUpr.L", "frontLwr.L", "frontHorselink.L"],
                      "HR": ["rearLwr.R", "rearLeg.R_02", "rearHorselink.R"],
                      "HL": ["rearLwr.L", "rearLeg.L_02", "rearHorselink.L"]},
            "tail": ["tail2", "tail4", "tail_03", "tail_04"],
            "tail_pts": ["tail2", "tail4", "tail_03", "tail_04"],
        },
    },
}
C = CATS["kitten"]
NAME = "kitten"

# 黒猫の骨の Z 軸（`ding` の rig.py の後・骨組みの座標）＝ロールをこれに合わせる（rig.build の後の各骨の matrix_local の Z 軸を丸めた）
BLACK_Z = {
    "Root": (0, 0, 1), "Hips": (1, 0, 0), "Spine_0": (1, 0, 0), "Spine_1": (1, 0, 0), "Spine_2": (1, 0, 0),
    "Spine_3": (1, 0, 0), "Head_0": (1, 0, 0), "Head_1": (1, 0, 0), "Head_2": (1, 0, 0),
    "Ear_L": (-0.69, -0.70, 0.16), "Ear_R_0": (0.59, 0.10, 0.80), "Ear_R_1": (0.59, 0.10, 0.80),
    "Nose": (0.6, 0, 0.8), "Jaw": (-0.68, 0.32, 0.66),
    "Shoulder_L": (0.35, 0.92, -0.19), "Shoulder_R": (-0.17, 0.94, -0.30),
    "TailBase": (0, -0.74, 0.68), "Tail_0": (1, 0, 0), "Tail_1": (1, 0, 0), "Tail_2": (1, 0, 0),
    "Tail_3": (0.93, -0.14, 0.34), "Tail_4": (0.93, -0.14, 0.34),
}
for _leg in ("FrontLeg_L", "FrontLeg_R", "HindLeg_L", "HindLeg_R"):
    for _i in range(3):
        BLACK_Z[f"{_leg}_{_i}"] = (-1, 0, 0)
    BLACK_Z[f"{_leg}_3"] = (0, 0.18, -0.98)
STANCE_GAP = 0.465  # 黒猫の前足と後ろ足の間（clips.STANCE の y の差）


def smoothstep(x, a, b):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def coords(mesh):
    co = np.zeros(len(mesh.data.vertices) * 3)
    mesh.data.vertices.foreach_get("co", co)
    return co.reshape(-1, 3)


def read_weights(mesh):
    n = len(mesh.data.vertices)
    W = {vg.name: np.zeros(n) for vg in mesh.vertex_groups}
    idx = {vg.index: vg.name for vg in mesh.vertex_groups}
    for v in mesh.data.vertices:
        for g in v.groups:
            W[idx[g.group]][v.index] = g.weight
    return W


def write_weights(mesh, W):
    for vg in list(mesh.vertex_groups):
        mesh.vertex_groups.remove(vg)
    for name, col in W.items():
        vg = mesh.vertex_groups.new(name=name)
        for i in np.nonzero(col > 1e-4)[0]:
            vg.add([int(i)], float(col[i]), "REPLACE")


def load(glb):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=glb)
    for o in list(bpy.data.objects):
        if o.type == "MESH" and o.name == "Icosphere":
            bpy.data.objects.remove(o)
    for a in list(bpy.data.actions):  # 見本の歩き・走り
        bpy.data.actions.remove(a)
    arm = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    mesh = next(o for o in bpy.data.objects if o.type == "MESH")
    if arm.animation_data:
        arm.animation_data.action = None
    arm.name = arm.data.name = "Cat"
    mesh.name = mesh.data.name = "CatBody"
    mesh.data.materials[0].name = "CatFur"
    if "fur" in C:
        grade_fur(mesh.data.materials[0], **C["fur"])
    for o in (arm, mesh):
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    return arm, mesh


def grade_fur(mat, contrast, saturation, specular):
    """毛の色の画像の明るさの差・鮮やかさを上げ、つやを落とす（画像は複製して書き換える＝元の GLB はそのまま）。"""
    bsdf = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Specular IOR Level"].default_value = specular
    tex = bsdf.inputs["Base Color"].links[0].from_node
    img = tex.image
    w, h = img.size
    a = np.empty(w * h * 4, dtype=np.float32)
    img.pixels.foreach_get(a)
    a = a.reshape(-1, 4)
    rgb = a[:, :3]
    lum = rgb @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
    used = lum > 0.03  # 島の間の黒い隙間は数えない
    m = lum[used].mean()
    lum2 = np.clip(m + (lum - m) * contrast, 0, 1)
    rgb = rgb * (lum2 / np.maximum(lum, 1e-4))[:, None]
    rgb = lum2[:, None] + (rgb - lum2[:, None]) * saturation
    a[:, :3] = np.clip(rgb, 0, 1)
    out = bpy.data.images.new(img.name + "_fur", w, h, alpha=True)
    out.pixels.foreach_set(a.ravel())
    out.file_format = "PNG"
    out.pack()
    tex.image = out
    print(f"[{NAME}] 毛の色＝明るさの差 ×{contrast}・鮮やかさ ×{saturation}・つや {specular}")


def paws(co, W):
    """足ごとの足先の肉（重みが足先の骨に付いた、床の近くの点）。"""
    out = {}
    for leg, src in C["meshy"]["paw"].items():
        w = sum(W[n] for n in src)
        floor = co[:, 2].min()
        out[leg] = co[(w > 0.3) & (co[:, 2] < floor + 0.09)]
    return out


def normalizer(co, W):
    """元の座標 → 黒猫に合わせた座標。床＝z 0・足4本の真ん中＝x,y 0・前足と後ろ足の間＝STANCE_GAP。"""
    p = paws(co, W)
    c = {leg: v.mean(0) for leg, v in p.items()}
    front = (c["FL"][1] + c["FR"][1]) / 2
    hind = (c["HL"][1] + c["HR"][1]) / 2
    s = STANCE_GAP / (hind - front)
    origin = np.array([np.mean([v[0] for v in c.values()]), (front + hind) / 2, co[:, 2].min()])
    print(f"[{NAME}] 倍率 {s:.3f}・原点（元の座標）{np.round(origin, 3)}")
    return s, origin


def segment_param(P, pts):
    """折れ線 pts への一番近い所までの長さ（付け根から）と距離。"""
    best_d = np.full(len(P), np.inf)
    best_u = np.zeros(len(P))
    acc = 0.0
    for a, b in zip(pts[:-1], pts[1:]):
        ab = b - a
        L = np.linalg.norm(ab)
        t = np.clip(((P - a) @ ab) / (L * L), 0, 1)
        d = np.linalg.norm(P - (a + t[:, None] * ab), axis=1)
        better = d < best_d
        best_d[better] = d[better]
        best_u[better] = acc + t[better] * L
        acc += L
    return best_u, best_d


def hat(u, knots):
    """骨の並び（knots＝付け根の長さ・最後は先）の上で、骨の真ん中どうしを直線でつないだ重み。列＝骨。"""
    mids = (knots[:-1] + knots[1:]) / 2
    n = len(mids)
    out = np.zeros((len(u), n))
    for i in range(n):
        if i == 0:
            left = np.where(u <= mids[0], 1.0, 0.0)
        else:
            left = np.clip((u - mids[i - 1]) / (mids[i] - mids[i - 1]), 0, 1) * (u <= mids[i])
        if i == n - 1:
            right = (u > mids[i]).astype(float)
        else:
            right = np.clip((mids[i + 1] - u) / (mids[i + 1] - mids[i]), 0, 1) * (u > mids[i])
        out[:, i] = left + right
    return out


def rebuild(arm, mesh):
    """骨を黒猫の名前で作り直し、重みを付け直す。返り値＝頭の向き直しに使う、元の座標での両耳の先。"""
    co0 = coords(mesh)
    W0 = read_weights(mesh)
    s, origin = normalizer(co0, W0)
    xc = origin[0]
    meshy = {b.name: (Vector(b.head_local), Vector(b.tail_local)) for b in arm.data.bones}

    def norm(p):
        return Vector(((p[0] - origin[0]) * s, (p[1] - origin[1]) * s, (p[2] - origin[2]) * s))

    co = (co0 - origin) * s
    n = len(co)
    W = {}

    # --- 足：Meshy の重みを名前だけ替える
    for src, dst in C["meshy"]["leg"].items():
        W[dst] = W0[src].copy()
    # 頭の球に届く肩・上腕の重みは外す（頬・後頭部を掴んでいた）→ 体の骨（下で配る）へ
    hc = np.array([0, C["head_c"][0], C["head_c"][1]])
    dist = np.linalg.norm((co0 - np.array([xc, 0, 0]) - hc) * np.array([0.6, 1, 1]), axis=1)
    head_in = 1 - smoothstep(dist, C["head_r"][0], C["head_r"][1])
    freed = np.zeros(n)
    for b in ("Shoulder_L", "Shoulder_R", "FrontLeg_L_0", "FrontLeg_R_0"):
        moved = W[b] * head_in
        W[b] -= moved
        freed += moved

    # 足先：指の付け根（足先の肉の後ろから 45%・高さは床から 3 割）より前を _3 に
    pawdata = {}
    p = paws(co0, W0)
    for leg, src in C["meshy"]["paw"].items():
        name = LEGNAME[leg]
        w = sum(W0[k] for k in src)
        v = p[leg]
        front, back = v[:, 1].min(), v[:, 1].max()
        height = v[:, 2].max() - v[:, 2].min()
        ball_y = back + 0.45 * (front - back)
        floor = co0[:, 2].min()
        ahead = smoothstep(-(co0[:, 1] - ball_y), -0.02, 0.02) * (1 - smoothstep(co0[:, 2], floor + 0.6 * height, floor + 1.0 * height))
        W[f"{name}_3"] = w * ahead
        W[f"{name}_2"] = w * (1 - ahead)
        pawdata[leg] = (v[:, 0].mean(), ball_y, floor + 0.3 * height, front, floor + 0.2 * height)

    # --- しっぽ：Meshy のしっぽの重みの合計を、しっぽの芯に沿って6本へ
    T = sum(W0.get(k, 0) for k in C["meshy"]["tail"])  # 重みの無い骨は数えない
    tv = co0[T > 0.5]
    if C["tail_tip"] == "up":
        tip = tv[np.argmax(tv[:, 2])]
    else:
        tip = tv[np.argmax(np.linalg.norm(tv - np.array(meshy[C["meshy"]["tail_pts"][0]][0]), axis=1))]
    pts = []
    for k in C["meshy"]["tail_pts"]:
        h = np.array(meshy[k][0])
        near = tv[np.linalg.norm(tv - h, axis=1) < 0.06]
        pts.append(near.mean(0) if len(near) > 10 else h)
    pts.append(tip - (tip - pts[-1]) * 0.15)  # 先の毛先の少し手前
    pts = np.array(pts)
    u, _ = segment_param(co0, pts)
    seglen = np.linalg.norm(np.diff(pts, axis=0), axis=1)
    total = seglen.sum()
    knots_u = np.concatenate([[0, 0.1 * total], 0.1 * total + np.arange(1, 6) * 0.18 * total])
    H = hat(u, knots_u)
    for i, b in enumerate(TAIL):
        W[b] = T * H[:, i]
    # 芯の上の点（付け根の長さ → 元の座標）
    cum = np.concatenate([[0], np.cumsum(seglen)])

    def along(x):
        i = min(np.searchsorted(cum, x) - 1, len(seglen) - 1)
        i = max(i, 0)
        return pts[i] + (pts[i + 1] - pts[i]) * ((x - cum[i]) / seglen[i])
    tail_joints = [along(x) for x in knots_u]

    # --- 背骨・首・頭：残り（足でもしっぽでもない分）を、背骨の芯に沿って配る
    leg_sum = sum(W[k] for k in W if k.startswith(("Shoulder", "FrontLeg", "HindLeg")))
    rest = np.clip(1 - leg_sum - W["TailBase"] - sum(W[b] for b in TAIL[1:]), 0, 1)
    hips_head = (np.array(meshy[C["meshy"]["chain"]["HL"][0]][0]) + np.array(meshy[C["meshy"]["chain"]["HR"][0]][0])) / 2
    joints = {"Hips": np.array([xc, hips_head[1], hips_head[2]])}
    for b, (y, z) in C["spine"].items():
        joints[b] = np.array([xc, y, z])
    chain_pts = np.array([joints[b] for b in CHAIN + ["Head_1"]])
    u, _ = segment_param(co0, chain_pts)
    knots = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(chain_pts, axis=0), axis=1))])
    H = hat(u, knots)
    rel = co0 - joints["Head_1"]
    skull = smoothstep(rel[:, 1] * C["skull_n"][0] + rel[:, 2] * C["skull_n"][1], -0.03, 0.03)
    rel3 = co0 - joints["Spine_3"]
    neckness = smoothstep(rel3[:, 1] * C["throat_n"][0] + rel3[:, 2] * C["throat_n"][1], -0.04, 0.04)
    # Spine_3 より前で、のどの面より下（胸）は Spine_2 に寄せる
    beyond = u > knots[4]
    chest = beyond * (1 - neckness)
    for i, b in enumerate(CHAIN):
        W[b] = rest * (1 - skull) * H[:, i] * (1 - chest)
    W["Spine_2"] += rest * (1 - skull) * chest
    W["Head_1"] = np.zeros(n)
    W["Head_2"] = rest * skull

    # 合計を 1 に
    tot = sum(W.values())
    for k in W:
        W[k] = W[k] / np.maximum(tot, 1e-9)
    print(f"[{NAME}] 肩・上腕から外した重み {freed.sum():.0f}・重みの無い点 {(tot < 0.5).sum()}")

    # --- 骨を作り直す
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.mode_set(mode="EDIT")
    eb = arm.data.edit_bones
    for b in list(eb):
        eb.remove(b)

    def bone(name, head, tail, parent=None, deform=True):
        b = eb.new(name)
        b.head, b.tail = Vector(head), Vector(tail)
        b.parent = eb[parent] if parent else None
        b.use_deform = deform
        return b

    J = {k: norm(v) for k, v in joints.items()}
    bone("Root", (0, 0, 0), (0, -0.2, 0), deform=False)
    order = CHAIN + ["Head_1", "Head_2"]
    for i, b in enumerate(order):
        tail = J[order[i + 1]] if i + 1 < len(order) else J["Head_2"] + Vector((0, -0.06, 0.04))
        bone(b, J[b], tail, order[i - 1] if i else "Root")
    # 足：Meshy の関節の位置（肩甲骨の上〜肩〜ひじ〜手首／股〜ひざ〜かかと）
    for leg, chain in C["meshy"]["chain"].items():
        name = LEGNAME[leg]
        x, ball_y, ball_z, front, tip_z = pawdata[leg]
        heads = [norm(meshy[k][0]) for k in chain]
        if leg[0] == "F" and "front_joints" in C:
            heads[2] = Vector((heads[2].x, *C["front_joints"]["elbow"]))
        if leg[0] == "H" and "hind_joints" in C:
            for i, k in ((1, "knee"), (2, "hock")):
                heads[i] = Vector((heads[i].x, *C["hind_joints"][k]))
        if leg[0] == "F" and "shoulder_top" in C:  # 肩甲骨の上の端を置き直す（内へ・後ろへ・上へ）
            i, b, u = C["shoulder_top"]
            j = heads[1]
            heads[0] = Vector((j.x - math.copysign(i, j.x), j.y + b, j.z + u))
        ball = norm((x, ball_y, ball_z))
        tipv = norm((x, front, tip_z))
        names = ([f"Shoulder_{name[-1]}"] if leg[0] == "F" else []) + [f"{name}_{i}" for i in range(3)]
        parent = "Spine_2" if leg[0] == "F" else "Hips"
        pts3 = heads + [ball]
        for i, bn in enumerate(names):
            bone(bn, pts3[i], pts3[i + 1], parent)
            if i:
                eb[bn].use_connect = True
            parent = bn
        bone(f"{name}_3", ball, tipv, parent)
        eb[f"{name}_3"].use_connect = True
    # しっぽ
    TJ = [norm(p) for p in tail_joints]
    for i, b in enumerate(TAIL):
        bone(b, TJ[i], TJ[i + 1], TAIL[i - 1] if i else "Hips")
        if i:
            eb[b].use_connect = True
    bpy.ops.object.mode_set(mode="OBJECT")

    # 肉も同じ座標へ
    mesh.data.vertices.foreach_set("co", co.ravel())
    mesh.data.update()
    write_weights(mesh, W)
    mod = next(m for m in mesh.modifiers if m.type == "ARMATURE")
    mod.object = arm

    # 両耳の先（向き直しに使う）＝頭の左右で一番高い点
    head = co[(W["Head_2"] > 0.5)]
    mid = head[:, 0].mean()
    ear_r = head[head[:, 0] < mid][np.argmax(head[head[:, 0] < mid][:, 2])]
    ear_l = head[head[:, 0] >= mid][np.argmax(head[head[:, 0] >= mid][:, 2])]
    return ear_l, ear_r


def straighten_head(arm, mesh, ear_l, ear_r):
    """頭をまっすぐ前へ：両耳の先を結ぶ線が真横（x 軸）になるまで、首〜頭を縦軸のまわりに回し、それを休みの姿勢にする。"""
    d = ear_l - ear_r
    yaw = math.degrees(math.atan2(d[1], d[0]))   # ＋＝頭が左を向いている
    roll = math.degrees(math.atan2(d[2], d[0]))  # ＋＝左の耳が高い
    print(f"[{NAME}] 頭の向き 左へ {yaw:.1f}°・傾き {roll:.1f}°（直す前）")
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.mode_set(mode="POSE")
    for b, share in (("Spine_3", 0.2), ("Head_0", 0.3), ("Head_1", 0.5)):
        pb = arm.pose.bones[b]
        m = pb.matrix.copy()
        h = m.translation.copy()
        r = Matrix.Rotation(math.radians(-yaw * share), 4, "Z") @ Matrix.Rotation(math.radians(roll * share), 4, "Y")
        pb.matrix = Matrix.Translation(h) @ r @ Matrix.Translation(-h) @ m
        bpy.context.view_layer.update()
    bpy.ops.object.mode_set(mode="OBJECT")
    bake_rest(arm, mesh)


def straighten_tail(arm, mesh):
    """しっぽの骨を付け根から順に C["tail_rest"] の向きへ回し、それを休みの姿勢にする（垂れたしっぽを起こす）。"""
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.mode_set(mode="POSE")
    for b, d in zip(TAIL, C["tail_rest"]):
        pb = arm.pose.bones[b]
        m = pb.matrix.copy()
        h = m.translation.copy()
        cur = (arm.pose.bones[b].tail - arm.pose.bones[b].head).normalized()
        r = cur.rotation_difference(Vector(d).normalized()).to_matrix().to_4x4()
        pb.matrix = Matrix.Translation(h) @ r @ Matrix.Translation(-h) @ m
        bpy.context.view_layer.update()
    tip = arm.pose.bones[TAIL[-1]].tail
    print(f"[{NAME}] しっぽを起こした＝先 ({tip.y:.3f}, {tip.z:.3f})")
    bpy.ops.object.mode_set(mode="OBJECT")
    bake_rest(arm, mesh)


def bake_rest(arm, mesh):
    """曲げた肉をそのまま形にして、姿勢を休みの姿勢に。"""
    bpy.ops.object.select_all(action="DESELECT")
    mesh.select_set(True)
    bpy.context.view_layer.objects.active = mesh
    mod = next(m for m in mesh.modifiers if m.type == "ARMATURE")
    name = mod.name
    bpy.ops.object.modifier_apply(modifier=name)
    m2 = mesh.modifiers.new("Armature", "ARMATURE")
    m2.object = arm
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.mode_set(mode="POSE")
    bpy.ops.pose.armature_apply(selected=False)
    bpy.ops.object.mode_set(mode="OBJECT")


def add_face(arm, mesh):
    """耳・あご・鼻先（頭をまっすぐにした後の座標で、鼻先と耳の先から位置を決める）。
    耳＝付け根から先への円すいの中の肉。あご＝口の線より下・ちょうつがいより前・あごの幅の中の肉（Meshy の子猫は口が閉じた1枚の皮）。"""
    co = coords(mesh)
    W = read_weights(mesh)
    skull = W["Head_2"]
    hv = np.nonzero(skull > 0.5)[0]
    nose = co[hv[np.argmin(co[hv, 1])]]
    side = co[hv, 0] < nose[0]
    tip_r = co[hv[side][np.argmax(co[hv[side], 2])]]
    tip_l = co[hv[~side][np.argmax(co[hv[~side], 2])]]
    print(f"[{NAME}] 鼻先 {np.round(nose, 3)}・耳の先 右 {np.round(tip_r, 3)} 左 {np.round(tip_l, 3)}")

    ears = {}
    for name, tip, sx in (("R", tip_r, -1), ("L", tip_l, 1)):
        ex, ey, ez = C["ear"]
        base = tip + np.array([-sx * ex, ey, -ez])  # 付け根の真ん中（耳の先から内側・下へ）
        axis = tip - base
        L = np.linalg.norm(axis)
        n = axis / L
        rel = co - base
        t = rel @ n / L
        lat = np.linalg.norm(rel - np.outer(rel @ n, n), axis=1)
        radius = C["ear_r"] * np.clip(1.15 - t, 0.15, 1)  # 付け根で太く・先で細い
        e = smoothstep(t, -0.02, 0.12) * (1 - smoothstep(lat, radius, radius + 0.02)) * skull
        ears[name] = (base, tip, e, t)

    mouth_z = nose[2] - C["mouth"]  # 口の線（鼻の下の「ω」の下）
    hinge = nose + np.array([0, C["hinge"][0], -C["hinge"][1]])
    chin = nose + np.array([0, C["chin"][0], -C["chin"][1]])
    jaw = (smoothstep(mouth_z - co[:, 2], -0.004, 0.008)
           * (1 - smoothstep(mouth_z - co[:, 2], 0.05, 0.08))
           * smoothstep(hinge[1] - co[:, 1], 0.0, 0.03)
           * (1 - smoothstep(np.abs(co[:, 0] - nose[0]), *C["jaw_w"]))
           * skull)

    _, _, e_r, t_r = ears["R"]
    _, _, e_l, _ = ears["L"]
    split = smoothstep(t_r, 0.35, 0.65)
    W["Ear_R_0"] = e_r * (1 - split)
    W["Ear_R_1"] = e_r * split
    W["Ear_L"] = e_l
    W["Jaw"] = jaw * (1 - e_r - e_l).clip(0, 1)
    W["Head_2"] = skull - W["Ear_R_0"] - W["Ear_R_1"] - W["Ear_L"] - W["Jaw"]
    write_weights(mesh, W)
    print(f"[{NAME}] 耳 右 {(e_r > 0.5).sum()}・左 {(e_l > 0.5).sum()}・あご {(jaw > 0.5).sum()} 点")

    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.mode_set(mode="EDIT")
    eb = arm.data.edit_bones
    h2 = eb["Head_2"]
    h2.tail = Vector(nose) + Vector((0, 0.06, 0.05))  # 頭の付け根の上から額へ（黒猫も額へ向いている）

    def bone(name, head, tail, parent, deform=True):
        b = eb.new(name)
        b.head, b.tail = Vector(head), Vector(tail)
        b.parent = eb[parent]
        b.use_deform = deform
        return b
    base, tip, _, _ = ears["R"]
    mid = (base + tip) / 2
    bone("Ear_R_0", base, mid, "Head_2")
    bone("Ear_R_1", mid, tip, "Ear_R_0").use_connect = True
    base, tip, _, _ = ears["L"]
    bone("Ear_L", base, tip, "Head_2")
    bone("Jaw", hinge, chin, "Head_2")
    bone("Nose", nose, nose + np.array([0, -0.05, 0]), "Head_2", deform=False)
    bpy.ops.object.mode_set(mode="OBJECT")


def finish_bones(arm):
    """ロールを黒猫に合わせる（骨の Z 軸を黒猫のその骨の Z 軸へ）。"""
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.mode_set(mode="EDIT")
    for b in arm.data.edit_bones:
        if b.name in BLACK_Z:
            b.align_roll(Vector(BLACK_Z[b.name]))
    bpy.ops.object.mode_set(mode="OBJECT")


def build(glb, cat="kitten"):
    global C, NAME
    C, NAME = CATS[cat], cat
    arm, mesh = load(glb)
    ear_l, ear_r = rebuild(arm, mesh)
    straighten_head(arm, mesh, ear_l, ear_r)
    if "tail_rest" in C:
        straighten_tail(arm, mesh)
    add_face(arm, mesh)
    finish_bones(arm)
    mesh.parent = arm
    mesh.matrix_parent_inverse.identity()
    return arm, mesh
