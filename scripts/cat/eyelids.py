"""寝ている間の目（まぶた）＝色の画像の目の上に、まぶたを描き足した画像を書き出す（色の画像を差し替える）。
モデルにまぶたの骨も形も無い（目は色の画像に描いてあるだけ）＝アプリは寝つく時に 開いた目（usdz の画像のまま）→ 半分 → 閉じた目 と差し替える。

  build.py が呼ぶ（kitten.CATS[猫]["eyes"] がある猫だけ）→ assets/models/<名前>-eyes-half.png・<名前>-eyes-closed.png（usdz と同じ 1024）

描き方：目の楕円の中を、上の縁から閉じ具合の所まで、目の下（頬）の毛で覆い、閉じた所に暗い線（下へ少しふくらむ弧）を引く。
⚠️ 目の上の毛は使えない＝Meshy の色の画像は目の上がすぐ島の外（黒い余白）で、まぶたが黒く塗られた。
⚠️ Blender で見ると目がガラス玉に見えるのは、つや（metallic_roughness）の画像にも目が描いてあるから＝アプリ（RealityKit）はつやの画像を読まない
（PhysicallyBasedMaterial の roughness.texture が nil）＝色の画像だけ差し替えればよい。
見本を見る＝アプリと同じ大きさ・明かりで描く `DESKTOPCAT_SHEET`（寝姿の列）。
"""
import math

import bpy
import numpy as np

LEVELS = {"half": 0.5, "closed": 1.0}
SIZE = 1024  # usdz の画像と同じ（build.py の usdz_downscale_size）


def paint(px, eyes, c):
    """px＝(h, w, 4) 上から下への画素（書き換える）。eyes＝[(中心 x, y, 横の半径, 縦の半径, 傾き 度[, 頬を傾きの下から])]（元の画像の画素・上から下）。c＝閉じ具合 0〜1。
    傾き＝顔の上が画像の上から何度回っているか（島が回って並んでいる猫＝マンチカンは −84°・135°＝まぶたはその「上」から下りる）。
    頬を傾きの下から＝True なら頬の毛を傾けた「下」から取る（無ければ画像の真下＝子猫の書き方のまま）。"""
    for e in eyes:
        cx, cy, rx, ry, tilt = e[:5]
        x0, x1, y0, y1 = cx - 2 * rx, cx + 2 * rx, cy - 2 * ry, cy + 2 * ry
        Y, X = np.mgrid[y0:y1, x0:x1]
        X, Y = X - cx, Y - cy
        a = math.radians(tilt)
        u = (X * math.cos(a) + Y * math.sin(a)) / rx   # 目の横（−1〜1）
        v = (-X * math.sin(a) + Y * math.cos(a)) / ry  # 縦（−1＝上の縁・1＝下の縁）
        inside = u * u + v * v
        # まぶたの縁：閉じ具合で上から下りる・真ん中が少し下へふくらむ（閉じた猫の目の弧）
        lid = -1.15 + 2.15 * c * 0.93 + 0.22 * c * (1 - u * u)
        # 目のふちの暗い輪も隠す（楕円より少し外まで）・端はぼかす
        cover = np.clip((lid - v) * 5, 0, 1) * np.clip((1.4 - inside) * 4, 0, 1)
        # まぶたの毛＝目のまわりの毛の色（中央値）＋頬の毛の細かい質感だけ（頬をそのまま写すと、しま模様が目の上につぎはぎに出た）。
        # まわりの黒い余白（島の外）は数えない
        reg = px[y0:y1, x0:x1, :3]
        ring = reg[(inside > 1.7) & (inside < 3.0)]
        ring = ring[ring @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32) > 0.12]
        tone = np.median(ring, axis=0)
        off = ry * 2.4  # 目の下（頬）の毛
        dx, dy = (round(-off * math.sin(a)), round(off * math.cos(a))) if len(e) > 5 and e[5] else (0, int(off))
        cheek = px[y0 + dy:y1 + dy, x0 + dx:x1 + dx, :3]
        src = tone + 0.9 * (cheek - _blur(cheek, 6))
        # まぶたの縁のすぐ上は少し影（まぶたの厚み）
        shade = 1 - 0.18 * np.clip(1 - (lid - v) * ry / 8, 0, 1) * (lid > v)
        reg[:] = reg * (1 - cover[..., None]) + (src * shade[..., None]) * cover[..., None]
        if c > 0.05:  # 閉じた所の線（暗く・真ん中が太く・目尻目頭で細る）
            width = 2.5 + 2.0 * np.clip(1 - u * u, 0, 1)
            line = np.clip(1 - np.abs(v - lid) * ry / width, 0, 1) * np.clip((1.08 - np.abs(u)) * 5, 0, 1) * (inside < 1.5)
            reg[:] = reg * (1 - 0.88 * line[..., None]) + 0.04 * 0.88 * line[..., None]
    return px


def _blur(a, r):
    """箱型のぼかし（半径 r 画素・端は詰める）。"""
    out = a
    for axis in (0, 1):
        c = np.cumsum(np.pad(out, [(r + 1, r) if i == axis else (0, 0) for i in range(3)], mode="edge"), axis=axis)
        n = out.shape[axis]
        hi = np.take(c, np.arange(2 * r + 1, 2 * r + 1 + n), axis=axis)
        lo = np.take(c, np.arange(0, n), axis=axis)
        out = (hi - lo) / (2 * r + 1)
    return out


def base_image(mesh):
    """皮の材質の「色」の画像（毛の色を直した猫は直した後の画像）。"""
    mat = mesh.data.materials[0]
    bsdf = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    return bsdf.inputs["Base Color"].links[0].from_node.image


def write(mesh, eyes, prefix):
    """prefix-eyes-half.png・prefix-eyes-closed.png を書く（usdz の色の画像と同じ大きさ）。"""
    img = base_image(mesh)
    w, h = img.size
    a = np.empty(w * h * 4, dtype=np.float32)
    img.pixels.foreach_get(a)
    base = a.reshape(h, w, 4)[::-1]  # 上から下へ（画像の座標と同じ）
    for name, c in LEVELS.items():
        px = paint(base.copy(), eyes, c)
        out = bpy.data.images.new(f"eyes_{name}", w, h, alpha=True)
        out.pixels.foreach_set(np.ascontiguousarray(px[::-1]).ravel())
        out.scale(SIZE, SIZE)
        out.filepath_raw = f"{prefix}-eyes-{name}.png"
        out.file_format = "PNG"
        out.save()
        bpy.data.images.remove(out)
        print(f"[eyes] {prefix}-eyes-{name}.png（閉じ具合 {c}）")
