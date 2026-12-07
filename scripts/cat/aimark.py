"""usdz に「Meshy の AI で作った」印を書き込む（Meshy 規約＝AI で作ったと分かる印を消さない）。

Blender で GLB → usdz に作り直すと、元の GLB の印（`asset.extras` の `meshy_skeleton` など）が落ちる。
それを usdz の一番上の層の customLayerData と documentation に書き戻す。

build.py が書き出しの後に呼ぶ。単独でも動く（Blender の中の Python＝pxr が要る）：
  /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python scripts/cat/aimark.py -- <usdz> <元の glb>
"""
import json
import os
import struct
import sys
import tempfile
import zipfile

NOTE = "3D model generated with Meshy AI (https://www.meshy.ai). Rigged and animated in Blender for MyKiddy."


def glb_asset(glb):
    """元の GLB の asset 欄（generator・extras）を読む。"""
    with open(glb, "rb") as f:
        head = f.read(20)
        n = struct.unpack("<I", head[12:16])[0]
        return json.loads(f.read(n)).get("asset", {})


def mark(usdz, glb):
    from pxr import Sdf, UsdUtils

    asset = glb_asset(glb)
    data = {
        "aiGenerated": True,
        "aiGenerator": "Meshy AI (https://www.meshy.ai)",
        "source": {
            "file": os.path.basename(glb),
            "generator": str(asset.get("generator", "")),
            **{k: str(v) for k, v in (asset.get("extras") or {}).items()},
        },
    }
    with tempfile.TemporaryDirectory() as d:
        with zipfile.ZipFile(usdz) as z:
            root = z.namelist()[0]  # usdz の最初のファイル＝一番上の層
            z.extractall(d)
        path = os.path.join(d, root)
        layer = Sdf.Layer.FindOrOpen(path)
        layer.customLayerData = data
        layer.documentation = NOTE
        layer.Save()
        tmp = usdz + ".tmp"
        if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(path), tmp):
            raise RuntimeError(f"usdz を作り直せなかった: {usdz}")
        os.replace(tmp, usdz)
    print(f"[aimark] {os.path.basename(usdz)} ← {data['source']}")


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:]
    mark(args[0], args[1])
