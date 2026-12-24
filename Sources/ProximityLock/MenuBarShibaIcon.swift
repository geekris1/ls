import AppKit
import Foundation

enum ShibaMenuPose: Equatable {
    case awake
    case guarding
    case sleeping
}

enum MenuBarShibaIcon {
    private static var cache: [ShibaMenuPose: NSImage] = [:]

    static func image(for pose: ShibaMenuPose) -> NSImage {
        if let cached = cache[pose] {
            return cached
        }
        let img = render(pose: pose, pointSize: NSSize(width: 19, height: 18))
        img.isTemplate = true
        cache[pose] = img
        return img
    }

    static func render(pose: ShibaMenuPose, pointSize: NSSize) -> NSImage {
        NSImage(size: pointSize, flipped: true) { rect in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            let scaleX = rect.width / 100.0
            let scaleY = rect.height / 100.0
            cg.saveGState()
            cg.scaleBy(x: scaleX, y: scaleY)

            let headPath = shibaSilhouette(pose: pose)
            NSColor.black.setFill()
            headPath.fill()

            cg.setBlendMode(.clear)
            drawFacialCutouts(pose: pose, in: cg)

            cg.setBlendMode(.normal)
            if pose == .sleeping {
                drawSleepZ(in: cg)
            }

            cg.restoreGState()
            return true
        }
    }

    private static func shibaSilhouette(pose: ShibaMenuPose) -> NSBezierPath {
        let p = NSBezierPath()

        switch pose {
        case .awake, .guarding:
            // Classic perky-eared plump Shiba Inu silhouette in 100x100 space (flipped: y down)
            p.move(to: NSPoint(x: 50, y: 24))
            // Right ear (perky)
            p.curve(to: NSPoint(x: 68, y: 12), controlPoint1: NSPoint(x: 59, y: 24), controlPoint2: NSPoint(x: 64, y: 16))
            p.curve(to: NSPoint(x: 84, y: 14), controlPoint1: NSPoint(x: 74, y: 6), controlPoint2: NSPoint(x: 83, y: 7))
            p.curve(to: NSPoint(x: 85, y: 42), controlPoint1: NSPoint(x: 88, y: 24), controlPoint2: NSPoint(x: 87, y: 34))
            // Right plump cheek
            p.curve(to: NSPoint(x: 92, y: 62), controlPoint1: NSPoint(x: 91, y: 48), controlPoint2: NSPoint(x: 94, y: 55))
            p.curve(to: NSPoint(x: 50, y: 92), controlPoint1: NSPoint(x: 89, y: 80), controlPoint2: NSPoint(x: 71, y: 92))
            // Left plump cheek
            p.curve(to: NSPoint(x: 8, y: 62), controlPoint1: NSPoint(x: 29, y: 92), controlPoint2: NSPoint(x: 11, y: 80))
            p.curve(to: NSPoint(x: 15, y: 42), controlPoint1: NSPoint(x: 6, y: 55), controlPoint2: NSPoint(x: 9, y: 48))
            // Left ear (perky)
            p.curve(to: NSPoint(x: 16, y: 14), controlPoint1: NSPoint(x: 13, y: 34), controlPoint2: NSPoint(x: 12, y: 24))
            p.curve(to: NSPoint(x: 32, y: 12), controlPoint1: NSPoint(x: 17, y: 7), controlPoint2: NSPoint(x: 26, y: 6))
            p.curve(to: NSPoint(x: 50, y: 24), controlPoint1: NSPoint(x: 36, y: 16), controlPoint2: NSPoint(x: 41, y: 24))
            p.close()

        case .sleeping:
            // Shiba head with distinct cute droopy side ears + room at top-right for 'z'
            p.move(to: NSPoint(x: 45, y: 31))
            // Right cute ear angled slightly outward so Shiba silhouette stays unmistakable
            p.curve(to: NSPoint(x: 64, y: 24), controlPoint1: NSPoint(x: 53, y: 31), controlPoint2: NSPoint(x: 59, y: 26))
            p.curve(to: NSPoint(x: 76, y: 36), controlPoint1: NSPoint(x: 70, y: 22), controlPoint2: NSPoint(x: 76, y: 27))
            p.curve(to: NSPoint(x: 80, y: 49), controlPoint1: NSPoint(x: 79, y: 41), controlPoint2: NSPoint(x: 80, y: 45))
            // Right cheek
            p.curve(to: NSPoint(x: 84, y: 67), controlPoint1: NSPoint(x: 85, y: 54), controlPoint2: NSPoint(x: 87, y: 61))
            p.curve(to: NSPoint(x: 45, y: 92), controlPoint1: NSPoint(x: 80, y: 83), controlPoint2: NSPoint(x: 63, y: 92))
            // Left cheek
            p.curve(to: NSPoint(x: 6, y: 67), controlPoint1: NSPoint(x: 27, y: 92), controlPoint2: NSPoint(x: 10, y: 83))
            p.curve(to: NSPoint(x: 10, y: 49), controlPoint1: NSPoint(x: 3, y: 61), controlPoint2: NSPoint(x: 5, y: 54))
            // Left cute ear angled slightly outward
            p.curve(to: NSPoint(x: 14, y: 30), controlPoint1: NSPoint(x: 9, y: 42), controlPoint2: NSPoint(x: 9, y: 34))
            p.curve(to: NSPoint(x: 29, y: 23), controlPoint1: NSPoint(x: 17, y: 24), controlPoint2: NSPoint(x: 24, y: 21))
            p.curve(to: NSPoint(x: 45, y: 31), controlPoint1: NSPoint(x: 34, y: 26), controlPoint2: NSPoint(x: 39, y: 31))
            p.close()
        }

        return p
    }

