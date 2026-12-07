"""猫の動きを作る（Blender の中で動かす）。

作り方：
- 足は IK（足先の位置を決めると、ひじ・ひざが付いてくる）。操作用の骨 Foot_*（地面の足先）・IK_*（手首／かかと）・Pole_*（ひじ・ひざの向き）を足す
- 動きは「時刻 → 姿勢」の関数で書き、毎フレーム記録する（clips.py）
- 最後に、ふつうの骨の回転に焼き付けて操作用の骨は捨てる（RealityKit には骨の回転だけが渡る）

向きの約束（骨組みの座標＝世界の座標）：猫は -Y を向き、上が +Z、猫の左が +X。
回転はすべて「骨組みの軸のまわりに、親に対して」の角度（度）：
- X ＋＝前を向いた骨（背骨・首・頭）は下を向く／下を向いた骨（足）は後ろへ振れる
- Z ＋＝左を向く
- Y ＋＝背中が左へ傾く
"""
import math

import bpy
from mathutils import Euler, Matrix, Quaternion, Vector

LEGS = {  # 上の骨・下の骨（IK の持ち主）・手首／かかとから先・指
    "FL": ("FrontLeg_L_0", "FrontLeg_L_1", "FrontLeg_L_2", "FrontLeg_L_3"),
    "FR": ("FrontLeg_R_0", "FrontLeg_R_1", "FrontLeg_R_2", "FrontLeg_R_3"),
    "HL": ("HindLeg_L_0", "HindLeg_L_1", "HindLeg_L_2", "HindLeg_L_3"),
    "HR": ("HindLeg_R_0", "HindLeg_R_1", "HindLeg_R_2", "HindLeg_R_3"),
}
POLE_PARENT = {"FL": "Spine_2", "FR": "Spine_2", "HL": "Hips", "HR": "Hips"}
FPS = 30


def add_controls(arm):
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.mode_set(mode="EDIT")
    eb = arm.data.edit_bones
    for leg, (up, lo, ft, toe) in LEGS.items():
        f, t = eb[ft], eb[toe]
        foot = eb.new("Foot_" + leg)
        foot.head = Vector((t.head.x, t.head.y, 0))
        foot.tail = foot.head + Vector((0, -0.06, 0))
        foot.roll = 0
        foot.parent = eb["Root"]
        ik = eb.new("IK_" + leg)
        ik.head, ik.tail, ik.roll = f.head.copy(), f.tail.copy(), f.roll
        ik.parent = foot
        knee = eb[lo].head
        mid = (eb[up].head + f.head) / 2
        d = knee - mid
        d.x = 0
        pole = eb.new("Pole_" + leg)
        pole.head = knee + d.normalized() * 0.3
        pole.tail = pole.head + Vector((0, 0, 0.05))
        pole.parent = eb[POLE_PARENT[leg]]
        for b in (foot, ik, pole):
            b.use_deform = False
    bpy.ops.object.mode_set(mode="POSE")
    for leg, (up, lo, ft, toe) in LEGS.items():
        c = arm.pose.bones[lo].constraints.new("IK")
        c.name = "IK"
        c.target, c.subtarget = arm, "IK_" + leg
        c.pole_target, c.pole_subtarget = arm, "Pole_" + leg
        c.chain_count = 2
        c.use_stretch = False
        r = arm.pose.bones[ft].constraints.new("COPY_ROTATION")
        r.name = "FootRot"
        r.target, r.subtarget = arm, "IK_" + leg
    bpy.ops.object.mode_set(mode="OBJECT")
    for leg in LEGS:
        fit_pole_angle(arm, leg)


def fit_pole_angle(arm, leg):
    """休みの姿勢で、IK が骨を元の向きのまま残す pole_angle を探す（ずれると足がねじれる）。"""
    up, lo = LEGS[leg][0], LEGS[leg][1]
    c = arm.pose.bones[lo].constraints["IK"]
    rest = {n: arm.data.bones[n].matrix_local.copy() for n in (up, lo)}

    def err(a):
        c.pole_angle = math.radians(a)
        bpy.context.view_layer.update()
        e = 0
        for n in (up, lo):
            m = arm.pose.bones[n].matrix
            e += (m.col[0].xyz - rest[n].col[0].xyz).length + (m.col[1].xyz - rest[n].col[1].xyz).length
        return e

    best = min(range(-180, 180, 3), key=err)
    fine = min((best + d / 4 for d in range(-12, 13)), key=err)
    e = err(fine)
    print(f"[anim] pole {leg}: {fine:.2f}° err={e:.4f}")


