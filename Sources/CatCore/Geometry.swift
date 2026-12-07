import CoreGraphics

extension CGPoint {
    @inlinable func distance(to other: CGPoint) -> CGFloat {
        hypot(other.x - x, other.y - y)
    }

    @inlinable static func + (a: CGPoint, b: CGVector) -> CGPoint {
        CGPoint(x: a.x + b.dx, y: a.y + b.dy)
    }

    @inlinable static func - (a: CGPoint, b: CGVector) -> CGPoint {
        CGPoint(x: a.x - b.dx, y: a.y - b.dy)
    }

    @inlinable func lerp(to other: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: x + (other.x - x) * t, y: y + (other.y - y) * t)
    }
}

extension CGVector {
    @inlinable static func * (v: CGVector, s: CGFloat) -> CGVector {
        CGVector(dx: v.dx * s, dy: v.dy * s)
    }

    @inlinable static func + (a: CGVector, b: CGVector) -> CGVector {
        CGVector(dx: a.dx + b.dx, dy: a.dy + b.dy)
    }

    @inlinable static func - (a: CGVector, b: CGVector) -> CGVector {
        CGVector(dx: a.dx - b.dx, dy: a.dy - b.dy)
    }

    @inlinable var length: CGFloat { hypot(dx, dy) }
}

extension CGRect {
    /// 点をこの矩形の内側（inset 分だけ内側）に収める。
    func clamp(_ p: CGPoint, inset: CGFloat = 0) -> CGPoint {
        let r = insetBy(dx: min(inset, width / 2), dy: min(inset, height / 2))
        return CGPoint(x: min(max(p.x, r.minX), r.maxX), y: min(max(p.y, r.minY), r.maxY))
    }
}

// MARK: - 見下ろした床
//
// 画面は「斜め上から見下ろした床」。頭脳は画面の座標のまま動き、向き（heading）も画面上の角度で持つ
// （0＝右・π/2＝上＝奥へ＝背中が見える・-π/2＝下＝手前へ＝顔が見える）。
// 床の奥行きは、画面の上下に tilt 倍に縮んで見える。3D 側はここで床の上の角度・長さに直す。

/// 画面上の向き → 床の上の向き（3D で猫を回す角度・0＝右・π/2＝奥）。
public func floorYaw(screenHeading h: CGFloat, tilt: CGFloat) -> CGFloat {
    atan2(sin(h) / tilt, cos(h))
}

/// 床の上を、画面上で h の向きへ length だけ進んだ時の、画面上の差。
/// 横向きなら length のまま、奥・手前へは tilt 倍に縮む（前足の届く範囲が向きで変わらないように）。
public func floorStep(screenHeading h: CGFloat, length: CGFloat, tilt: CGFloat) -> CGVector {
    let yaw = floorYaw(screenHeading: h, tilt: tilt)
    return CGVector(dx: cos(yaw) * length, dy: sin(yaw) * length * tilt)
}

/// a から b を見た向き（画面上の角度）。
func heading(from a: CGPoint, to b: CGPoint) -> CGFloat {
    atan2(b.y - a.y, b.x - a.x)
}

/// a から b を引いた角度の差（-π...π）。
func angleDifference(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
    atan2(sin(a - b), cos(a - b))
}

/// OS はカーソル位置を整数に切り捨てる（Core Graphics 座標で）。動かす前の位置は整数なので、
/// どれかの軸で 1pt 以上動かした時だけ、必ず別の位置に着く。
/// ⚠️ 合わせた距離で見ない＝右に 0.97・上に 0.62（計 1.1pt）でも、両軸とも切り捨てで元に戻る。
public func warpMustMove(from: CGPoint, to: CGPoint) -> Bool {
    max(abs(to.x - from.x), abs(to.y - from.y)) >= 1
}

func smoothstep(_ t: Double) -> Double {
    let x = min(max(t, 0), 1)
    return x * x * (3 - 2 * x)
}

func easeOut(_ t: Double) -> Double {
    let x = 1 - min(max(t, 0), 1)
    return 1 - x * x * x
}

/// 再現できる乱数（シミュレーションで同じ結果を出すため）。
public struct SplitMix64: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// 床の上で、画面上の向き h を前として forward 前・right 右へ出た所の、画面上の差（右＝前から時計回りに 90°）。
public func floorOffset(screenHeading h: CGFloat, forward: CGFloat, right: CGFloat, tilt: CGFloat) -> CGVector {
    let yaw = floorYaw(screenHeading: h, tilt: tilt)
    let x = cos(yaw) * forward + cos(yaw - .pi / 2) * right
    let y = sin(yaw) * forward + sin(yaw - .pi / 2) * right
    return CGVector(dx: x, dy: y * tilt)
}