    private static func drawFacialCutouts(pose: ShibaMenuPose, in cg: CGContext) {
        switch pose {
        case .awake:
            // Two bright round happy eyes
            let leftEye = NSBezierPath(ovalIn: NSRect(x: 27, y: 46, width: 12, height: 12))
            let rightEye = NSBezierPath(ovalIn: NSRect(x: 61, y: 46, width: 12, height: 12))
            leftEye.fill()
            rightEye.fill()

            // Cute triangular nose
            let nose = NSBezierPath(roundedRect: NSRect(x: 44, y: 58, width: 12, height: 8), xRadius: 4, yRadius: 4)
            nose.fill()

            // Happy W-shaped Shiba smile
            let smile = NSBezierPath()
            smile.lineWidth = 6.5
            smile.lineCapStyle = .round
            smile.lineJoinStyle = .round
            smile.move(to: NSPoint(x: 34, y: 71))
            smile.curve(to: NSPoint(x: 50, y: 69), controlPoint1: NSPoint(x: 39, y: 78), controlPoint2: NSPoint(x: 47, y: 76))
            smile.curve(to: NSPoint(x: 66, y: 71), controlPoint1: NSPoint(x: 53, y: 76), controlPoint2: NSPoint(x: 61, y: 78))
            smile.stroke()

        case .guarding:
            // Cool security sunglasses across the Shiba's face (instantly distinct at 18pt!)
            let leftLens = NSBezierPath(roundedRect: NSRect(x: 18, y: 43, width: 27, height: 17), xRadius: 5, yRadius: 5)
            let rightLens = NSBezierPath(roundedRect: NSRect(x: 55, y: 43, width: 27, height: 17), xRadius: 5, yRadius: 5)
            let bridge = NSBezierPath(rect: NSRect(x: 43, y: 47, width: 14, height: 5))
            leftLens.fill()
            rightLens.fill()
            bridge.fill()

            // Calm serious guard mouth + tiny nose dot
            let nose = NSBezierPath(roundedRect: NSRect(x: 45, y: 65, width: 10, height: 6), xRadius: 3, yRadius: 3)
            nose.fill()

            let mouth = NSBezierPath()
            mouth.lineWidth = 6.0
            mouth.lineCapStyle = .round
            mouth.move(to: NSPoint(x: 38, y: 78))
            mouth.line(to: NSPoint(x: 62, y: 78))
            mouth.stroke()

        case .sleeping:
            // Peaceful closed curved eyes (u  u)
            let leftClosed = NSBezierPath()
            leftClosed.lineWidth = 6.5
            leftClosed.lineCapStyle = .round
            leftClosed.move(to: NSPoint(x: 23, y: 55))
            leftClosed.curve(to: NSPoint(x: 38, y: 55), controlPoint1: NSPoint(x: 27, y: 62), controlPoint2: NSPoint(x: 34, y: 62))
            leftClosed.stroke()

            let rightClosed = NSBezierPath()
            rightClosed.lineWidth = 6.5
            rightClosed.lineCapStyle = .round
            rightClosed.move(to: NSPoint(x: 54, y: 55))
            rightClosed.curve(to: NSPoint(x: 69, y: 55), controlPoint1: NSPoint(x: 58, y: 62), controlPoint2: NSPoint(x: 65, y: 62))
            rightClosed.stroke()

            // Tiny sleeping nose
            let nose = NSBezierPath(ovalIn: NSRect(x: 41, y: 67, width: 10, height: 7))
            nose.fill()
        }
    }

    private static func drawSleepZ(in cg: CGContext) {
        let z = NSBezierPath()
        z.lineWidth = 7.0
        z.lineCapStyle = .round
        z.lineJoinStyle = .round
        z.move(to: NSPoint(x: 74, y: 10))
        z.line(to: NSPoint(x: 92, y: 10))
        z.line(to: NSPoint(x: 75, y: 26))
        z.line(to: NSPoint(x: 93, y: 26))
        NSColor.black.setStroke()
        z.stroke()
    }
}