# ---- 姿勢を置く ----

def q_arm(arm, bone, x=0.0, y=0.0, z=0.0):
    """骨組みの軸のまわりの回転（度）を、その骨の回転に直す。"""
    R = arm.data.bones[bone].matrix_local.to_quaternion()
    q = Euler((math.radians(x), math.radians(y), math.radians(z)), "XYZ").to_quaternion()
    return R.inverted() @ q @ R


def v_arm(arm, bone, v):
    """骨組みの向きの移動を、その骨の移動に直す。"""
    R = arm.data.bones[bone].matrix_local.to_quaternion()
    return R.inverted() @ Vector(v)


class Pose:
    """1フレーム分の姿勢。rot＝{骨: (x,y,z)度}、loc＝{骨: (dx,dy,dz)}、feet＝{足: (x,y,z) 足先の位置（絶対）}、
    foot_pitch＝{足: 度（＋で手首／かかとが足先を軸に前へ倒れる＝かかとが上がる。−で後ろへ寝る＝座った時の後ろ足）}、
    foot_turn＝{足: (ひねり, 向き) 度（foot_pitch の後に、骨組みの Y＝前後の軸・Z＝縦の軸のまわりに足先ごと回す。肉球のチョンで肉球を内へ向ける）}、
    fk＝True なら IK を切って、足も rot の角度だけで動かす（寝る時など）。
    spin＝(度, x, y)＝体（Hips から先＝胴・頭・しっぽ・足の付け根）を、床の上の点 (x, y) を通る縦の軸のまわりに回す（＋で左へ）。
    足先（feet・foot_turn）は回さない＝呼ぶ側が回した所に置く（丸まる寝姿は頭が前に来るように体ごと回す）。"""

    def __init__(self):
        self.rot, self.loc, self.feet, self.foot_pitch = {}, {}, {}, {}
        self.foot_turn = {}
        self.scale = {}  # {骨: (x, y, z)}＝骨の太さ（Y は骨の向き＝長さ）。子の骨も一緒に太る
        self.fk = False
        self.axis = {}
        self.spin = None

    def r(self, bone, x=0.0, y=0.0, z=0.0):
        a = self.rot.get(bone, (0, 0, 0))
        self.rot[bone] = (a[0] + x, a[1] + y, a[2] + z)
        return self

    def turn(self, bone, deg, parent_tilt_x):
        """親が X まわりに parent_tilt_x 度傾いていても、世界の縦軸のまわりに deg 度曲げる（下げたしっぽを横へ巻く時など）。"""
        self.axis.setdefault(bone, []).append((deg, parent_tilt_x))
        return self

    def l(self, bone, dx=0.0, dy=0.0, dz=0.0):
        a = self.loc.get(bone, (0, 0, 0))
        self.loc[bone] = (a[0] + dx, a[1] + dy, a[2] + dz)
        return self


def animated_bones(arm):
    return [pb for pb in arm.pose.bones if not pb.name.startswith("Pole_")]


def apply(arm, pose, frame):
    for pb in animated_bones(arm):
        pb.rotation_mode = "QUATERNION"
        n = pb.name
        rot = pose.rot.get(n)
        q = q_arm(arm, n, *rot) if rot else q_arm(arm, n)
        for deg, tilt in pose.axis.get(n, []):
            R = arm.data.bones[n].matrix_local.to_quaternion()
            t = math.radians(tilt)
            # 世界の縦軸を、親の座標で見た向き（親は X まわりに t 傾いている＝逆に回して戻す）。
            # ⚠️ 符号を逆（-sin）にしていた間、巻くほどしっぽが床へ潜っていた（寝姿のしっぽが巻き付かなかった原因）
            ax = Vector((0, math.sin(t), math.cos(t)))
            q = R.inverted() @ Quaternion(ax, math.radians(deg)) @ R @ q
        if n.startswith("Foot_"):
            roll, yaw = pose.foot_turn.get(n[5:], (0.0, 0.0))
            q = q_arm(arm, n, x=pose.foot_pitch.get(n[5:], 0.0), y=roll, z=yaw)
        loc = Vector(pose.loc.get(n, (0, 0, 0)))
        if n == "Hips" and pose.spin and pose.spin[0]:
            # 体ごと縦の軸のまわりに回す（Hips の付け根で回して、回す中心が (x, y) になるように付け根を動かす）
            deg, cx, cy = pose.spin
            R = arm.data.bones[n].matrix_local.to_quaternion()
            q = R.inverted() @ Quaternion(Vector((0, 0, 1)), math.radians(deg)) @ R @ q
            h = Vector(arm.data.bones[n].head_local) + loc
            a = math.radians(deg)
            dx, dy = h.x - cx, h.y - cy
            loc = loc + Vector((cx + dx * math.cos(a) - dy * math.sin(a) - h.x, cy + dx * math.sin(a) + dy * math.cos(a) - h.y, 0))
        # 四元数の符号をそろえる（前のフレームと逆向きだと補間で一回転する）
        if frame > 0 and pb.rotation_quaternion.dot(q) < 0:
            q.negate()
        pb.rotation_quaternion = q
        if n.startswith("Foot_") and n[5:] in pose.feet:
            loc = Vector(pose.feet[n[5:]]) - arm.data.bones[n].head_local
        pb.location = v_arm(arm, n, loc)
        pb.keyframe_insert("rotation_quaternion", frame=frame)
        pb.keyframe_insert("location", frame=frame)
        pb.scale = Vector(pose.scale.get(n, (1.0, 1.0, 1.0)))
        pb.keyframe_insert("scale", frame=frame)
        for c in pb.constraints:
            c.influence = 0.0 if pose.fk else 1.0
            c.keyframe_insert("influence", frame=frame)


