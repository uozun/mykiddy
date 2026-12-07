import AppKit
import CatCore

/// 確かめ用：3D の猫の全部の動きを、向きを変えて1枚の PNG に描き出す（`DESKTOPCAT_SHEET=/path/out.png`）。
/// 明るい背景と暗い背景を交互に敷く。赤い点＝頭脳の前足の先（position + pawTip）＝チョンの時は前足がここに来る
/// （ドリブルは右の前足が叩く所・くわえて運ぶは口先）。
@MainActor
enum PoseSheet3D {
    static func render(_ cat: CatRenderer, to path: String) {
        let actions: [(CatAction, Double)] = ([
            (.stand, 0.5), (.walk, 0.3), (.run, 0.3), (.crouch, 0.5), (.windUp, 0.2), (.paw, 0), (.pawLeft, 0),
            (.jump, 0.17), (.lookAround, 0.6), (.sit, 0.5), (.groom, 0.5), (.yawn, 1.0), (.sleep, 0.5), (.dribble, 0),
            (.cling, 0.2), (.trot, 0.3), (.stalk, 0.3), (.crouch, 0.2),
        ] + [(.knead, 0.1), (.sleepFlat, 0.5), (.sleepProne, 0.5), (.swipe, 0), (.swipeLeft, 0), (.hiss, 0.36), (.hiss, 0.6), (.carry, 0), (.carry, 0.5), (.carryTrot, 0.25), (.carryPick, 0.5), (.carryPick, 1)]).filter { cat.model.has($0.0) }  // 子猫だけの動き（無いモデルでは並べない）
        // 右・手前（顔）・奥（背中）・左下
        let headings: [CGFloat] = [0, -.pi / 2, .pi / 2, -.pi * 0.8]
        let cell = cat.frameSize
        let cols = headings.count * 2
        let rows = (actions.count + 1) / 2
        let scale: CGFloat = 1
        let w = Int(cell.width * CGFloat(cols) * scale), h = Int(cell.height * CGFloat(rows) * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: scale, y: scale)
        let tuning = tuned(for: cat)
        // 猫を描く細かさ（既定 2＝Retina）。SHEET_SCALE=1 で等倍の画面と同じ絵（細かい柄は縮むと平均されて見えなくなる）
        let sheetScale = CGFloat(ProcessInfo.processInfo.environment["SHEET_SCALE"].flatMap(Double.init) ?? 2)
        for (i, (action, time)) in actions.enumerated() {
            for (j, heading) in headings.enumerated() {
                let col = (i % 2) * headings.count + j
                let row = rows - 1 - i / 2
                let origin = CGPoint(x: CGFloat(col) * cell.width, y: CGFloat(row) * cell.height)
                ctx.setFillColor(CGColor(gray: (col + row) % 2 == 0 ? 0.85 : 0.2, alpha: 1))
                ctx.fill(CGRect(origin: origin, size: cell))

                var pose = CatPose(position: .zero)
                pose.action = action
                pose.heading = heading
                pose.actionTime = time
                pose.gaitPhase = time * 2 * .pi
                let reach = floorStep(screenHeading: heading, length: tuning.pawReach, tilt: tuning.floorTilt)
                // チョンは、構えた所（tapReach）のカーソルへ前足を伸ばす。ドリブルは右の前足が叩く瞬間。
                let tap = floorStep(screenHeading: heading, length: tuning.tapReach, tilt: tuning.floorTilt)
                if action.isPaw {
                    pose.pawExtension = 1
                    pose.pawTip = tap
                }
                let dribbleTap = floorOffset(screenHeading: heading, forward: tuning.dribbleTapForward,
                                             right: tuning.dribbleTapRight, tilt: tuning.floorTilt)
                if action == .dribble { pose.pawTip = dribbleTap }
                // しがみつきは、両前足の届く所（clingReach）にカーソル。
                let clingTip = floorStep(screenHeading: heading, length: tuning.clingReach, tilt: tuning.floorTilt)
                if action == .cling { pose.pawTip = clingTip }
                // くわえて運ぶは、口先（carryMouth）にカーソル。
                if action.isCarry { pose.pawTip = tuning.carryMouth(heading) }
                if action == .carryPick {
                    pose.pawExtension = CGFloat(time)
                    pose.pawTip = tuning.carryMouth(heading, pick: CGFloat(time))
                }
                pose.lookAt = CGPoint(x: reach.dx * 3, y: reach.dy * 3)
                cat.reset()
                for k in 0..<30 { cat.update(pose, now: Double(k) * 0.1) }
                guard let image = cat.snapshot(scale: sheetScale) else { continue }

                ctx.saveGState()
                ctx.setShadow(offset: .zero, blur: 4, color: CGColor(gray: 1, alpha: 0.45))
                ctx.draw(image, in: CGRect(origin: origin, size: cell))
                ctx.restoreGState()
                // 足元（＝頭脳の position）と前足の先
                let center = CGPoint(x: origin.x + cat.frameFeet.x, y: origin.y + cat.frameFeet.y)
                ctx.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 1, alpha: 0.9))
                ctx.fillEllipse(in: CGRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4))
                if action.isPaw || action == .dribble || action == .cling || action.isCarry || action == .carryPick {
                    let p = action == .dribble ? dribbleTap : (action == .cling ? clingTip : (action.isCarry || action == .carryPick ? pose.pawTip : tap))
                    ctx.setFillColor(CGColor(red: 1, green: 0.1, blue: 0.1, alpha: 1))
                    ctx.fillEllipse(in: CGRect(x: center.x + p.dx - 2.5, y: center.y + p.dy - 2.5, width: 5, height: 5))
                }
                if j == 0 {
                    let label = NSAttributedString(string: action.rawValue, attributes: [
                        .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
                        .foregroundColor: NSColor(red: 0.9, green: 0.3, blue: 0.1, alpha: 1),
                    ])
                    let line = CTLineCreateWithAttributedString(label)
                    ctx.textPosition = CGPoint(x: origin.x + 6, y: origin.y + cell.height - 18)
                    CTLineDraw(line, ctx)
                }
            }
        }
        guard let image = ctx.makeImage() else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: path))
    }
}
