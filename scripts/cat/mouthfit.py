"""くわえて運ぶ動きの口先（鼻先とあご先の真ん中）を1周期24コマで測り、首（Spine_3）の打ち消しを解く（確かめ・作り直し用）。

  /Applications/Blender.app/Contents/MacOS/Blender -b build/cat-rig.blend --python scripts/cat/mouthfit.py -- carry carryTrot

最初のフレーム・平均の口先（前・右・上）と、1周期の振れ（pt）を出す。
FIT=1 で、左右（Spine_3 の z）と上下（Spine_3 の x）の打ち消しを二分法で解いて (一定・cos1・sin1・cos2・sin2) で出す
＝clips.CARRY の trot_steady・trot_level（猫ごとに BODIES の carry）に「今の値に足して」貼る（解く時は 0 にしてからでもよい）。
上下は頭を逆に回さない（HEADK=1 で Head_0 を逆に回す＝口先がほぼ動かない）。一定分は carry の最初のフレームの口先（carryTip）にそろえる。
build/<猫>-rig.blend は build.py が書く（焼き付ける前・猫は cat／munchkin）。
"""
import math, os, sys
import bpy
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import anim, clips
names = sys.argv[sys.argv.index("--") + 1:]
arm = bpy.data.objects["Cat"]
clips.use(arm.get("body", "kitten"))
if arm.animation_data:
    arm.animation_data.action = None
sc = bpy.context.scene
tab = {n: f for n, _, _, f in clips.CLIPS}
N = 24
S = clips.B["scale"]

def mouth(fn, t, z=0.0, x=0.0):
    p = fn(t)
    p.r("Spine_3", z=z, x=x)
    p.r("Head_0", x=-x * float(os.environ.get("HEADK", "1")))
    anim.apply(arm, p, 0)
    sc.frame_set(0)
    bpy.context.view_layer.update()
    m = (arm.matrix_world @ arm.pose.bones["Nose"].head + arm.matrix_world @ arm.pose.bones["Jaw"].tail) / 2
    return (-m.y, -m.x, m.z)  # forward, right, up

def fit(vals):
    out = [round(sum(vals) / N, 2)]
    for h in (1, 2):
        c = sum(v * math.cos(clips.TAU * h * k / N) for k, v in enumerate(vals)) * 2 / N
        s = sum(v * math.sin(clips.TAU * h * k / N) for k, v in enumerate(vals)) * 2 / N
        out += [round(c, 2), round(s, 2)]
    return out

def solve(fn, t, axis, goal, sign):
    lo, hi = -30.0, 30.0
    for _ in range(28):
        mid = (lo + hi) / 2
        v = mouth(fn, t, **{axis: mid})[1 if axis == "z" else 2]
        if (v - goal) * sign > 0: lo = mid
        else: hi = mid
    return (lo + hi) / 2

cyc = clips.cycles()
for name in names:
    fn = tab[name]
    ts = [k / N / cyc for k in range(N)]
    ms = [mouth(fn, t) for t in ts]
    f0 = ms[0]
    sp = lambda i: (max(m[i] for m in ms) - min(m[i] for m in ms)) * S
    mean = [sum(m[i] for m in ms) / N for i in range(3)]
    print(f"[mouth] {name}: 最初 前 {f0[0]:.4f} 右 {f0[1]:.4f} 上 {f0[2]:.4f}  平均 前 {mean[0]:.4f} 右 {mean[1]:.4f} 上 {mean[2]:.4f}")
    print(f"[mouth] {name}: 振れ(pt) 前後 {sp(0):.2f} 左右 {sp(1):.2f} 上下 {sp(2):.2f}")
    if os.environ.get("FIT"):
        # 左右：右が goal（0）になる Spine_3 z（＋z で右が増えるか減るかを確かめて符号）
        r0 = mouth(fn, ts[0], z=1)[1] - mouth(fn, ts[0])[1]
        need = [solve(fn, t, "z", 0.0, -1 if r0 > 0 else 1) for t in ts]
        need = [n if r0 > 0 else n for n in need]
        print(f"[mouth] {name}: 左右の打ち消し（Spine_3 z を足す・一定 cos1 sin1 cos2 sin2）＝ {fit(need)}  (1度で右 {r0:.4f})")
        goal = mean[2]
        u0 = mouth(fn, ts[0], x=1)[2] - mouth(fn, ts[0])[2]
        needx = [solve(fn, t, "x", goal, 1 if u0 < 0 else -1) for t in ts]
        print(f"[mouth] {name}: 上下の打ち消し（Spine_3 x・Head_0 −x）＝ {fit(needx)}  (1度で上 {u0:.4f})")