def foot_rest(arm, leg):
    return Vector(arm.data.bones["Foot_" + leg].head_local)


def bake(arm, start, end):
    """IK の結果を、ふつうの骨の回転に焼き付け、操作用の骨を捨てる。"""
    bpy.context.view_layer.objects.active = arm
    arm.select_set(True)
    bpy.ops.object.mode_set(mode="POSE")
    deform = [pb.name for pb in arm.pose.bones if arm.data.bones[pb.name].use_deform or pb.name == "Root"]
    bpy.ops.pose.select_all(action="DESELECT")
    for n in deform:
        pb = arm.pose.bones[n]
        if hasattr(pb, "select"):  # Blender 5 では選択がポーズの骨の側にある
            pb.select = True
        else:
            arm.data.bones[n].select = True
    bpy.ops.nla.bake(frame_start=start, frame_end=end, only_selected=True, visual_keying=True,
                     clear_constraints=True, use_current_action=True, bake_types={"POSE"})
    bpy.ops.object.mode_set(mode="EDIT")
    for b in list(arm.data.edit_bones):
        if b.name.split("_")[0] in ("Foot", "IK", "Pole"):
            arm.data.edit_bones.remove(b)
    bpy.ops.object.mode_set(mode="OBJECT")
    act = arm.animation_data.action
    # 捨てた骨の F カーブも消す
    for fc in list(_fcurves(act)):
        name = fc.data_path.split('"')[1] if '"' in fc.data_path else ""
        if name.split("_")[0] in ("Foot", "IK", "Pole"):
            _remove_fcurve(act, fc)


def _fcurves(act):
    if hasattr(act, "fcurves") and len(getattr(act, "fcurves", [])):
        return list(act.fcurves)
    out = []
    for layer in getattr(act, "layers", []):
        for strip in layer.strips:
            for bag in strip.channelbags:
                out += list(bag.fcurves)
    return out


def _remove_fcurve(act, fc):
    for layer in getattr(act, "layers", []):
        for strip in layer.strips:
            for bag in strip.channelbags:
                if fc in list(bag.fcurves):
                    bag.fcurves.remove(fc)
                    return
    if hasattr(act, "fcurves"):
        act.fcurves.remove(fc)


