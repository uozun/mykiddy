import AppKit
import CatCore

// 仮の黒猫シルエット（横から見た2D）。3D 化までのつなぎ。
// 座標は「足元＝原点・右向き・y上向き」。左向きは x を反転して描く。

private let fur = CGColor(gray: 0.07, alpha: 1)
private let eyeYellow = CGColor(red: 0.98, green: 0.80, blue: 0.12, alpha: 1)
private let mouthPink = CGColor(red: 0.75, green: 0.35, blue: 0.40, alpha: 1)

struct CatDrawing {
    let ctx: CGContext
    let pose: CatPose
    /// 足元を原点としたときの視線先（右向き基準）。
    let look: CGVector?

    init(ctx: CGContext, pose: CatPose) {
        self.ctx = ctx
        self.pose = pose
        if let target = pose.lookAt {
            look = CGVector(dx: (target.x - pose.position.x) * pose.facing, dy: target.y - pose.position.y)
        } else {
            look = nil
        }
    }

    func draw(anchor: CGPoint) {
        ctx.saveGState()
        ctx.translateBy(x: anchor.x, y: anchor.y)
        ctx.scaleBy(x: pose.facing, y: 1)

        // 影
        let shadowWidth: CGFloat = pose.action == .sleep ? 84 : 70
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.18))
        ctx.fillEllipse(in: CGRect(x: -shadowWidth / 2, y: -4, width: shadowWidth, height: 8))

        // 本体（暗い背景でも見失わないよう、うっすら明るい縁取り）
        ctx.setShadow(offset: .zero, blur: 4, color: CGColor(gray: 1, alpha: 0.45))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setFillColor(fur)
        ctx.setStrokeColor(fur)
        ctx.setLineCap(.round)
        var head: Head
        switch pose.action {
        case .sit, .groom, .yawn: head = drawSitting()
        case .sleep, .sleepFlat, .sleepProne: head = drawSleeping()
        default: head = drawStanding()
        }
        drawHeadShape(head)
        ctx.endTransparencyLayer()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)

        drawFace(&head)
        ctx.restoreGState()
    }

    // MARK: - 姿勢

    private struct Head {
        var center: CGPoint
        var radius: CGFloat = 14
        var tilt: CGFloat = 0
        var eyesOpen: CGFloat = 1
        var mouthOpen: CGFloat = 0
    }

    private func drawStanding() -> Head {
        let t = pose.actionTime
        var bodyY: CGFloat = 34
        var bodyW: CGFloat = 66
        var bodyH: CGFloat = 30
        var lift: CGFloat = 0
        var headC = CGPoint(x: 32, y: 50)
        var pitch: CGFloat = 0
        var legSwing: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var legLift: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var rearBob: CGFloat = 0
        let phase = pose.gaitPhase

        switch pose.action {
        case .walk, .stalk, .trot, .hop, .carry, .carryTrot:
            let s = { (o: Double) in CGFloat(sin(phase + o)) * 9 }
            let l = { (o: Double) in CGFloat(max(0, cos(phase + o))) * 4 }
            legSwing = (s(0), s(.pi), s(.pi), s(0))
            legLift = (l(0), l(.pi), l(.pi), l(0))
            bodyY += CGFloat(sin(phase * 2)) * 1
            headC.y += CGFloat(sin(phase * 2)) * 1
        case .run, .dribble:
            bodyW = 76
            bodyH = 27
            let s = { (o: Double) in CGFloat(sin(phase + o)) * 17 }
            let l = { (o: Double) in CGFloat(max(0, cos(phase + o))) * 8 }
            legSwing = (s(0), s(0.5), s(.pi), s(.pi + 0.5))
            legLift = (l(0), l(0.5), l(.pi), l(.pi + 0.5))
            pitch = CGFloat(sin(phase)) * 0.07
            bodyY += CGFloat(abs(sin(phase))) * 4
            headC = CGPoint(x: 38, y: 44 + CGFloat(abs(sin(phase))) * 4)
        case .crouch, .paw, .pawLeft, .swipe, .swipeLeft:
            bodyY = 22
            bodyH = 26
            headC = CGPoint(x: 34, y: 31)
        case .windUp:
            // 前は低く、お尻は少し上げて左右に振る。後ろ足は交互に踏む。
            bodyY = 21
            bodyH = 25
            pitch = -0.2 - CGFloat(abs(sin(t * 15))) * 0.05
            headC = CGPoint(x: 37, y: 24)
            // 後ろ足を交互にはっきり持ち上げて踏み直す。踏むたびにお尻が上下する。
            let tread = { (o: Double) in CGFloat(max(0, sin(t * 15 + o))) * 10 }
            legLift = (0, 0, tread(0), tread(.pi))
            legSwing = (2, 2, -tread(0) * 0.5, -tread(.pi) * 0.5)
            rearBob = CGFloat(abs(sin(t * 15))) * 3
        case .jump, .hiss:
            let p = min(1, t / 0.35)
            lift = CGFloat(sin(.pi * p)) * 26
            bodyY = 38
            headC = CGPoint(x: 31, y: 56)
        case .lookAround:
            headC = CGPoint(x: 32, y: 52)
        default:
            break
        }

        let shoulder = CGPoint(x: 20, y: bodyY + lift)
        let hip = CGPoint(x: -22, y: bodyY + lift + (pose.action == .windUp ? 9 + rearBob : 0))
        let foot = { (x: CGFloat, swing: CGFloat, up: CGFloat) in CGPoint(x: x + swing, y: lift * 0.6 + up) }
        let jumpTuck: CGFloat = pose.action == .jump ? 8 : 0

        // 奥の脚 → 胴 → 手前の脚 の順
        ctx.setLineWidth(7)
        limb(shoulder + CGVector(dx: -4, dy: 0), foot(16, legSwing.1, legLift.1 + jumpTuck))
        limb(hip + CGVector(dx: 4, dy: 0), foot(-18, legSwing.3, legLift.3 + jumpTuck))

        // しっぽ
        ctx.setLineWidth(6)
        let sway = CGFloat(sin(t * 2.2)) * 6
        let rump = CGPoint(x: -36, y: bodyY + lift + (pose.action == .windUp ? 15 + rearBob : 4))
        switch pose.action {
        case .run, .dribble:
            curve(rump, CGPoint(x: -56, y: rump.y + 4), CGPoint(x: -66, y: rump.y + 8), CGPoint(x: -78, y: rump.y + 10 + sway * 0.4))
        case .windUp:
            let flick = CGFloat(sin(t * 11)) * 6
            curve(rump, CGPoint(x: -54, y: rump.y - 8), CGPoint(x: -66, y: rump.y - 6), CGPoint(x: -78, y: rump.y - 2 + flick))
        case .crouch, .paw, .pawLeft, .swipe, .swipeLeft:
            let flick = CGFloat(sin(t * 7)) * 4
            curve(rump, CGPoint(x: -56, y: rump.y - 6), CGPoint(x: -66, y: rump.y - 4), CGPoint(x: -76, y: rump.y + flick))
        case .jump, .hiss:
            curve(rump, CGPoint(x: -48, y: rump.y + 18), CGPoint(x: -50, y: rump.y + 40), CGPoint(x: -42, y: rump.y + 54))
        default:
            curve(rump, CGPoint(x: -56, y: rump.y + 2), CGPoint(x: -64, y: rump.y + 28 + sway), CGPoint(x: -52, y: rump.y + 42 + sway))
        }

        // 胴
        ellipse(CGPoint(x: -3, y: bodyY + lift + 2), bodyW, bodyH, rotation: pitch + (pose.action == .jump ? 0.08 : 0))
        // 首
        ctx.setLineWidth(18)
        limb(CGPoint(x: 18, y: bodyY + lift + 6), headC + CGVector(dx: -4, dy: lift - 4))

        // 手前の脚
        ctx.setLineWidth(7)
        limb(hip, foot(-24, legSwing.2, legLift.2 + jumpTuck))
        if pose.action.isPaw {
            let rest = CGPoint(x: 22, y: 0)
            // pawTip は画面上の差。横から見た絵では左右だけ向きに合わせて反転する。
            let tip = CGPoint(x: pose.pawTip.dx * pose.facing, y: pose.pawTip.dy)
            limb(shoulder, rest.lerp(tip, pose.pawExtension))
        } else {
            limb(shoulder, foot(22, legSwing.0, legLift.0 + jumpTuck))
        }

        var head = Head(center: headC + CGVector(dx: 0, dy: lift))
        if pose.action == .crouch || pose.action.isPaw || pose.action == .windUp { head.tilt = -0.08 }
        return head
    }

    private func drawSitting() -> Head {
        let t = pose.actionTime
        var head = Head(center: CGPoint(x: 12, y: 62))

        // しっぽ（前に回す）
        ctx.setLineWidth(6)
        curve(CGPoint(x: -30, y: 8), CGPoint(x: -42, y: -2), CGPoint(x: -8, y: -2), CGPoint(x: 20, y: 3))
        // 腰と胸
        ellipse(CGPoint(x: -14, y: 17), 42, 32)
        ellipse(CGPoint(x: -1, y: 33), 30, 46, rotation: -0.35)
        ellipse(CGPoint(x: 8, y: 32), 22, 36)

        ctx.setLineWidth(7)
        limb(CGPoint(x: 6, y: 30), CGPoint(x: 8, y: 0))

        switch pose.action {
        case .groom:
            let bob = CGFloat(sin(t * 9)) * 2
            limb(CGPoint(x: 12, y: 32), CGPoint(x: 22, y: 46 + bob))
            head.center = CGPoint(x: 19, y: 52 + bob * 0.5)
            head.tilt = -0.35
            head.eyesOpen = 0.15
        case .yawn:
            limb(CGPoint(x: 12, y: 30), CGPoint(x: 15, y: 0))
            let open = CGFloat(sin(.pi * min(1, max(0, (t - 0.3) / 1.8))))
            head.center = CGPoint(x: 14, y: 63 + open * 2)
            head.tilt = 0.35 * open
            head.mouthOpen = open
            head.eyesOpen = 1 - open
        default:
            limb(CGPoint(x: 12, y: 30), CGPoint(x: 15, y: 0))
        }
        ctx.setLineWidth(16)
        limb(CGPoint(x: 6, y: 44), head.center + CGVector(dx: -3, dy: -6))
        return head
    }

    private func drawSleeping() -> Head {
        let breathe = CGFloat(sin(pose.actionTime * 1.6)) * 0.035
        ellipse(CGPoint(x: -2, y: 14), 74, 28 * (1 + breathe))
        ctx.setLineWidth(6)
        curve(CGPoint(x: -36, y: 8), CGPoint(x: -26, y: -4), CGPoint(x: 18, y: -4), CGPoint(x: 38, y: 4))
        var head = Head(center: CGPoint(x: 26, y: 14 + breathe * 10), radius: 13)
        head.tilt = -0.25
        head.eyesOpen = 0
        return head
    }

    // MARK: - 頭

    private func drawHeadShape(_ head: Head) {
        ctx.saveGState()
        ctx.translateBy(x: head.center.x, y: head.center.y)
        ctx.rotate(by: head.tilt)
        let r = head.radius
        ctx.fillEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
        // 鼻先
        ctx.fillEllipse(in: CGRect(x: r * 0.35, y: -r * 0.75, width: r * 1.0, height: r * 0.8))
        // 耳
        let ears = CGMutablePath()
        ears.addLines(between: [CGPoint(x: -r * 0.65, y: r * 0.55), CGPoint(x: -r * 0.45, y: r * 1.75), CGPoint(x: r * 0.1, y: r * 0.9)])
        ears.closeSubpath()
        ears.addLines(between: [CGPoint(x: r * 0.15, y: r * 0.9), CGPoint(x: r * 0.7, y: r * 1.7), CGPoint(x: r * 0.85, y: r * 0.45)])
        ears.closeSubpath()
        ctx.addPath(ears)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawFace(_ head: inout Head) {
        ctx.saveGState()
        ctx.translateBy(x: head.center.x, y: head.center.y)
        ctx.rotate(by: head.tilt)
        let r = head.radius

        if head.mouthOpen > 0.05 {
            ctx.setFillColor(mouthPink)
            let h = r * 0.7 * head.mouthOpen
            ctx.fillEllipse(in: CGRect(x: r * 0.55, y: -r * 0.55 - h / 2, width: r * 0.6, height: h))
        }

        // 目（視線の先へ瞳を少し寄せる）
        var shift = CGVector(dx: 0.6, dy: 0)
        if let look {
            let len = max(1, hypot(look.dx, look.dy))
            shift = CGVector(dx: look.dx / len * 1.1, dy: look.dy / len * 1.1)
        }
        let open = max(0, min(1, head.eyesOpen))
        for eye in [CGPoint(x: r * 0.2, y: r * 0.18), CGPoint(x: r * 0.72, y: r * 0.12)] {
            let w: CGFloat = 5.2
            let h: CGFloat = 6.2 * open
            if h < 0.8 {
                // 閉じた目は描かない（黒猫なので線も見えない）
                continue
            }
            ctx.setFillColor(eyeYellow)
            ctx.fillEllipse(in: CGRect(x: eye.x - w / 2, y: eye.y - h / 2, width: w, height: h))
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: eye.x - 0.8 + shift.dx, y: eye.y - h * 0.42 + shift.dy * 0.5, width: 1.6, height: h * 0.84))
        }
        ctx.restoreGState()
    }

    // MARK: - 部品

    private func ellipse(_ c: CGPoint, _ w: CGFloat, _ h: CGFloat, rotation: CGFloat = 0) {
        ctx.saveGState()
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: rotation)
        ctx.fillEllipse(in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        ctx.restoreGState()
    }

    private func limb(_ a: CGPoint, _ b: CGPoint) {
        ctx.move(to: a)
        ctx.addLine(to: b)
        ctx.strokePath()
    }

    private func curve(_ a: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ b: CGPoint) {
        ctx.move(to: a)
        ctx.addCurve(to: b, control1: c1, control2: c2)
        ctx.strokePath()
    }
}