def reach_report(arm, table):
    """焼き付ける前に、動きごとに「足が伸びきっていないか・足先に届いているか」を数える。
    ratio＝付け根から手首／かかとの狙いまでの距離 ÷ 2本の骨の長さ（1 に近いと伸びきって突っ張る・超えると届かない）。
    miss＝IK が手首／かかとを狙いに置けなかった距離（骨組みの単位・0.005 を超えると足が地面から浮く／滑る）。
    flip＝ひじ・ひざが休みの姿勢と逆に折れたフレーム数（胸・腰（POLE_PARENT）から横に見た曲がりの符号＝体を横へ曲げた寝姿でも足の付け根の向きで見る）。
    floor＝指先がいちばん床に潜った深さ。"""
    sc = bpy.context.scene
    out = {}

    def bend(get, leg, frame):
        a, b, c = (frame @ get(n) for n in LEGS[leg][:3])
        u, v = b - a, c - b
        return u.y * v.z - u.z * v.y

    rest = {leg: bend(lambda n: arm.data.bones[n].head_local, leg, Matrix.Identity(3)) for leg in LEGS}

    def undo(leg):  # 胸・腰が休みの姿勢から回った分を戻す
        n = POLE_PARENT[leg]
        return arm.data.bones[n].matrix_local.to_3x3() @ arm.pose.bones[n].matrix.to_3x3().inverted()
    for c in table:
        worst, flips, floor = {}, 0, 0.0
        for f in range(c["start"], c["start"] + c["frames"] + 1):
            sc.frame_set(f)
            for leg, (up, lo, ft, _) in LEGS.items():
                if arm.pose.bones[lo].constraints["IK"].influence < 0.5:
                    continue
                n = arm.data.bones
                length = n[up].length + n[lo].length
                target = arm.pose.bones["IK_" + leg].head
                ratio = (target - arm.pose.bones[up].head).length / length
                miss = (arm.pose.bones[ft].head - target).length
                w = worst.setdefault(leg, [0.0, 0.0])
                w[0], w[1] = max(w[0], ratio), max(w[1], miss)
                if bend(lambda n: arm.pose.bones[n].head, leg, undo(leg)) * rest[leg] < 0:
                    flips += 1
                floor = min(floor, (arm.matrix_world @ arm.pose.bones[LEGS[leg][3]].tail).z)
        out[c["name"]] = worst
        line = "  ".join(f"{leg} {r:.2f}/{m * 1000:.0f}" for leg, (r, m) in worst.items())
        bad = any(r > 0.97 or m > 0.005 for r, m in worst.values()) or flips or floor < -0.01
        print(f"[reach] {c['name']:<10} {line}  flip {flips}  floor {floor * 1000:.0f}{'  ⚠️' if bad else ''}")
    return out


SHOULDER = {"FL": "Shoulder_L", "FR": "Shoulder_R"}


def _front_ratio(arm, leg):
    up = LEGS[leg][0]
    lo = LEGS[leg][1]
    length = arm.data.bones[up].length + arm.data.bones[lo].length
    target = arm.pose.bones["IK_" + leg].head
    return (target - arm.pose.bones[up].head).length / length, target, arm.pose.bones[up].head


def fit_shoulders(arm, start, end, limit=0.95):
    """前足が届かない時、肩甲骨（Shoulder_*）を前後に振って届かせる（本物の猫も肩甲骨で歩幅を稼ぐ）。
    モデルの前足は立った姿勢で既に伸びきり寸前（0.98）＝これが無いと前足が突っ張って「骨折」して見えた。
    伸び具合が limit を超えるフレームだけ、limit 以下になる角度を探して上書きする（届かなければいちばん届く角度）。
    肩甲骨は斜めに付いている＝前へ振ると付け根が上がる。だから向きは決め打ちせず両方試す。"""
    sc = bpy.context.scene
    mods = [m for o in bpy.data.objects if o.type == "MESH" for m in o.modifiers if m.type == "ARMATURE"]
    for m in mods:
        m.show_viewport = False  # 皮の計算を止めて速くする
    fixed, prev = 0, {}
    for f in range(start, end + 1):
        sc.frame_set(f)
        for leg, bone in SHOULDER.items():
            if arm.pose.bones[LEGS[leg][1]].constraints["IK"].influence < 0.5:
                continue
            ratio = _front_ratio(arm, leg)[0]
            if ratio <= limit:
                prev[leg] = 0.0
                continue
            pb = arm.pose.bones[bone]
            base = pb.rotation_quaternion.copy()

            def put(a):
                pb.rotation_quaternion = base @ q_arm(arm, bone, x=a)
                pb.keyframe_insert("rotation_quaternion", frame=f)
                sc.frame_set(f)
                return _front_ratio(arm, leg)[0]

            # 前のフレームの角度に近い順に試し、limit 以下になった最初の角度（無ければいちばん届く角度）
            # ＝前後どちらでも届く時に、フレームごとに向きが入れ替わってガタつかないように
            p = prev.get(leg, 0.0)
            best, best_r = 0.0, ratio
            for a in sorted(range(-36, 37, 2), key=lambda a: abs(a - p)):
                r = put(a)
                if r <= limit:
                    best = a
                    break
                if r < best_r:
                    best, best_r = a, r
            put(best)
            prev[leg] = best
            fixed += 1
    for m in mods:
        m.show_viewport = True
    print(f"[anim] 肩甲骨で届かせた：{fixed} 本・フレーム")