private extension CGPoint {
    static func + (a: CGPoint, b: CGVector) -> CGPoint { CGPoint(x: a.x + b.dx, y: a.y + b.dy) }
    func lerp(_ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: x + (b.x - x) * t, y: y + (b.y - y) * t) }
}

/// デバッグ用：全動作を1枚の PNG に描き出す（`DESKTOPCAT_SHEET=/path/out.png`）。
enum PoseSheet {
    static func render(to path: String) {
        let cases: [(CatAction, Double, CGFloat, CGFloat)] = [
            (.stand, 0, 0, 1), (.walk, 0.8, 0, 1), (.run, 1.2, 0, 1), (.crouch, 0, 0, 1),
            (.paw, 0, 1, 1), (.jump, 0.17, 0, 1), (.lookAround, 0, 0, -1), (.sit, 0, 0, 1),
            (.groom, 0.4, 0, 1), (.yawn, 1.2, 0, 1), (.sleep, 0, 0, 1), (.windUp, 0.1, 0, 1),
        ]
        let cell = CGSize(width: 240, height: 160)
        let cols = 4
        let rows = (cases.count + cols - 1) / cols
        let scale: CGFloat = 2
        let w = Int(cell.width * CGFloat(cols) * scale), h = Int(cell.height * CGFloat(rows) * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: scale, y: scale)
        for (i, c) in cases.enumerated() {
            let col = i % cols, row = rows - 1 - i / cols
            let origin = CGPoint(x: CGFloat(col) * cell.width, y: CGFloat(row) * cell.height)
            ctx.setFillColor(CGColor(gray: (col + row) % 2 == 0 ? 0.85 : 0.35, alpha: 1))
            ctx.fill(CGRect(origin: origin, size: cell))
            var pose = CatPose(position: .zero)
            pose.action = c.0
            pose.actionTime = c.0 == .windUp || c.0 == .jump ? c.1 : 0.3
            pose.gaitPhase = c.1
            pose.pawExtension = c.2
            pose.heading = c.3 > 0 ? 0 : .pi
            pose.lookAt = CGPoint(x: 80 * c.3, y: 30)
            if c.0 == .yawn { pose.actionTime = c.1 }
            ctx.saveGState()
            CatDrawing(ctx: ctx, pose: pose).draw(anchor: CGPoint(x: origin.x + 120, y: origin.y + 20))
            ctx.restoreGState()
        }
        guard let image = ctx.makeImage() else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
